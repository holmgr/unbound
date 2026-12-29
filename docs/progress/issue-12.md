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

## Supplemental AI visual assessment

29 December 2026 · M1 reading quality · `5996a0b` · No app or extraction changes since the first survey. The human assessment remains open.

An off-repository sandbox helper linked the lab's core and rendering objects. It had no network entitlement and received only approved development inputs by pipe. After a synthetic control, the AI compared 52 single-page Light renderings of `NativeReader` with full-page PDFKit thumbnails from the document in `OriginalReader`. Separately, for all 42 warnings, the attributed link passed through the Reader delegate and the destination matched the expected physical page in Original. All 52 page-start anchors survived the session mode round trip. Actual mouse and keyboard delivery, return to a scrolled passage and continuous reading across pages remain untested here.

### Provisional priorities

These are candidates for human confirmation, ordered by the [review rules](../testing/survey.md#ranking). The sample deliberately includes warning pages. Its proportions cannot estimate prevalence across a library.

1. **S1 · Reading order and associations.** In four families (14.5% family-weighted share of reviewed pages), side material interrupted body text or labels lost their relationship to values. One callout moved past the next heading. The PDFKit string already had that inversion. Layout warnings offered a working route to Original.
2. **S1 · Unreliable scan text.** A visible quantity became a letter and a fraction was missing in Reader. PDFKit already returned the letter before reflow. None of the three fraction representations checked occurred in its text. A graphics warning gave no indication that the extracted quantities could be wrong.
3. **S1 · Mathematical notation.** An index lost its subscript formatting on a page without a warning, changing the apparent meaning of the expression.
4. **S1 · Code boundaries.** Input, output and adjacent exercises ran together. The graphics prompt did not identify lost line breaks.
5. **S2 · Unnecessary detours.** Twelve of the 42 prompts across eight families appeared unnecessary on visual inspection, including blank pages and repeated decoration. Preserve useful prompts for figures and image-only content.
6. **Potential S2 · Index navigation.** In one family, passing a printed index number to the physical page command landed on a different page from the embedded link target. Some destinations had no corresponding Contents entry. Confirm whether a reader gets blocked using Go to Page or Contents.

Each of the three lower-ranked S1 candidates affected one family. Their family-weighted page shares decreased from scan discrepancies to math to code, with no ties. Keep the individual ratios local because a single family's share can reveal its review counts.

Cosmetic issues included fragmented paragraphs, print hyphens, running furniture and visible object placeholders. Detailed notes and scores remain outside Git. Prioritize fidelity and clearer fallback guidance, then investigate navigation limited to destinations within the current PDF. Keep external actions disabled. Defer password entry pending evidence from an appropriate sample. No reserved works were opened. Confirm the findings with a person before filing ranked follow-ups with synthetic reproductions.

`scripts/test` passed with 592 Swift tests and driver replay. Independent review prompted clarification of the reference images, source-text checks, ranking and navigation limits. `python3 scripts/check-markdown.py` and `python3 Tests/Checks/markdown.py` passed. The local worksheet covered all 52 distinct selections. Temporary comparison images were removed.
