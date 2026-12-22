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
