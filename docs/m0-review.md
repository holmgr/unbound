# M0 implementation review

The independent reviewer inspected `git diff 0892ccd..66a3d54` and the corresponding tests against AGENTS, PLAN, ARCHITECTURE, TESTING, decisions 001–004 and the branding guide. The review was read-only. The reviewer ran the cumulative whitespace check and reviewed source and tests without running the products. Runtime evidence below must be supplied separately.

Keep the experiments provisional while the findings below remain open. No decision 005 or production storage freeze.

| ID | Priority | Finding | Required response and evidence |
| --- | --- | --- | --- |
| R1 | High | A different key can append to the protected catalog. Neither session can then enumerate all entries. | Bind storage to one library key. Attempt a second import with an unrelated key, then recover with the first. |
| R2 | High | A cancellation arriving during SQLite COMMIT can report an aborted activation after the default moved. | Respect late authorization loss. Test cancellation on each side of the commit and compare the consenting window, fresh open and restoration. |
| R3 | High | Interruption between body removal and committing a no-store response leaves prohibited metadata. | Make the policy change recoverable. Kill the writer, inspect old quotes, recover and deny a pending open. |
| R4 | High | The public destination check precedes a separate DNS lookup. A disallowed peer can be contacted before metrics arrive. | Enforce public destinations at connection time with system certificate and hostname validation. Use a controlled address-change test. No public traffic during verification. |
| R5 | Medium | A retained surface can outlive a disposed session and still contain content. | Clear every renderer on owner disposal. Test the final reference disappearing without explicit close. |
| R6 | Medium | A no-cache response cannot be reopened after a matching validation. | Provide a window-bound, single-use validated open and activation. Keep offline reuse and pinning denied. |
| R7 | Medium | Early interruption tests can inspect a prefix containing no sentinel. | Detect a marker in the actual unencrypted prefix before relying on the protected staging inspection. |

The later independent review before adopting production authorization and persistence remains separate from this checkpoint. The release candidate requires another review.

## Responses and retests

| ID | Disposition | Evidence |
| --- | --- | --- |
| R1 | Corrected in `159e7fd` | A proof sealed with the library key is created in the schema transaction, even for an empty library. Verify it before catalog work and protected staging. The unrelated key previously admitted another import. After the change it fails before staging, the first key can recover and a missing or damaged proof fails closed. Prototype protected stores without this proof are incompatible. |
| R2 | Corrected in `70f23e3` | Cancellation injected at the end of COMMIT previously lost the consenting view. The postcommit check now requires live authority while acknowledging the completed write. Cancellation before COMMIT retains all three old pointers. Cancellation after COMMIT advances all three. Late revocation still denies publication. |
| R3 | Corrected in `d9df49e`, `99988c8` | A failed unlink reproduced a prepared view reopening and stale quotes surviving. Commit policy, quote redaction, removal of response identity and detachment in one transaction. Retry interrupted deletion through normal orphan recovery. [policy-restart](../TESTING.md#development-driver) passed after SIGKILL at policy commit and after unlink. Both outcomes denied a new view. An I/O failure before a policy can be committed still needs pressure testing. |
| R4 | Corrected in `b716bfa` through `e14e8ea` | [Bound URLSession transport](transport-trial.md#binding-the-connection-to-the-checked-addresses). The controlled address switch originally contacted the rejected peer. With numeric endpoint binding the peer receives nothing. An untrusted TLS fixture also verified the original server name and no HTTP bytes. The separately provisioned positive TLS test and compatibility with managed networks remain pending. |
| R5 | Corrected in `8370994` | Closing the last strong owner without an explicit close previously left both bound surfaces uncleared. Keep immediate permit revocation and release a main-actor registry of weak views. Retained TextKit, PDFKit and WebKit views were empty in `scripts/render-lab protected`. Scripted authorization only. |
| R6 | Corrected in `7ff0af2`, `aa10bed` and `7530771` | After a matching 304 and after identical bytes, a freshly validated online view can open or accept an offered update exactly once. Replays, an unrelated window, a replaced credential, another check at the same instant, changed bytes and no-store all fail closed. No offline reuse, effective pin or background authorization. |
| R7 | Corrected in `3001fe7` | The new prefix test initially failed. Include the random marker in a PDF comment before any objects. Require a positive control on the actual unencrypted prefix before relying on a negative disk scan. The five storage trials and three network trials passed. |

## Cumulative self-review · 22 December 2026

Reviewed the changes since `0892ccd` across the project, app, package, tests, archive controls and CI. Checked the session's open, lock, cancel and teardown paths, PDF and local-source ownership, decisions 001–004, the signed development boundaries and the response to each independent finding. The cumulative whitespace check passed. The project still uses system frameworks and a local Swift package. The app target links the shared core. The driver, lab, renderer comparison and fixtures remain separate.

One additional defect surfaced during this pass. A saved Reader preference could select Reader when the document denied copying. Extraction was already empty and both search and copy were denied. Reproduced the wrong mode on opening and changing pages with an in-memory PDFKit permissions fixture. `9be7bf8` checks source permission when constructing every reading snapshot. The restored preference now yields Original, and trying to open a password-locked source leaves the prior view intact.

The [renderer report](renderer-trial.md), [storage trial](storage-trial.md) and [transport trial](transport-trial.md) describe the remaining experimental boundaries. Keep the 20-cycle memory check, human VoiceOver, reference-machine timings, trusted isolated TLS, hardware authentication and supported-system checks open. No schema or renderer freeze. Parallel work can proceed on extraction, bounded flows and the window experience behind the existing interfaces. Recheck full-disk behavior before production storage adoption. This self-review is separate from the independent findings above.
