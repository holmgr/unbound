# M2 authorization and persistence review

Two independent reviewers inspected the handoff, implementation and tests through `23124fe`. They received the cumulative changes from `0892ccd` and the M2 changes from `4c67c71`, without the implementer’s conclusions. Both compared code and tests and ran Git whitespace checks. Neither ran the product. The retest evidence below belongs to the implementer.

Neither boundary is frozen. A means authorization reviewer and P means persistence reviewer. The nine findings below combine two overlaps.

| ID | Review | Risk | Regression required before closure |
| --- | --- | --- | --- |
| R1 | A · high | A queued private resolver can start after lock. | Hold a lookup across revocation or idle expiry. Verify zero resolver calls and prompt cancellation. |
| R2 | P · high | A damaged catalog kind skips inspection. First access could then delete a pinned body as an orphan. | Alter a pinned row’s kind. Reject recovery and preserve the body and abandoned stage in both scopes. |
| R3 | A and P · high | Cancel after SQLite commit can leave a blank reader. | Cancel from the controller at the commit boundary. Compare the display, session, monitor and fresh open. Verify lock still denies immediately. |
| R4 | P · high | A later failed save can be discarded between flushing A and publishing B. | Hold B’s read. Change A, fail the save and finish the read. Keep A visible with Retry. |
| R5 | P · medium | Style or mode can promote a stale anchor in another window. | Edit A’s appearance after navigation in B. Verify independent restoration and B’s passage on a fresh open. |
| R6 | A · medium | Private lock followed by normal quit can erase the only interruption warning. | Lock before the worker’s first transaction. Recreate the store and authenticate again. Show the interruption without delaying cover. |
| R7 | A and P · medium | Only four private files are reachable. Older missing entries cannot be managed. | Make the fifth file unavailable. Allow relinking and forgetting while authorized. Keep all four others, exclude private names from menus and clear the list on lock. |
| R8 | P · high | A cold restricted default A cannot reopen after validation discovers B. | Restart, check, review and accept from saved state with consent and the saved anchor. Never serve stale A. |
| R9 | P · high | A publisher returning to A after B can create a duplicate or leave A eligible after storage is withdrawn. | Match retained bytes within the same representation. Exercise both permitted and no-store returns to A, including cold reopening. |

## Retests

All nine remain open as of the initial review. Hardware authentication, signed Keychain access, actual sandboxed restoration, first-frame cover, VoiceOver, low disk space and migration checks remain separate evidence requirements.
