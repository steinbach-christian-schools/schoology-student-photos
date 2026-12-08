#Requires -Version 7.0
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if (-not $IsWindows) {
    throw 'These image-processing tests require Windows.'
}
Add-Type -AssemblyName System.Drawing

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
}

$testRoot = Join-Path ([IO.Path]::GetTempPath()) "schoology-photos-test-$([Guid]::NewGuid())"
$imageFolder = Join-Path $testRoot 'import' 'test-year' 'images'
$outputFolder = Join-Path $testRoot 'export' 'test-year'
$scriptPath = Join-Path $testRoot 'Export-SchoologyPhotos.ps1'
$dataPath = Join-Path $testRoot 'import' 'test-year' 'data.txt'
$powerSchoolPath = Join-Path $testRoot 'import' 'test-year' 'Students_export.txt'
$powerSchoolHeader = "STUDENTS.Student_Number`tSTUDENTS.dcid`tSTUDENTS.First_Name`tSTUDENTS.Last_Name"
$powerSchoolText = "$powerSchoolHeader`r0`t-100`tDeleted`tStudent`r1`t901`tPortrait`tTest Family`r2`t902`tLandscape`tTest`r3`t903`tMissing`tTest`r"
$expectedPhotos = @{ '001' = '00\1_901.jpg'; '2' = '12\1_902.jpg' }

