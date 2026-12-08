# Public-release security review

Review date: 2026-12-08

Reviewed revision: `3058094`

## Summary

The review found no student data, photos, ZIP archives, or credentials in tracked
files or reachable Git history. No high-confidence exploitable code
vulnerabilities were reported. One privacy concern should be considered before
making the repository public.

| # | Severity | File | Lines | Vulnerability | Confidence |
|---|----------|------|-------|---------------|------------|
| 1 | 🟡 MEDIUM | Git author metadata | N/A | Contributor name and direct, non-noreply email would become public through commit history | 9/10 |

## Finding: contributor identity in Git history

The reachable history contains an identifiable contributor name and a direct
email address in author metadata, including commit `3058094`. Publishing the
repository would make this information available to visitors and automated
scrapers.

This is a privacy consideration, not an exploitable code vulnerability. If the
identity and contact information are intentionally public, no change is needed.
Otherwise, obtain approval and rewrite the affected history before publication,
using an appropriate GitHub noreply address. An ordinary new commit does not
remove metadata from earlier commits.

The contributor's name and email are deliberately not reproduced in this report.
No history rewriting or code changes were performed as part of this review.

## Student files and exports

[.gitignore](.gitignore) lines 1-2 ignore `import/*` and `export/*`.
Local input text files, student photos, and generated ZIP archives are present,
but were not tracked and did not appear in the reachable Git history inspected.
Keep these files private:

- Do not force-add ignored input or output files.
- Do not share the entire local working directory as a downloadable archive.
- Check staged files before each commit, especially when changing ignore rules.

## Publication recommendation

The reviewed repository appears suitable for publication if the contributor
metadata is intentionally public and student input/output files remain excluded.
This assessment does not authorize publishing student records or photos.

## Scope and limitations

The read-only review inspected relevant code, tracked paths, ignore rules,
27 reachable commits, and three unreachable Git blobs. It did not establish
remote repository visibility or whether copies of sensitive files exist
elsewhere. Absence of reported findings is not a guarantee that the project is
free of vulnerabilities.
