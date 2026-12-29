# Issue 12 · Public PDF reading review

29 December 2026 · M1 reading quality · base `eb98995`, protocol `6f1450d` and `fb093f9` · macOS 27.3 (26C62), arm64, Xcode 27.3 (27C47)

**Pending owner sample and human review.** No publisher PDFs were measured. There is no empirical ranking yet. The [worksheet](../testing/survey.md) freezes the rules before the first run. Within a severity grade, prioritize independent families, then average the affected share of sampled pages across families so that a longer manual cannot dominate by volume.

## Current recommendation

- Defer internal link navigation until reviewers identify blocked cross-references and check whether Contents or Go to Page suffices. [Original](../../Sources/UnboundRendering/OriginalReader.swift) suppresses PDF actions. [Annotation counts](../../Sources/UnboundFixtures/SurveyMetrics.swift) alone cannot establish that readers needed those links. Keep external actions disabled during evaluation.
- Defer password entry until reviewers identify documents they cannot use with an authorized unlocked copy. [Locked files](../../Sources/UnboundCore/Extraction/SourcePDF.swift) fail at open. Copy restrictions can still allow Original and should be counted separately.

These are provisional scope recommendations. Revisit both with the ranked results.

## Verification

- `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'SourcePDFTests|DocumentPermissionTests'` passed 10 tests. `python3 Tests/Checks/measurements.py` passed 14 checks including the signed survey sandbox, synthetic R/X selection, timeout and rejected output.
- `scripts/test` passed on `6f1450d` with 592 Swift tests, Debug build and driver discovery and replay. No app, UI or lab code changed. Native UI and release checks are outside this documentation change.
- Independent review identified silent diagram loss without a grade and missing warning coverage after a failed survey. `fb093f9` assigns S1 for silent loss of meaningful content and requires manual enumeration or an explicit coverage gap. `python3 scripts/check-markdown.py`, `python3 Tests/Checks/markdown.py` and `git diff --cached --check` passed for both changes.
- A second independent review of `eb98995...fb093f9` confirmed both corrections and found no remaining defects in the protocol. `scripts/test` passed again with the revised protocol and draft evidence, including 592 Swift tests and driver replay.

Next, the owner selects the off-repository sample and records the family split. Measure R, complete the human comparisons and publish only aggregate findings. File each top problem separately with a synthetic reproduction. Keep X untouched until after fixes.

## First development survey

29 December 2026 · M1 reading quality · clean `cbc518f` · [rules](../testing/survey.md) frozen at `fb093f9` · macOS 27.3 (26C62), arm64, Xcode 27.3 (27C47)

The owner approved 15 public works in independent families. Each of the five categories contributed two development families and one reserved family. The split and run record were saved outside the checkout before acquisition. Only the ten development PDFs were downloaded. The five reserved works remain untouched for post-fix evaluation.

`scripts/render-lab survey "$folder"` exited 0 on the first run. All ten records passed `survey_record` validation with outcome `ok`. This establishes successful extraction in the lab. Human comparisons are pending.

- All ten families had layout warnings, nine had graphics warnings and four had `noText` warnings. No density or copy-restriction warnings appeared. In five families every page carried a warning.
- The mean share of pages with a warning was **95.8%**, weighting families equally. A warning can correctly direct the reader to Original. Check whether the prompts preserve access to meaningful content or interrupt otherwise readable passages before ranking any problem.
- Six families contained internal link annotations. Check whether readers can reach needed destinations using Contents or Go to Page before prioritizing link support. No survey record returned `password`, so this sample provides little evidence about demand for password entry. Both recommendations remain provisional.

A separate local sandbox helper used the same build of `SourcePDF.readingPage(at:)` to locate warnings. It received bytes by pipe with no network entitlement and returned only warning codes. A synthetic control passed. All page and warning totals matched the preserved first run. An independent calculation of the sampling rules confirmed 52 distinct page comparisons in the local worksheet, including ten without warnings. The first run and the supplemental inventory remain separate.

Independent review caught an overstatement about `noText`. [Filtering a running header or page number](../../Sources/UnboundCore/Extraction/ReadingPage.swift) can also produce this warning. The counts above describe warnings only. `scripts/test` passed with 592 Swift tests and driver replay. `python3 scripts/check-markdown.py` and `python3 Tests/Checks/markdown.py` cover the documentation change.

**Pending** A person must compare Reader and Original on those pages and record any blocked tasks. Then rank confirmed problems, revisit both recommendations and file separate issues with synthetic reproductions. No problem severity has been inferred from warning frequency.
