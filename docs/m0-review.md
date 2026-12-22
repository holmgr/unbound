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
