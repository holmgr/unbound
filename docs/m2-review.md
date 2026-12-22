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

All nine were open at the initial review. The evidence below records subsequent work. Hardware authentication, signed Keychain access, actual sandboxed restoration, first-frame cover, VoiceOver, low disk space and migration checks remain separate evidence requirements.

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

### R6 · Private lock before quit

`6758c5d` and `56d4a98` prepare an encrypted interruption notice while authorized. Lock still revokes access immediately. If a save was pending, normal quit waits for the ciphertext to reach its original catalog or reports the storage failure for retry. The append operation cannot decrypt anything. It checks the encrypted library identity, application ID, schema and path, without creating a catalog. See the [storage trial](storage-trial.md).

Two assertions failed when reading from a fresh store after immediate lock. A negative control caught a symlink to the protected folder. The termination checks initially had six failures. The rerun covered substituted libraries, symlinks, unavailable storage and successful retry. All 49 focused checks, 15 driver cases, 346 core tests, archive checks and the protected rendering trial passed. Abrupt termination before either durable write can still lose the latest edit without a warning. The signed quit and real Keychain checks remain pending.

### R7 · Full list in the authorized window

`b4867c0` adds Show All and File → Show Library. The private window shows the native list only while authorized. A presentation ID invalidates old actions across lock. The test originally failed on the missing Show All action. It now reaches the fifth file in the hosted list, locks, verifies removal of the synthetic marker, unlocks, rejects a retained action, then reconnects or forgets the missing file. The four newer records survive. No private name enters the menu and no private images were captured.

Offscreen previews revealed that the header moved on recovery. A four-assertion regression caught the shift in both appearances. A real window test measured 3.95:1 contrast for the default empty-state label. The corrected list keeps its header fixed and uses primary text. All 19 focused tests, 15 driver cases and both ordinary Library XCUITests passed, including the 4.5:1 contrast check on both text runs in Light and Dark. Full Keyboard Access, VoiceOver and a signed private launch remain manual checks.

### R8 · Acceptance after a cold launch

`efab641` and `59df08d` let the original window review, defer or accept a verified revision using saved state. They never extract text from the expired or missing body. When a quote was allowed, remap it against B. When only coordinates survived, request a page or beginning decision before contacting the publisher for B. Recheck the window, grant, review, target, prior preferences and position at publication. The default and the consenting window advance together.

The live-reader path failed three review checks and nine acceptance checks in a fresh session. The corrected runs passed 34 review checks, then 39 focused acceptance and related checks, plus 15 driver cases each. Coverage includes a missing prior body, no prior position, two equally plausible passages, a shorter document, an altered saved position, validation of a superseding revision, storage withdrawal and lock. The user-facing flow remains part of M3.

### R9 · Return to a previous revision

`a92baf0` reuses a retained revision when the publisher returns to its bytes at the same effective URL. When permission changes, all matching copies lose any newly forbidden data. A 304 applies only to matching validators and each copy retains its own omitted fields. A new validation ticket covers the revision actually verified. See the [transport trial](transport-trial.md).

The new regressions first raised 35 issues. Existing policy checks caught a redirect case. Duplicate and 304 controls exposed further gaps in policy propagation. The final 42 focused checks and 15 driver cases passed. Storage pressure and migration remain open.
