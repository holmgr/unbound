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

### R1 · Queued DNS

`f9c3869` passes the session grant to every resolver, registers revocation before enqueueing, checks on the resolver worker and checks again before using answers. A system lookup already in progress may complete, but cannot start a request after revocation. The suspended synthetic resolver first reported three failures. The rerun covered lock while queued, dispatch immediately after lock and idle expiry before timer delivery. No rejected lookup reached the resolver. All 23 focused checks and 15 driver cases passed.

### R2 · Orphan cleanup

`96ec2a2` enumerates stored kinds inside the read transaction and requires every kind to be recognized before cleanup. The regression reported 22 issues before the fix. Tested three invalid kinds including a value with the low 32 bits of a valid kind. Both libraries retained the pinned bytes and unrelated stage until the catalog was repaired. All 37 focused checks and 15 driver cases passed.

### R3 · Cancellation after commit

`3094dcf` respects the session commit barrier and checks for newly installed content. Direct requests during publication wait for the committed presentation. Revocation still clears the window and pending request synchronously. The test stopped the store at the committed checkpoint, then used the actual cancel, drop, direct open and lock paths. Eleven initial assertions failed. Two existing drop feedback assertions then caught validation in the wrong order. The corrected run passed 43 focused checks and 15 driver cases. The displayed, monitored and cold-opened revisions agreed.

### R4 · Late failed save

`383c0f3` drains progress again just before publication. After a suspension the grant, ticket and any catalog access are rechecked. The regression used a file presenter to pause a second read, made storage unavailable and navigated in the first reader. Three initial assertions failed. The first PDF now keeps its passage and Retry until the write succeeds. All 60 focused checks and 15 driver cases passed.

### R5 · Navigation order

`dddd4b8` separates focused preferences from navigation and background saves. Only navigation advances the preferred passage. Newer preferences on the same passage still apply to future opens. Three assertions failed initially. The corrected run covered two restored windows, a fresh open and late saves delivered in reverse order. All 74 focused checks and 15 driver cases passed.
