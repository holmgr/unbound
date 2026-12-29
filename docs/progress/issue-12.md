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
