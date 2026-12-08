# Schoology student photos

## TL;DR

1. [Export student data from PowerSchool](#generating-students_exporttxt-in-powerschool).
   Place `Students_export.txt` and the photo provider's `data.txt` in
   `import\<year-name>\`, with the original photos in `images\`.
2. Run in PowerShell 7 on Windows:

   ```powershell
   .\Export-SchoologyPhotos.ps1 '2026-27' -Zip
   # Or export just one grade:
   .\Export-SchoologyPhotos.ps1 '2026-27' -Grade 12 -Zip
   ```

3. Find square-cropped `1_<STUDENTS.dcid>.jpg` photos in
   `export\<year-name>\<grade>\`. `-Zip` creates `All Grades.zip`, or
   `Grade <grade>.zip` when filtering, in the year folder. Kindergarten is `00`;
   combined grade `3/4` is `34`.
4. In Schoology, go to **Tools > User Management > Roles/Advanced >
   Import User Pictures** to upload the generated pictures.

## Usage

Run with PowerShell 7 on Windows:

```powershell
.\Export-SchoologyPhotos.ps1 -FolderName '2026-27'
```

If the folder name is omitted, PowerShell prompts for it. Paths are relative to
the script, not the current working directory.

To export only Grade 12:

```powershell
.\Export-SchoologyPhotos.ps1 '2026-27' -Grade '12'
```

Omit `-Grade` to process all grades. Numeric filters accept either `1` or `01`,
for example. Kindergarten accepts `0`, `00`, `K`, `KG`, `KDG`, or `Kindergarten`.
Matching ignores case and surrounding whitespace. A grade with no records raises
an error. Filtering does not remove existing exports from other grades.
Combined grade `3/4` is exported to `34` and selected by `-Grade 34` or
`-Grade '3/4'`; its source
photos use the prefix `34` rather than `3/4`.

The script reads `import\<folder-name>\data.txt` as a tab-separated file with
`Student ID`, `Grade`, `Last Name`, and `First Name` columns. It matches photos in
`import\<folder-name>\images` using `<Grade><Last Name><First Name>.jpg`
(for example, `10SmithJane.jpg`).

It also reads `import\<folder-name>\Students_export.txt`, a tab-separated
PowerSchool export containing `STUDENTS.Student_Number`, `STUDENTS.dcid`,
`STUDENTS.First_Name`, and `STUDENTS.Last_Name`.
The photo data's `Student ID` is matched to `STUDENTS.Student_Number` to find the
DCID; leading zeros in student numbers do not affect matching. CR-only, LF, and
CRLF record separators are supported. Headers and fields may be quoted or
unquoted, and columns may be in any order. Standard CSV quoting is parsed
automatically; quotes do not become part of IDs, names, or output filenames.

STA records are excluded. For other records without a matching Student ID,
the script attempts an exact first-and-last-name match, ignoring case and
surrounding whitespace, against PowerSchool students whose numbers do not appear
anywhere in the photo data (even when filtering to one grade). It does not guess
nicknames or fuzzy matches. Ambiguous names or reused DCIDs raise an error before
exporting; unmatched records without IDs are warned about and skipped. The
summary includes `MatchedByName` and `SkippedStaff`. Use `-Verbose` to see each
successful name match. Neither input file is modified.

Photos are center-cropped to a square without resizing and saved as JPEGs named
`1_<STUDENTS.dcid>.jpg` in `export\<folder-name>\<grade>`. Grade folders are
`00` (kindergarten), `01`, `02`, through `12`, plus `34` for combined grade `3/4`.
For example, a Grade 12 student
with DCID 2902 is saved to `export\2026-27\12\1_2902.jpg`.
Originals remain unchanged.
Existing matching export files are replaced; unrelated export files are not
removed. By default, the output folder contains photos rather than ZIP archives.
Old exports named with Student IDs directly in the year
folder are not migrated or deleted; use the new grade folders for imports.

## Generating Students_export.txt in PowerSchool

1. Open **Data Export Manager** in PowerSchool and select the **Export** tab.
2. Under **Select Columns to Export**, select:
   - **Category:** `Student Information`
   - **Export From:** `Students`
3. Expand **STUDENTS** and select these four fields. Keep **Labels Used on
   Export** exactly as shown:

   | Field | Labels Used on Export |
   | --- | --- |
   | `dcid` | `STUDENTS.dcid` |
   | `Student_Number` | `STUDENTS.Student_Number` |
   | `First_Name` | `STUDENTS.First_Name` |
   | `Last_Name` | `STUDENTS.Last_Name` |

   Use `dcid`, not `ID`. The column order shown above is not required,
   the script accepts any order.
4. Click **Next** and review any filtering options. Include all students needed
   for the photo import, including students who need to be matched by name.
   Continue to **Export Summary and Output Options** and check that **Records
   to Export** is appropriate for your selection.
5. Set the output options:

   | Option | Value |
   | --- | --- |
   | Export File Name | `Students_export.txt` |
   | Line Delimiter | `CR` |
   | Field Delimiter | `Tab` |
   | Character Set | `UTF-8` if available; otherwise `Windows ANSI` (see below) |
   | Include Column Headers | Checked |
   | Surround "field values" in Quotes | Checked |

   Testing used **Windows ANSI**. The script reads UTF-8, so UTF-8 is
   recommended to preserve accented names. If exporting Windows ANSI, convert
   the download to UTF-8 before running the script: in VS Code, click the encoding
   in the status bar, choose **Reopen with Encoding** and the matching Windows
   encoding, then choose **Save with Encoding** > **UTF-8**.
6. Complete the export and download the file. Place it beside `data.txt` at
   `import\<year-name>\Students_export.txt`, for example:

   ```text
   import\2026-27\
       data.txt
       Students_export.txt
       images\
   ```

   Keep the header labels, tab separators, and quotes intact. Do not rename the
   fields or save the file as comma-separated CSV.
7. Run the photo export, optionally packaging all exported photos into one ZIP:

   ```powershell
   .\Export-SchoologyPhotos.ps1 '2026-27' -Zip
   ```

## ZIP archives

Add `-Zip` to package the exported photos:

```powershell
.\Export-SchoologyPhotos.ps1 '2026-27' -Grade '12' -Zip
.\Export-SchoologyPhotos.ps1 '2026-27' -Zip
```

With a grade filter, this creates `export\2026-27\Grade 12.zip`. Without a filter,
it creates a single `export\2026-27\All Grades.zip` containing photos from all
exported grades. Filtered ZIPs use the grade folder number (for example,
`Grade 00.zip`, `Grade 01.zip`, and `Grade 34.zip`).
This replaces the previous behavior of creating one ZIP per grade when no
filter was specified.
Existing matching ZIP files are replaced, not appended to. Other ZIPs remain
unchanged. Each ZIP contains only photos successfully exported in this run,
directly at the archive root; stale photos and other files are excluded.
Missing photos are still warned about and omitted. No empty ZIPs are created.
If image export fails, no ZIPs are created or replaced. Archives are built in
temporary files before replacing existing ZIPs, and archive errors stop the
script. The summary's `ZipFiles` lists the created archives.

Schoology limits uploads to **50 MB**. If the completed ZIP exceeds 50 MB
(52,428,800 bytes), the script warns but keeps the archive. Manually create
smaller ZIPs containing photos from groups of grades; keep the
`1_<STUDENTS.dcid>.jpg` files directly at each archive's root, not inside grade
folders. Existing per-grade ZIPs from earlier runs are not deleted or refreshed
by an unfiltered export. To regenerate a particular grade's ZIP, specify
`-Grade <grade> -Zip`.

To copy photos without cropping or re-encoding:

```powershell
.\Export-SchoologyPhotos.ps1 '2026-27' -CropSquare:$false
```

Copy-only mode also works outside Windows. Records without an ID or unique name
match and missing photos are skipped with warnings and counted in the summary. Nonempty
IDs must be numeric and unique. Missing/ambiguous PowerSchool matches, invalid
DCIDs, duplicate matched DCIDs, and invalid grades stop the script before
exporting. The PowerSchool download may include archived/deleted records;
DCIDs are validated only for students selected for this export.
Image processing errors are reported individually; other photos are still
processed, and the script raises an error after displaying the summary.

## Uploading to Schoology

In Schoology, go to **Tools > User Management > Roles/Advanced**, then click
the **Import User Pictures** button.

Upload the exported images using
`https://[school].schoology.com/users/manage/edit/moreinfo/import_pictures`.
Replace `[school]` in the URL with your school's Schoology subdomain. Use the
generated photos in `export\<year-name>\<grade>`, named `1_<STUDENTS.dcid>.jpg`.

## Tests

Run the focused tests (synthetic photos only; no student data required):

```powershell
.\tests\Test-Export-SchoologyPhotos.ps1
```

## License

This project is licensed under the [MIT License](LICENSE).
