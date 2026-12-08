#Requires -Version 7.0
<#
.SYNOPSIS
Exports student photos for a Schoology photo import.
.EXAMPLE
.\Export-SchoologyPhotos.ps1 -FolderName '2026-27'
.EXAMPLE
.\Export-SchoologyPhotos.ps1 '2026-27' -CropSquare:$false
.EXAMPLE
.\Export-SchoologyPhotos.ps1 '2026-27' -Grade '12'
.EXAMPLE
.\Export-SchoologyPhotos.ps1 '2026-27' -Grade '12' -Zip
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory, Position = 0)]
    [ValidateNotNullOrEmpty()]
    [string]$FolderName,

    [ValidateNotNullOrEmpty()]
    [string]$Grade,

    [switch]$CropSquare = $true,

    [switch]$Zip
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function ConvertTo-GradeFolder {
    param([string]$Value)

    $value = $Value.Trim()
    if ($value -in '3/4', '34') {
        return '34'
    }
    if ($value -in 'K', 'KG', 'KDG', 'Kindergarten') {
        return '00'
    }
    if ($value -match '^(?:0?[0-9]|1[0-2])$') {
        return ([int]$value).ToString('00')
    }
    throw "Invalid grade '$Value'; expected kindergarten, a grade from 0 to 12, or combined grade 3/4 (34)."
}

if ($FolderName -in '.', '..' -or $FolderName.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0) {
    throw 'FolderName must be a single folder name, such as 2026-27, not a path.'
}

$inputFolder = Join-Path $PSScriptRoot 'import' $FolderName
$dataPath = Join-Path $inputFolder 'data.txt'
$powerSchoolPath = Join-Path $inputFolder 'Students_export.txt'
$imageFolder = Join-Path $inputFolder 'images'
$outputFolder = Join-Path $PSScriptRoot 'export' $FolderName

if (-not (Test-Path -LiteralPath $dataPath -PathType Leaf)) {
    throw "Data file not found: $dataPath"
}
if (-not (Test-Path -LiteralPath $powerSchoolPath -PathType Leaf)) {
    throw "PowerSchool student export not found: $powerSchoolPath"
}
if (-not (Test-Path -LiteralPath $imageFolder -PathType Container)) {
    throw "Image folder not found: $imageFolder"
}

$students = @(Import-Csv -LiteralPath $dataPath -Delimiter "`t")
if ($students.Count -eq 0) {
    throw "Data file contains no records: $dataPath"
}
foreach ($column in 'Student ID', 'Grade', 'Last Name', 'First Name') {
    if ($column -notin $students[0].PSObject.Properties.Name) {
        throw "Data file is missing required column '$column': $dataPath"
    }
    $allStudents = $students
}

if ($PSBoundParameters.ContainsKey('Grade')) {
    $Grade = ConvertTo-GradeFolder $Grade
    $gradeValues = if ($Grade -eq '00') {
        @('0', '00', 'K', 'KG', 'KDG', 'Kindergarten')
    }
    else {
        @($Grade, ([int]$Grade).ToString())
    }
    if ($Grade -eq '34') { $gradeValues += '3/4' }
    $students = @($students | Where-Object { $_.Grade.Trim() -in $gradeValues })
    if ($students.Count -eq 0) {
        throw "No records found for Grade '$Grade' in $dataPath"
    }
}

# ConvertFrom-Csv handles quoted headers/fields; splitting also supports CR-only downloads.
$powerSchoolText = [IO.File]::ReadAllText($powerSchoolPath)
$powerSchoolStudents = @(ConvertFrom-Csv -InputObject ($powerSchoolText -split '\r\n|\n|\r') -Delimiter "`t")
if ($powerSchoolStudents.Count -eq 0) {
    throw "PowerSchool student export contains no records: $powerSchoolPath"
}
foreach ($column in 'STUDENTS.Student_Number', 'STUDENTS.dcid', 'STUDENTS.First_Name', 'STUDENTS.Last_Name') {
    if ($column -notin $powerSchoolStudents[0].PSObject.Properties.Name) {
        throw "PowerSchool student export is missing required column '$column': $powerSchoolPath"
    }
}
$powerSchoolById = @{}
$idsInData = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($student in $allStudents) {
    if (-not [string]::IsNullOrWhiteSpace($student.'Student ID')) {
        $null = $idsInData.Add($student.'Student ID'.Trim().TrimStart('0'))
    }
}
$unmatchedPowerSchoolByName = @{}
foreach ($record in $powerSchoolStudents) {
    $number = $record.'STUDENTS.Student_Number'.Trim()
    if ($number -notmatch '^[0-9]+$') {
        throw "Invalid PowerSchool student number '$number'."
    }
    $key = $number.TrimStart('0')
    if ($powerSchoolById.ContainsKey($key)) {
        throw "Duplicate PowerSchool student number '$number'; DCID matching is ambiguous."
    }
    $powerSchoolById[$key] = $record.'STUDENTS.dcid'.Trim()
    if (-not $idsInData.Contains($key)) {
        $firstName = $record.'STUDENTS.First_Name'.Trim()
        $lastName = $record.'STUDENTS.Last_Name'.Trim()
        if (-not [string]::IsNullOrWhiteSpace($firstName) -and -not [string]::IsNullOrWhiteSpace($lastName)) {
            $nameKey = "$lastName`0$firstName"
            if (-not $unmatchedPowerSchoolByName.ContainsKey($nameKey)) {
                $unmatchedPowerSchoolByName[$nameKey] = [Collections.Generic.List[object]]::new()
            }
            $unmatchedPowerSchoolByName[$nameKey].Add($record)
        }
    }
}

