# Synthetic corpus and scoring protocol

All manual prose, typesetting and diagrams in this repository were created for Unbound tests. No publisher content or external data is needed. The development target [UnboundFixtures](../Sources/UnboundFixtures) writes PDF 1.4 bytes in memory with standard PDF fonts and deterministic object offsets. It must never enter the reader archive. Page indices below start at zero and bounds use unrotated PDF points from the lower left. Use unique, in-memory UUID markers for private trials. Never store a private trial output or print its text.

## A Field Guide to Tides

| Revision | Expected order | Required anchor pages |
| --- | --- | --- |
| original | opening, readings, gauge, notebook | 1 |
| inserted | opening, new reference chapter, readings, gauge, notebook | 2 |
| duplicated | opening, readings, readings, gauge, notebook | 1 and 2, ambiguous |
| deleted | opening, gauge, notebook | none, unresolved |

- The opening includes the title, italic subtitle, two paragraphs, genuine compound “weather-worn”, subheading and three ordered steps. The new chapter begins “Choosing a reference point”.
- The readings page starts with “Reading the water”. After “A second observation” and the waiting instructions, locate **Compare the two readings before you leave.** at x 72, baseline 446. It precedes the second-mark instructions and italic closing line. Preserve both occurrences in the duplicate.
- The gauge is mixed content. A vector drawing occupies x 72–492 and y 310–545 between the introduction and “Figure 1. The harbor gauge”. Selectable text alone is incomplete. Require the exact page in Original whenever the diagram cannot be faithfully represented.
- The notebook contains two lines of fixed-width code, beginning `tide --station east`, and the final paragraph. Do not join the command lines. Repeated running heads and page numbers are furniture.

## Pre-evaluation rules

