# Reviewing public PDFs

Use this protocol for [issue 12](https://github.com/holmgr/unbound/issues/12). The survey counts warnings and annotations. A person decides whether anything important was lost or a reading task was blocked.

## Before opening any sample

1. The owner chooses 10–20 nonconfidential public PDFs spanning books, manuals, papers, reports and scans. Group editions, translations and revisions of the same work into one family.
2. Hold out at least one fifth of the families, rounding up. Keep each family entirely in R (development) or X (reserved). Leave at least one family in R. Follow the [input naming and storage rules](../fixtures.md#local-survey-inputs).
3. Keep the mapping, split and completed worksheet **outside the repository**. Record the date, macOS and Xcode versions, the commit containing these rules and the clean revision under test. Freeze the split and rules before measuring. Leave X unopened until the fixes have landed.

## First pass

After [bootstrap](../../TESTING.md#bootstrap), set `folder` to the external directory. From a clean checkout run the [survey](renderer.md#local-pdf-survey) once for R. Store the output locally with the run record. Keep first results even if the run fails.

```sh
git rev-parse HEAD
scripts/render-lab survey "$folder"
```

Match output lines to the selected files in numeric order. Check that the command succeeded and each file has one line. The lines contain totals only. Use [Unbound Dev](app.md#build-and-launch) from the same commit in an isolated test login to locate pages and check the actual reading experience. Open the local copies with ⌘O. Do not save them to the library.

For each readable PDF, use physical page numbers starting at one (⌘L). Select the first, middle (round up half the page count) and last pages. Add the first two other pages without warnings and the first page with each reported warning. If fewer pages qualify, take all available. Count overlapping selections once. Use the [Reader prompts](../../Sources/UnboundCore/ReadingFlow.swift) to distinguish graphics, layout, no selectable text and full-content warnings.

Compare Reader (⌘1) with Original (⌘2). Check reading order, missing lines, footnotes, tables, figures and line breaks. Follow each warning to check its destination, then return to the passage. Record whether a needed internal reference is reachable through Contents or page navigation. Do not follow external links.

If the survey yields no counts but Reader opens, keep the first result and check every page for warning prompts to select the same sample. If that is impractical or a reported warning cannot be located, mark warning coverage incomplete. A lab `crash` can mean rejected output and a `timeout` can mean slow extraction. Investigate both before attributing a crash or hang to the app.

For a copy restriction, verify Original alone. For a blocked open, record the obstacle and whether an authorized unlocked copy would help. Never collect passwords. Mark unavailable comparisons explicitly.

## Local worksheet

Copy these headings into the external run record. Keep a row even for an uneventful comparison. Repeat a page row for distinct problems.

```text
Run     date | rules commit | tested commit | macOS | Xcode | R or X | first or rerun
File    family | local ID | kind | survey outcome | open outcome | unavailable checks | blocked task or workaround | problem | severity
Page    local ID | physical page | selection reasons | warning | order and fidelity | Original destination | blocked task or workaround | problem | severity
```

## Ranking

| Grade | Observed impact |
| --- | --- |
| S0 | Confirmed crash or hang |
| S1 | Silently missing text or meaningful content (such as a diagram), wrong reading order or incorrect source destination |
| S2 | Needless warning or blocked navigation, including a password preventing access |
| S3 | Cosmetic defect with meaning and navigation intact |

Count a decorative rule as a needless warning only after confirming that Original adds no meaningful information. A useful scan warning with the right destination is expected. Record any unmet need for searchable text separately. Character differences and link counts alone establish no defect.

Group the same failure across files. Rank by worst observed grade first (S0 first), then by descending number of affected families. For problems still tied, use the larger share of reviewed pages affected. If any problem in that group has no page evidence, keep the group tied. Never assign a page count to a failed open.

For each family, divide distinct affected pages by all distinct pages compared in that family. Count each file and physical page pair once per problem, even if selected for multiple reasons. Average these fractions equally across families with comparisons, including zeroes. This keeps one long book from dominating. Leave equal shares tied.

## Reporting and follow-up

Publish only the tested commit, ranked problem descriptions, grades and aggregate assessment. Omit document names, identifiers, text, paths, captures, raw output and per-file figures. Explain separately whether to build internal navigation and password entry now, based on blocked tasks, affected families and available workarounds. Say when the sample lacks evidence for a decision.

For each top problem, reproduce it with an original synthetic fixture and link a separate issue with the expected and observed behavior. Keep fixes separate. After fixes, evaluate X **once** with the same rules using the [reserved command](renderer.md#local-pdf-survey). Record the first X result separately from R and any subsequent regression runs. Never tune against X or H01–H05.