try {
    $null = New-Item -ItemType Directory -Path $imageFolder -Force
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '..' 'Export-SchoologyPhotos.ps1') -Destination $scriptPath
    $records = @(
        [pscustomobject]@{ 'Student ID' = '001'; Grade = 'KDG'; 'Last Name' = 'Test Family'; 'First Name' = 'Portrait' }
        [pscustomobject]@{ 'Student ID' = '2'; Grade = '12'; 'Last Name' = 'Test'; 'First Name' = 'Landscape' }
        [pscustomobject]@{ 'Student ID' = ''; Grade = 'STA'; 'Last Name' = 'Test'; 'First Name' = 'NoId' }
        [pscustomobject]@{ 'Student ID' = '3'; Grade = '10'; 'Last Name' = 'Test'; 'First Name' = 'Missing' }
    )
    $records | Export-Csv -LiteralPath $dataPath -Delimiter "`t"
    Set-Content -LiteralPath $powerSchoolPath -Value $powerSchoolText -NoNewline

    foreach ($record in $records[0..1]) {
        $portrait = $record.'Student ID' -eq '001'
        $width = if ($portrait) { 80 } else { 121 }
        $height = if ($portrait) { 121 } else { 80 }
        $bitmap = [Drawing.Bitmap]::new($width, $height)
        $graphics = [Drawing.Graphics]::FromImage($bitmap)
        try {
            $graphics.Clear([Drawing.Color]::Red)
            $x = if ($portrait) { 0 } else { 20 }
            $y = if ($portrait) { 20 } else { 0 }
            $graphics.FillRectangle([Drawing.Brushes]::Lime, $x, $y, 80, 80)
            $photoName = '{0}{1}{2}.jpg' -f $record.Grade, $record.'Last Name', $record.'First Name'
            $bitmap.Save((Join-Path $imageFolder $photoName), [Drawing.Imaging.ImageFormat]::Jpeg)
        }
        finally {
            $graphics.Dispose()
            $bitmap.Dispose()
        }
    }

    $sourceHashes = @(Get-ChildItem -LiteralPath $imageFolder -File | Get-FileHash | Select-Object -ExpandProperty Hash)
    $result = & $scriptPath 'test-year' -Grade ' 12 '
    Assert-True ($result.Grade -eq '12' -and $result.Exported -eq 1 -and $result.SkippedWithoutId -eq 0 -and $result.MissingPhotos -eq 0) "Grade filtering must exclude all other records: $($result | ConvertTo-Json -Compress)"
    Assert-True (@(Get-ChildItem -LiteralPath $outputFolder -File -Recurse).Count -eq 1) 'Grade filtering exported another grade.'
    Assert-True (Test-Path -LiteralPath (Join-Path $outputFolder $expectedPhotos['2'])) 'Grade 12 DCID photo was not exported.'
    Assert-True (@(Get-ChildItem -LiteralPath $outputFolder -File).Count -eq 0) 'Photos must be placed in grade folders.'
    $caught = $false
    try { $null = & $scriptPath 'test-year' -Grade '11' }
    catch { $caught = $_.Exception.Message -like '*No records found for Grade*' }
    Assert-True $caught 'A grade with no records must be reported explicitly.'

    $warnings = @()
    $result = & $scriptPath 'test-year' -WarningVariable warnings -WarningAction SilentlyContinue
    Assert-True ($result.Exported -eq 2 -and $result.SkippedWithoutId -eq 0 -and $result.SkippedStaff -eq 1 -and $result.MissingPhotos -eq 1) 'Incorrect export/skip counts.'
    Assert-True ($warnings.Count -eq 2) 'Skipped staff and missing photo must both be reported.'
    Assert-True (@(Get-ChildItem -LiteralPath $outputFolder -File -Recurse).Count -eq 2) 'Unexpected output files.'
    foreach ($id in '001', '2') {
        $image = [Drawing.Bitmap]::new((Join-Path $outputFolder $expectedPhotos[$id]))
        try {
            Assert-True ($image.Width -eq 80 -and $image.Height -eq 80) 'Default crop must produce an 80x80 image.'
            foreach ($point in @(@(10, 10), @(70, 70))) {
                $pixel = $image.GetPixel($point[0], $point[1])
                Assert-True ($pixel.G -gt 200 -and $pixel.R -lt 50) 'Crop must retain the center, not the image edge.'
            }
        }
        finally { $image.Dispose() }
    }
    $afterHashes = @(Get-ChildItem -LiteralPath $imageFolder -File | Get-FileHash | Select-Object -ExpandProperty Hash)
    Assert-True (($sourceHashes -join ',') -eq ($afterHashes -join ',')) 'Source photos were modified.'

    $result = & $scriptPath 'test-year' -CropSquare:$false -WarningAction SilentlyContinue
    Assert-True (-not $result.CropSquare -and $result.Exported -eq 2) 'Copy-only mode failed.'
    foreach ($record in $records[0..1]) {
        $photoName = '{0}{1}{2}.jpg' -f $record.Grade, $record.'Last Name', $record.'First Name'
        $sourceHash = (Get-FileHash -LiteralPath (Join-Path $imageFolder $photoName)).Hash
        $outputHash = (Get-FileHash -LiteralPath (Join-Path $outputFolder $expectedPhotos[$record.'Student ID'])).Hash
        Assert-True ($sourceHash -eq $outputHash) 'Copy-only mode must preserve original bytes and replace prior exports.'
    }

    $result = & $scriptPath 'test-year' -Grade '00' -WarningAction SilentlyContinue
    Assert-True ($result.Grade -eq '00' -and $result.Exported -eq 1) 'Grade 00 must match KDG.'
    $records[0].Grade = '1'
    $records | Export-Csv -LiteralPath $dataPath -Delimiter "`t"
    Copy-Item -LiteralPath (Join-Path $imageFolder 'KDGTest FamilyPortrait.jpg') -Destination (Join-Path $imageFolder '1Test FamilyPortrait.jpg')
    $result = & $scriptPath 'test-year' -Grade '01'
    Assert-True ($result.Grade -eq '01' -and $result.Exported -eq 1) 'Padded grade filter must match an unpadded grade.'
    Assert-True (Test-Path -LiteralPath (Join-Path $outputFolder '01\1_901.jpg')) 'Grade 1 folder must be zero-padded.'
    $records[0].Grade = 'KDG'

    $records[1].'Student ID' = '001'
    $records | Export-Csv -LiteralPath $dataPath -Delimiter "`t"
    $caught = $false
    try { $null = & $scriptPath 'test-year' -WarningAction SilentlyContinue }
    catch { $caught = $_.Exception.Message -like '*Duplicate Student ID*' }
    Assert-True $caught 'Duplicate IDs must fail rather than overwrite a student photo.'

    $records[1].'Student ID' = '2'
    $records | Export-Csv -LiteralPath $dataPath -Delimiter "`t"

    foreach ($case in @(
        @{ Text = "$powerSchoolHeader`n1`t901`tPortrait`tTest Family`n3`t903`tMissing`tTest"; Error = '*No PowerSchool DCID match*' }
        @{ Text = "$powerSchoolText`r2`t999`tOther`tStudent"; Error = '*Duplicate PowerSchool student number*' }
        @{ Text = ($powerSchoolText -replace '2\t902', "2`t901"); Error = '*Duplicate PowerSchool DCID*' }
        @{ Text = ($powerSchoolText -replace '2\t902', "2`t-1"); Error = '*Invalid PowerSchool DCID*' }
    )) {
        Set-Content -LiteralPath $powerSchoolPath -Value $case.Text -NoNewline
        $caught = $false
        try { $null = & $scriptPath 'test-year' -WarningAction SilentlyContinue }
        catch { $caught = $_.Exception.Message -like $case.Error }
        Assert-True $caught "PowerSchool validation did not report: $($case.Error)"
    }
    Set-Content -LiteralPath $powerSchoolPath -Value ($powerSchoolText -replace "`r", "`r`n") -NoNewline
    $result = & $scriptPath 'test-year' -Grade '12' -WarningAction SilentlyContinue
    Assert-True ($result.Exported -eq 1) 'CRLF PowerSchool records must be supported.'

    $quotedPowerSchoolLines = @(ConvertFrom-Csv -InputObject ($powerSchoolText -split '\r') -Delimiter "`t" |
        Select-Object 'STUDENTS.dcid', 'STUDENTS.Student_Number', 'STUDENTS.First_Name', 'STUDENTS.Last_Name' |
        ConvertTo-Csv -Delimiter "`t")
    foreach ($separator in @("`r", "`n", "`r`n")) {
        Set-Content -LiteralPath $powerSchoolPath -Value ($quotedPowerSchoolLines -join $separator) -NoNewline
        $inputHash = (Get-FileHash -LiteralPath $powerSchoolPath).Hash
        $result = & $scriptPath 'test-year' -Grade '12'
        Assert-True ($result.Exported -eq 1 -and $result.MatchedByName -eq 0) 'Quoted headers and fields with reordered columns must support ID matching.'
        Assert-True (Test-Path -LiteralPath (Join-Path $outputFolder '12\1_902.jpg')) 'Quoted DCID must produce the correct filename.'
        Assert-True ((Get-FileHash -LiteralPath $powerSchoolPath).Hash -eq $inputHash) 'Quoted input must not be modified.'
    }

    $fallbackRecord = [pscustomobject]@{ 'Student ID' = ''; Grade = '3/4'; 'Last Name' = 'Fallback'; 'First Name' = 'New' }
    $fallbackText = "$powerSchoolText`r4`t904`t NEW `t fallback `r"
    @($records) + @($fallbackRecord) | Export-Csv -LiteralPath $dataPath -Delimiter "`t"
    $quotedFallbackLines = @(ConvertFrom-Csv -InputObject ($fallbackText -split '\r') -Delimiter "`t" |
        Select-Object 'STUDENTS.dcid', 'STUDENTS.Student_Number', 'STUDENTS.First_Name', 'STUDENTS.Last_Name' |
        ConvertTo-Csv -Delimiter "`t")
    Set-Content -LiteralPath $powerSchoolPath -Value ($quotedFallbackLines -join "`r") -NoNewline
    Copy-Item -LiteralPath (Join-Path $imageFolder 'KDGTest FamilyPortrait.jpg') -Destination (Join-Path $imageFolder '34FallbackNew.jpg')
    $result = & $scriptPath 'test-year' -Grade '34'
    Assert-True ($result.Exported -eq 1 -and $result.MatchedByName -eq 1 -and $result.SkippedWithoutId -eq 0) 'Name fallback must match quoted fields case-insensitively with trimmed names.'
    Assert-True (Test-Path -LiteralPath (Join-Path $outputFolder '34\1_904.jpg')) 'Combined grade must use source prefix 34 and destination folder 34.'
    $result = & $scriptPath 'test-year' -Grade '3/4'
    Assert-True ($result.Grade -eq '34' -and $result.Exported -eq 1) 'Combined grade filter must accept 3/4 as an alias for 34.'

    $fallbackRecord.'Student ID' = '999'
    @($records) + @($fallbackRecord) | Export-Csv -LiteralPath $dataPath -Delimiter "`t"
    $result = & $scriptPath 'test-year' -Grade '34'
    Assert-True ($result.MatchedByName -eq 1 -and $result.Exported -eq 1) 'Name fallback must also resolve an unmatched nonempty Student ID.'
    $fallbackRecord.'Student ID' = ''

    $fallbackRecord.Grade = 'STA'
    @($records) + @($fallbackRecord) | Export-Csv -LiteralPath $dataPath -Delimiter "`t"
    $result = & $scriptPath 'test-year' -WarningAction SilentlyContinue
    Assert-True ($result.MatchedByName -eq 0 -and $result.SkippedStaff -eq 2) 'STA records must never be matched by name.'
    $fallbackRecord.Grade = '3/4'

    $reservedRecord = [pscustomobject]@{ 'Student ID' = ''; Grade = '12'; 'Last Name' = 'Test Family'; 'First Name' = 'Portrait' }
    @($records) + @($reservedRecord) | Export-Csv -LiteralPath $dataPath -Delimiter "`t"
    $result = & $scriptPath 'test-year' -Grade '12' -WarningAction SilentlyContinue
    Assert-True ($result.MatchedByName -eq 0 -and $result.SkippedWithoutId -eq 1 -and $result.Exported -eq 1) 'Name fallback must not reuse an ID-matched PowerSchool student from another grade.'

    @($records) + @($fallbackRecord) | Export-Csv -LiteralPath $dataPath -Delimiter "`t"
    Set-Content -LiteralPath $powerSchoolPath -Value "$fallbackText`r5`t905`tNew`tFallback" -NoNewline
    $caught = $false
    try { $null = & $scriptPath 'test-year' -Grade '34' }
    catch { $caught = $_.Exception.Message -like '*Ambiguous PowerSchool name match*' }
    Assert-True $caught 'Ambiguous names must not select an arbitrary student.'

    Set-Content -LiteralPath $powerSchoolPath -Value $fallbackText -NoNewline
    @($records) + @($fallbackRecord, $fallbackRecord) | Export-Csv -LiteralPath $dataPath -Delimiter "`t"
    $caught = $false
    try { $null = & $scriptPath 'test-year' -Grade '34' }
    catch { $caught = $_.Exception.Message -like '*Duplicate PowerSchool DCID*' }
    Assert-True $caught 'Two name-matched photo records must not reuse a DCID.'

    $records | Export-Csv -LiteralPath $dataPath -Delimiter "`t"
    Set-Content -LiteralPath $powerSchoolPath -Value $powerSchoolText -NoNewline
    Assert-True (@(Get-ChildItem -LiteralPath $outputFolder -Filter '*.zip' -File).Count -eq 0) 'ZIP creation must be opt-in.'
    $zipPath = Join-Path $outputFolder 'Grade 12.zip'
    Copy-Item -LiteralPath (Join-Path $outputFolder '12\1_902.jpg') -Destination (Join-Path $outputFolder '12\1_99999.jpg')
    $result = & $scriptPath 'test-year' -Grade '12' -CropSquare:$false -Zip
    Assert-True ($result.ZipFiles.Count -eq 1 -and $result.ZipFiles[0] -eq $zipPath) 'Selected grade must create the expected ZIP and report its path.'
    $archive = [IO.Compression.ZipFile]::OpenRead($zipPath)
    try {
        Assert-True ($archive.Entries.Count -eq 1 -and $archive.Entries[0].FullName -eq '1_902.jpg') 'ZIP must contain only current grade photos at the root, excluding stale files.'
        $extractedPath = Join-Path $testRoot 'extracted.jpg'
        [IO.Compression.ZipFileExtensions]::ExtractToFile($archive.Entries[0], $extractedPath)
        Assert-True ((Get-FileHash -LiteralPath $extractedPath).Hash -eq (Get-FileHash -LiteralPath (Join-Path $outputFolder '12\1_902.jpg')).Hash) 'ZIP photo bytes must match the exported image.'
    }
    finally { $archive.Dispose() }

    $gradeZipHash = (Get-FileHash -LiteralPath $zipPath).Hash
    $allZipPath = Join-Path $outputFolder 'All Grades.zip'
    Set-Content -LiteralPath $allZipPath -Value 'old archive'
    $result = & $scriptPath 'test-year' -Zip -WarningAction SilentlyContinue
    Assert-True ($result.ZipFiles.Count -eq 1 -and $result.ZipFiles[0] -eq $allZipPath) 'Without a filter, ZIP must create one combined archive.'
    $archive = [IO.Compression.ZipFile]::OpenRead($allZipPath)
    try {
        $entryNames = @($archive.Entries.FullName | Sort-Object)
        Assert-True ($entryNames.Count -eq 2 -and ($entryNames -join ',') -eq '1_901.jpg,1_902.jpg') 'Combined ZIP must contain all current photos at the root and replace the old archive.'
    }
    finally { $archive.Dispose() }
    Assert-True ((Get-FileHash -LiteralPath $zipPath).Hash -eq $gradeZipHash) 'An unfiltered ZIP export must not refresh existing per-grade ZIPs.'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $outputFolder 'Grade 00.zip'))) 'An unfiltered export must not create per-grade ZIPs.'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $outputFolder 'Grade 10.zip'))) 'A grade with only missing photos must not produce an empty archive.'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $outputFolder 'Grade 01.zip'))) 'Stale grade folders must not be archived.'
    $zipHash = (Get-FileHash -LiteralPath $zipPath).Hash
    $allZipHash = (Get-FileHash -LiteralPath $allZipPath).Hash

    $lockedArchive = [IO.File]::Open($zipPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
    try {
        $caught = $false
        try { $null = & $scriptPath 'test-year' -Grade '12' -Zip }
        catch { $caught = $true }
        Assert-True $caught 'Archive replacement errors must stop the script.'
    }
    finally { $lockedArchive.Dispose() }
    Assert-True ((Get-FileHash -LiteralPath $zipPath).Hash -eq $zipHash) 'Archive replacement errors must preserve the existing ZIP.'
    Assert-True (@(Get-ChildItem -LiteralPath $outputFolder -Filter '*.zip' -File | Where-Object { $_.Name -notlike 'Grade *.zip' -and $_.Name -ne 'All Grades.zip' }).Count -eq 0) 'Failed ZIP replacement must clean up temporary files.'

    Set-Content -LiteralPath (Join-Path $imageFolder '12TestLandscape.jpg') -Value 'not an image'
    $caught = $false
    $warnings = @()
    try { $null = & $scriptPath 'test-year' -Zip -WarningVariable warnings -WarningAction SilentlyContinue }
    catch { $caught = $_.Exception.Message -like '1 photos failed to export*' }
    Assert-True $caught 'Corrupt images must cause an explicit failure.'
    Assert-True (@($warnings | Where-Object { "$_" -like '*Failed to export*' }).Count -eq 1) 'Corrupt-image details must be reported.'
    Assert-True (@(Get-ChildItem -LiteralPath $outputFolder -Filter '*.tmp' -Recurse).Count -eq 0) 'Temporary images were not cleaned up.'
    Assert-True ((Get-FileHash -LiteralPath $zipPath).Hash -eq $zipHash) 'Failed image exports must not replace existing ZIPs.'
    Assert-True ((Get-FileHash -LiteralPath $allZipPath).Hash -eq $allZipHash) 'Failed image exports must preserve the combined ZIP.'
    Assert-True (@(Get-ChildItem -LiteralPath $outputFolder -Filter '*.zip' -File | Where-Object { $_.Name -notlike 'Grade *.zip' -and $_.Name -ne 'All Grades.zip' }).Count -eq 0) 'Temporary ZIP files were not cleaned up.'

    Copy-Item -LiteralPath (Join-Path $imageFolder 'KDGTest FamilyPortrait.jpg') -Destination (Join-Path $imageFolder '12TestLandscape.jpg') -Force
    & {
        function Compress-Archive {
            [CmdletBinding()]
            param([string[]]$LiteralPath, [string]$DestinationPath, [string]$CompressionLevel)

            $stream = [IO.File]::Open($DestinationPath, [IO.FileMode]::CreateNew)
            try { $stream.SetLength($archiveBytes) }
            finally { $stream.Dispose() }
        }

        foreach ($archiveBytes in @(50MB, (50MB + 1))) {
            $sizeWarnings = @()
            $result = & $scriptPath 'test-year' -Grade '12' -CropSquare:$false -Zip -WarningVariable sizeWarnings -WarningAction SilentlyContinue
            Assert-True ($result.ZipFiles.Count -eq 1 -and (Get-Item -LiteralPath $zipPath).Length -eq $archiveBytes) 'Oversized archives must be kept and reported.'
            $limitWarnings = @($sizeWarnings | Where-Object { "$_" -like '*50 MB upload limit*' })
            if ($archiveBytes -eq 50MB) {
                Assert-True ($limitWarnings.Count -eq 0) 'An archive exactly at 50 MB must not trigger the limit warning.'
            }
            else {
                Assert-True ($limitWarnings.Count -eq 1 -and "$($limitWarnings[0])" -like '*manually*groups of grades*') 'An archive over 50 MB must warn and suggest manual ZIP groups.'
            }
        }
    }

    Write-Output 'All photo export tests passed.'
}
finally {
    if (Test-Path -LiteralPath $testRoot) {
        Remove-Item -LiteralPath $testRoot -Recurse -Force
    }
}