$nonStaffStudents = @($students | Where-Object { $_.Grade.Trim() -ne 'STA' })
$skippedStaff = $students.Count - $nonStaffStudents.Count
if ($skippedStaff -gt 0) {
    Write-Warning "Skipping $skippedStaff STA staff records."
}
$skippedWithoutId = 0
$matchedByName = 0
$resolvedStudents = [Collections.Generic.List[object]]::new()

$seenIds = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
$seenDcids = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($student in $nonStaffStudents) {
    $id = $student.'Student ID'.Trim()
    $key = $id.TrimStart('0')
    if (-not [string]::IsNullOrWhiteSpace($id)) {
        if ($id -notmatch '^[0-9]+$') {
            throw "Student ID '$id' must contain only digits."
        }
        if (-not $seenIds.Add($key)) {
            throw "Duplicate Student ID '$id'; each exported photo must have a unique ID."
        }
    }
    if ($id.Length -gt 0 -and $powerSchoolById.ContainsKey($key)) {
        $dcid = $powerSchoolById[$key]
    }
    else {
        $firstName = $student.'First Name'.Trim()
        $lastName = $student.'Last Name'.Trim()
        $nameKey = "$lastName`0$firstName"
        if (-not $unmatchedPowerSchoolByName.ContainsKey($nameKey)) {
            if ($id.Length -gt 0) {
                throw "No PowerSchool DCID match for Student ID '$id' or name '$firstName $lastName'."
            }
            Write-Warning "Skipping '$firstName $lastName' (Grade '$($student.Grade)'): no Student ID or unmatched PowerSchool name match."
            $skippedWithoutId++
            continue
        }
        $nameMatches = $unmatchedPowerSchoolByName[$nameKey]
        if ($nameMatches.Count -ne 1) {
            throw "Ambiguous PowerSchool name match for '$firstName $lastName': $($nameMatches.Count) unmatched students."
        }
        $id = $nameMatches[0].'STUDENTS.Student_Number'.Trim()
        $dcid = $nameMatches[0].'STUDENTS.dcid'.Trim()
        $matchedByName++
        Write-Verbose "Matched '$firstName $lastName' by name to Student ID '$id', DCID '$dcid'."
    }
    if ($dcid -notmatch '^[0-9]+$' -or $dcid.TrimStart('0').Length -eq 0) {
        throw "Invalid PowerSchool DCID '$dcid' for Student ID '$id'; expected a positive integer."
    }
    if (-not $seenDcids.Add($dcid.TrimStart('0'))) {
        throw "Duplicate PowerSchool DCID '$dcid'; each exported photo must have a unique DCID."
    }
    $null = ConvertTo-GradeFolder $student.Grade
    foreach ($column in 'Last Name', 'First Name') {
        $value = $student.$column
        if ([string]::IsNullOrWhiteSpace($value) -or $value.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0) {
            throw "Student ID '$id' has an empty or invalid '$column' for a photo filename."
        }
    }
    $resolvedStudents.Add([pscustomobject]@{ Student = $student; Id = $id; Dcid = $dcid.TrimStart('0') })
}

if ($CropSquare) {
    if (-not $IsWindows) {
        throw 'Square cropping requires Windows (System.Drawing). Use -CropSquare:$false to copy photos on other platforms.'
    }
    Add-Type -AssemblyName System.Drawing
}