Freeze the [verification thresholds](../TESTING.md#evidence-by-milestone) before evaluating held-out material. The four development revisions are related and must stay in the same partition. The protected variant is an isolation check, not an additional quality sample. Reserve at least 20% of the expanded independent documents by family. Do not tune against that subset. Record the first score and every subsequent rerun separately.

Normalize to NFC and split on Unicode whitespace. Join a wrap hyphen only at an explicitly annotated location. Preserve other punctuation, case, compounds and digits. Compare each clean document with its independently transcribed expected sequence using unit-cost word edit distance. Require at least 99% per document, all ordered passages, correct source links and no false fallback on designated clean passages. Score chapter order and diagram retention separately. Require all marked gaps to be identified. For supported manuals, require all marked structures or an explicit working Original fallback. Inspect figure meaning and reading order manually. Performance budgets in TESTING.md remain unchanged. Timing, renderer and held-out gates require their own evidence.

## Reading-quality corpus

The [corpus checks](../Tests/UnboundCoreTests/Corpus) create real PDFs locally. The prose, numbers, layout and diagrams were authored for these tests. No imported documents, private inputs or downloaded fonts. Keep T1–T4 together. The frozen set has 24 documents in 21 families. H01–H05 are reserved for evaluation after development, five of 24 documents (20.8%) and five of 21 families (23.8%). The scale inputs below do not count toward this split.

The tests compare each clean document with a separate transcript and verify every required phrase in order on the specified page. Each phrase must round-trip through the shared Reader offset map, its matched source line must equal PDFKit's underlying text and its selection must cover the marked baseline within two PDF points. Manual labels can additionally require block kind, exact code spacing and warning reason. Check warning links at the page level and activation through the native view. The scorer has deliberately broken controls for missing pages, bad order, missing warnings, false fallback and incorrect links. It emits only document codes and counts.

| Set | Reading evidence |
| --- | --- |
| T1–T4 | The four Field Guide revisions above. Count the inserted section once, both identical chapters in T3 and no water observations in T4. |
| D01–D02 | A letter with a right-aligned date and a two-page essay with recurring running head and alternating outer page numbers. |
| D03 | Floating gardens. Word 10 allows a line break in “foot-paths”. Retain the genuine hyphens in “hand-painted”, “flat-bottomed” and “well-worn”. |
| D04 | A short story with quoted dialogue, punctuation, time and a chapter title. |
| D05 | A 96-page workshop journal with a heading, quantities and required observations on every page. All entries belong to one family. |
| D06–D07 | Preserve the order of three rain gauge instructions and the logbook interpreter's two indented lines, including punctuation. |
| D08 | The map contains a blue stream, a path and the bridge. Require the exact page in Original even when all labels are selectable. |
| D09 | A Quartz document made with Times and Core Text. Fewer glyphs than characters must be drawn for the first line. The transcript uses ordinary letter sequences. |
| D10 | Quartz produces an opening page, a simulated scan with two entries and a page with the same bitmap plus a selectable caption. Require both gaps. |
| D11–D12 | Side-by-side prose and a gridless inventory. Preserve the surrounding passages and flag each page for Original. |
| D13–D14 | A raised exponent and a rotated spine title must trigger layout warnings even on a page of selectable text. |
| D15 | Preserve three bullet items as separate ordered blocks. |
| H01–H02 | Two complete prose transcripts. An accented café scene with embedded fonts and a two-chapter keeper story with a genuine compound. |
| H03 | An indented shelf card configuration with leading zeros, a heading and instructions. |
| H04 | A two-page sewing manual. Confirm the selectable caption and link to a diagram of four squares. |
| H05 | A luggage stub with perpendicular text. Flag the layout and keep the horizontal instructions in order. |

Layout warnings use geometry and PDF paint operators. A rotated baseline, text rise, invisible text, exceptional spacing or two differently sized baselines in one selection can signal lost meaning. The controls exercise these cases. No general table or formula recognition guarantee.

## Performance inputs

[ScaleManual](../Sources/UnboundFixtures/ScaleManual.swift) generates two development benchmarks. Do not count repetitions or these synthetic performance inputs as independent held-out documents.

- Coastal Observations has 300 pages, seven three-line records per page, 2,100 numbered observations and a running head. Confirm Station 1 and Station 300, warning-free prose, text search and the opening page in both appearances.
- Tidal Atlas contains 32 different uncompressed 1,024 × 1,067 RGB images of 24 simulated hourly samples. Image data alone accounts for 104,890,368 bytes. Each chart must have an Original link, and the Original must display the bars. For a private run add a fresh volatile marker to the title and every page. Never capture the private input.

## Held-out evaluation

Extraction and scoring frozen at `358c7aa`. Reserved inputs and labels frozen at `3cc5047`. The construction check before scoring only verified membership and PDF page counts. The first evaluation used `swift test -Xswiftc -warnings-as-errors --filter evaluateReservedCorpus` on macOS 27.3 with the separate evaluation test added. No changes to rules, weights, extraction or transcripts between freeze and evaluation.

| 22 December 2026 first score | H01 | H02 | H03 | H04 | H05 |
| --- | ---: | ---: | ---: | ---: | ---: |
| Required passages located | 5/5 | 6/6 | 5/5 | 4/4 | 3/3 |
| Marked gaps found | 0/0 | 0/0 | 0/0 | 1/1 | 1/1 |
| Word errors / transcript | 0/46 | 0/68 | manual | manual | manual |

All page, order, structure and geometry checks passed. Both Original destinations matched the labeled page. The 19 development documents contributed 425 additional marked passages, eleven marked gaps and 4,157 clean words. All six development transcripts scored zero errors. The eight clean documents cover 4,271 words in total, heavily weighted toward the long journal. This is a small synthetic sample. The results make no accuracy prediction for unseen publisher PDFs. Interactive link, figure meaning and reading order checks remain separate.

Every subsequent automated evaluation is a regression run. Preserve its own emitted counts separately from the first evaluation. Do not tune against failures in these five families.

The first regression (`scripts/verify core`, same extraction and labels) matched all five sets of counts. The complete set passed with 24 documents, 137 pages, 448 ordered passages and 13 marked gaps. No manual gate is implied by these counts.

## Local survey inputs

The [survey command](../TESTING.md#local-pdf-survey) is a separate development experiment. Use only nonconfidential, owner-selected public PDFs. Keep a private local mapping from names to inputs. Before measuring, set aside at least 20% by document family and freeze the review criteria. Name development copies `R01.pdf` through `R99.pdf` and reserved copies `X01.pdf` through `X99.pdf`. The default run selects only R. The explicit `--reserved` run selects only X. Other names are ignored. Use regular files and a real directory outside the checkout. A selected symlink or nonregular entry rejects the batch.

The supervisor prints one line per selected file in numeric order. Keep the raw lines local because exact counts can identify a document. Each eligible file goes by pipe into a fresh sandboxed process that has no network entitlement and receives no input path. The limit is 192 MiB. A failed file yields `password`, `invalid`, `tooLarge`, `timeout` after 120 seconds or `crash` for a failed process or rejected output. Processing continues. Setup errors exit unsuccessfully.

An `ok` line gives page counts by warning, block counts by kind and these measurements.

- `source` counts PDFKit characters in the original. `mapped` sums UTF-16 source ranges in Reader fragments. Line separators and suppressed running heads can make them differ. Inspect the pages before attributing a difference to lost text.
- `hyphens` counts source lines ending in an ASCII hyphen, U+2010 or soft hyphen on pages up to 80,000 characters. Link counts cover local destinations and external URL or remote document actions in link annotations. The survey never follows them. `outline` is 1 for a nonempty embedded outline. Copy-restricted documents report restricted pages and zero content counts.
- Times are microseconds. `openUS` covers inspection, `firstUS` the first page extraction, `p95US` the nearest-rank 95th percentile of all page extractions and `totalUS` the full analysis including a separate PDFKit source count. These exclude process launch, input transfer and visible rendering.

Use the [human review worksheet and scoring rules](testing/survey.md) to compare Reader with Original. Keep the synthetic H01–H05 labels and release thresholds unchanged.