$null = New-Item -ItemType Directory -Path $outputFolder -Force
$exported = 0
$missing = 0
$failed = 0
$exportedPaths = [Collections.Generic.List[string]]::new()

foreach ($resolved in $resolvedStudents) {
    $student = $resolved.Student
    $id = $resolved.Id
    $dcid = $resolved.Dcid
    $gradeFolder = Join-Path $outputFolder (ConvertTo-GradeFolder $student.Grade)
    $photoGrade = if ($student.Grade.Trim() -eq '3/4') { '34' } else { $student.Grade.Trim() }
    $photoName = '{0}{1}{2}.jpg' -f $photoGrade, $student.'Last Name'.Trim(), $student.'First Name'.Trim()
    $sourcePath = Join-Path $imageFolder $photoName
    $destinationPath = Join-Path $gradeFolder "1_$dcid.jpg"

    if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
        Write-Warning "Photo not found for Student ID '$id': $sourcePath"
        $missing++
        continue
    }

    $image = $null
    $square = $null
    $temporaryPath = $null
    try {
        $null = New-Item -ItemType Directory -Path $gradeFolder -Force
        if ($CropSquare) {
            $image = [Drawing.Image]::FromFile($sourcePath)
            $size = [Math]::Min($image.Width, $image.Height)
            $x = [int][Math]::Floor(($image.Width - $size) / 2)
            $y = [int][Math]::Floor(($image.Height - $size) / 2)
            $rectangle = [Drawing.Rectangle]::new($x, $y, $size, $size)
            $square = ([Drawing.Bitmap]$image).Clone($rectangle, [Drawing.Imaging.PixelFormat]::Format24bppRgb)
            $temporaryPath = Join-Path $gradeFolder "$([Guid]::NewGuid()).tmp"
            $square.Save($temporaryPath, [Drawing.Imaging.ImageFormat]::Jpeg)
            Move-Item -LiteralPath $temporaryPath -Destination $destinationPath -Force
        }
        else {
            Copy-Item -LiteralPath $sourcePath -Destination $destinationPath -Force
        }
        $exported++
        $exportedPaths.Add($destinationPath)
    }
    catch {
        $failed++
        Write-Warning "Failed to export Student ID '$id' from '${sourcePath}': $($_.Exception.Message)"
    }
    finally {
        if ($null -ne $square) { $square.Dispose() }
        if ($null -ne $image) { $image.Dispose() }
        if ($null -ne $temporaryPath -and (Test-Path -LiteralPath $temporaryPath)) {
            Remove-Item -LiteralPath $temporaryPath
        }
    }
}

$zipFiles = [Collections.Generic.List[string]]::new()
if ($Zip -and $failed -eq 0) {
    if ($exportedPaths.Count -eq 0) {
        Write-Warning 'No photos were exported; no ZIP files will be created.'
    }
    else {
        $zipName = if ($PSBoundParameters.ContainsKey('Grade')) { "Grade $Grade.zip" } else { 'All Grades.zip' }
        $zipPath = Join-Path $outputFolder $zipName
        $temporaryZipPath = Join-Path $outputFolder "$([Guid]::NewGuid()).zip"
        try {
            Compress-Archive -LiteralPath $exportedPaths.ToArray() -DestinationPath $temporaryZipPath -CompressionLevel Optimal
            Move-Item -LiteralPath $temporaryZipPath -Destination $zipPath -Force
            $zipFiles.Add($zipPath)
            if ((Get-Item -LiteralPath $zipPath).Length -gt 50MB) {
                Write-Warning "ZIP '$zipPath' exceeds Schoology's 50 MB upload limit. Create smaller ZIPs manually using photos from groups of grades, keeping the photos at the archive root."
            }
        }
        finally {
            if (Test-Path -LiteralPath $temporaryZipPath) {
                Remove-Item -LiteralPath $temporaryZipPath
            }
        }
    }
}
elseif ($Zip) {
    Write-Warning 'Photo export failures occurred; existing ZIP files are unchanged and no ZIP files will be created.'
}

[pscustomobject]@{
    OutputFolder = $outputFolder
    Grade = if ($PSBoundParameters.ContainsKey('Grade')) { $Grade } else { 'All' }
    Exported = $exported
    MatchedByName = $matchedByName
    SkippedStaff = $skippedStaff
    SkippedWithoutId = $skippedWithoutId
    MissingPhotos = $missing
    Failed = $failed
    CropSquare = [bool]$CropSquare
    ZipFiles = $zipFiles.ToArray()
}

if ($failed -gt 0) {
    throw "$failed photos failed to export. See the warnings above."
}
