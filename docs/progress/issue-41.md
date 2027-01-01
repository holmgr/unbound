# Issue 41 · Verification across worktrees

## 28 December 2026 · M4 · baseline and mapping

Started on current main `4df0bd6` after #55, with no open PR or assigned owner. Apple M2 Pro, macOS 27.3 (26C62), Xcode 27.3 (27C47), `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`. All app launches in this exercise use the ordinary UITest identity. No personal libraries, signing, installation, settings or distribution changes.

| Previous coverage | Standard command | Complete nightly lane |
| --- | --- | --- |
| Strict format, Markdown links, package warnings | Strict format and links, Swift tests and driver with warnings as errors | core also builds all products and checks links on temporary documents |
| Swift test products | All UnboundCoreTests, UnboundRenderingTests except the real file-drop deadline, four selected UnboundSceneTests | core, release, address and thread include every case, all scenes, RenderComparisonTests and H01–H05 validation |
| Driver contract | Discovery, schema and all registered scenario replays once | core and release run every contract, release adds process lifetime and leaks |
| Python controls | Selection, PR policy and test output | core also covers nightly, desktop, window runner, preview, audit probe, personal builds, Markdown and measurements including sandboxed survey |
| Debug, DevRelease, UITest and launch | Debug compilation | app keeps scheme discovery, all profiles, launch controls and survival, raster fallback, Release archive and exclusions |
| Ordinary and audits | [Requested groups](../../TESTING.md#requested-native-coverage) run separately | ui retains all cases, pixels, fixture controls and audits. The diagnostic audit probe stays opt-in |
| Provisioned or manual | Outside the standard command | Trusted TLS, reference-hardware performance, stress and large manuals, signing, installation, human accessibility review and release journeys remain separate |

`swift build -Xswiftc -warnings-as-errors --product unbound-driver` took 10.22 s. Before selecting the subset, `python3 Tests/Driver/contract.py .build/debug/unbound-driver` passed all 24 checks in 13.486 s. The same command with `-k discovery` passed in 4.463 s. Discovery already replayed the 13 scenarios. `ae9e62c` compares discovery with fixture files and uses the existing locked trace instead of replaying it. Counts here are observations, never selection constants.

`swift test -Xswiftc -warnings-as-errors list` discovered 435 core, 154 rendering, 164 scene and three comparison tests. `scripts/test-swift --skip-build --filter 'personalBookmarkAddedAfter|offlineReviewRejectsAnExpired|libraryPreviewAbandonsQueued|ordinarySceneLibraryReturns|pendingFindCannotMove|ordinarySceneOfflineRecovery'` passed six cases covering #8, #24, #42 and #44. The initial `scripts/test` at the content of `ae9e62c` passed 435 + 153 + 4 cases and discovery in 77.55 s with a warm package and cold Debug app. Partial output bypasses the full-corpus validator. The [launch regression](issue-4.md) was detected in an isolated control.

## 28 December · M4 · concurrent baseline and review

Used `git worktree add --detach` in four empty temporary directories. Started `scripts/test` concurrently in two and then four with separate build trees. Timed each process through exit on a monotonic clock. For edited runs replaced the scheduler’s optional Boolean comparison with an equivalent nil-coalescing expression only in disposable checkouts. The desktop was awake and in use by the separate native run. Times include failed runs and competing builds. No changes to lock state.

| `ae9e62c` run | Seconds | Median | Outcome |
| --- | --- | --- | --- |
| Two clean | 178.6, 182.3 | 180.45 | Both failed rendering |
| Two warm | 92.0, 92.0 | 92.0 | Both failed ReaderMonitoringTests at line 22 |
| Four, first two warm and other two clean | 118.5, 120.6 and 206.5, 207.1 | 119.55 warm, 206.8 clean | Warm failed, clean passed |
| Four warm | 119.0, 119.2, 120.1, 120.4 | 119.65 | All failed |
| Four edited | 127.1, 127.4, 127.7, 127.9 | 127.55 | All failed |

Rendering failures included ReaderRevisionTests, ReaderRecheckTests, LinkedListTests at line 489 and ReaderMonitoringTests at line 22. With four concurrent runs there were also failures in DeviceAuthenticatorTests at line 420, ApprovedLinkTests at line 7 and PublisherCheckTests at lines 171, 225 and 605. These locations alone cannot establish a cause for #31. Preserved filtered observations locally under `.build/bench.log` and in temporary run logs. No timeouts, assertions, policy or per-case concurrency changed. No whole-run lock or retries.

`cdb1fca` bounds unrelated rendering fixtures within each process. The previous rendering selection failed under load, including an experiment with eight SwiftPM workers. With the new trait `scripts/test-swift -Xswiftc -warnings-as-errors --filter '^UnboundRenderingTests\.' --skip fileDropTimesOutAfterFifteenSecondsAndCancelsTheProvider` passed 153 cases in 28.129 s under concurrent load. Compared each modified test after removing the trait to its parent, with no other differences.

The independent reviewer of `4df0bd6..d402021` found delayed UI plans could supersede current requests, full plans could lose classes, and a skipped driver could appear successful. Reproduced each with a failing control. `f66e8f9` checks the current selection before scheduling, `1dd70e0` requires all mapped classes and fixture and pixel controls, and `1e33154` requires an actual successful discovery. `python3 Tests/Checks/pr_ui.py`, `python3 Tests/Checks/window_tests.py`, `python3 Tests/Checks/standard.py` and real driver discovery passed. Launch, desktop, audit probe, redaction and nightly controls also passed. All three workflow files parsed as YAML. Hosted behavior and the [cutover](../../TESTING.md#hosted-cutover) remain pending.

## 28 December · M4 · independent re-review and stress tests

The independent re-review of `4df0bd6..63259e2` found all three corrections covered and no new blocker. The final baseline edit sample at `ae9e62c` also included RefreshScheduleTests at line 140 and ValidatedViewTests at line 79. These are separate observations for #31.

Repeated the same benchmark at `1e33154` with checkout-local build trees, the new reader fixture and an active desktop running `scripts/verify ui all`. A 200 ms observer found the UITest app in front and never the SwiftPM test helper or a benchmark checkout's executable. No desktop wait or shared output was observed. Sampling cannot rule out shorter focus changes. No locked interval occurred. Separate desktop controls simulate lock and verify exit 75.

| Load alongside native and nightly work | Seconds | Median | Outcome |
| --- | --- | --- | --- |
| Two rebuilding | 106.4, 107.0 | 106.7 | Both passed |
| Two warm | 96.4, 96.6 | 96.5 | Both passed |
| Four, two newly rebuilding | 129.8, 133.9, 152.9, 158.0 | 143.4 | One passed |
| Four warm | 177.7, 178.0, 178.7, 179.0 | 178.35 | All failed |
| Four edited | 144.2, 144.3, 144.4, 148.8 | 144.35 | One passed |

Every failed four-way run here included DeviceAuthenticatorTests at line 420. One also failed LocalReviewTests at line 226. The former exercises a 150 ms drain deadline before committed deletion on a serial executor shared with intentionally blocked fixtures. `e373e15` reserves the process-local fixture slots in FIFO order for just that test. This isolates setup without changing any production behavior, timeout, intra-case concurrency or request assertion. It does not establish a single cause for the other observations.

`scripts/test-swift -Xswiftc -warnings-as-errors --filter 'privateRemoval|libraryPreviewAbandonsQueued|pendingFindCannotMove'` passed 13 tests, then `scripts/test-swift --skip-build --filter '^UnboundCoreTests\.'` passed 435 under load in 93.552 s. The independent re-review of `63259e2..e373e15` found no actionable issue.

### Desktop overlap and hosted evidence

The initial `scripts/verify ui all` run during stress used the runner introduced in `b1f4e64`. The app survived the 15-second launch check. The ordinary stage failed. Library's empty state exceeded one minute and keyboard return failed at LibraryTests lines 137 and 141. The audit stage still ran. Library and Continue Reading exceeded one minute, the other three audits passed and overall exit was 65. The focused `scripts/verify ui LibraryTests/testLibraryKeyboardReturnFollowsTheDocumentAcrossReadingAndSorting` progressed past those assertions but exceeded one minute. No test limit changed. The separately launched UI runs held the lease when the first two nightly rehearsals reached the desktop, giving pending app and ui lanes (75). The final run reserves the desktop for nightly alone.

[PR 57](https://github.com/holmgr/unbound-pages/pull/57) head `63259e2`, merge `35443a2e768ac11d34f2a7120d881be085b5cf23`. [Standard and both legacy checks](https://github.com/holmgr/unbound-pages/actions/runs/52396269052) and [UI planning and policy](https://github.com/holmgr/unbound-pages/actions/runs/52396269341) failed before starting. GitHub reported billing or spending limits for each. Native was skipped. Locally replayed `python3 scripts/pr_ui.py plan` and `python3 scripts/pr_ui.py check` with the open event reconstructed from GitHub PR metadata, an empty selection and live read-only merge lookup. Both passed. Hosted label delivery, cancellation, timing and owner rules remain pending. No settings changed.

## 28 December · M4 · clean nightly rehearsals

Ran `scripts/verify nightly` in a separate clean detached checkout for each row. Neither the app nor the ordinary plan launched Release. The first two runs overlapped the worktree stress experiment and separate native checks. Preserved results below include the failures.

| Revision | Core | App | UI | Release and leaks | ASan | TSan |
| --- | --- | --- | --- | --- | --- | --- |
| `13a0b0f` | Rendering failures | Busy | Busy | Rendering and key-deletion failures | LocalReviewTests line 283 | Passed |
| `63259e2` | Key-deletion fixture failed twice | Busy | Busy | Passed | Passed | Passed |
| `e373e15` | Passed | Passed | Incomplete, exit 75 | Passed | Passed | Passed |

At `13a0b0f` the ASan lane's four failures were fixture assertions reaching the activation barrier. No Address Sanitizer report was emitted. See the rendering and storage isolation changes above. One earlier blocked run overlapped the focused keyboard replay. At `e373e15` there was no competing native run. The guard admitted the UI build, then the console locked. Both Bookmark cases and the first FileEvent case timed out. The Mac reported an awake locked display. Interrupted only the verified ordinary and audit Xcode processes for that checkout. The command retained exit 75 after 31 min 27 s. Full actual input, compositing and audit verification remains open on an unobstructed unlocked Mac. The synthetic window runner's skip, missing class, duplicate, stage failure, union and launch controls passed.

At `e373e15` all four complete Swift runs included 164 scene, 154 rendering, 435 core and three comparison tests, with five validated held-out records per run. Both complete driver contracts passed 24 cases. Debug core also passed the signed survey sandbox, output and harness controls. App passed scheme, profile and launch checks, separate raster build and ten archive controls. No installation or release signing. A separate fresh `scripts/test` passed in 120.99 s during the awake lock, including all 592 selected Swift tests and driver discovery. No test helper or benchmark executable was observed in front.

## 28–29 December · M4 · locked worktrees without other test lanes

Repeated `scripts/test` at `e373e15` after the nightly rehearsals finished. Used the same checkout-specific products, monotonic timing, temporary source edit and foreground sampling described above. All samples observed a locked console, one foreground process and no standard test helper or UITest app in front. The display slept during this batch. The previous fresh run documents the separate awake lock.

| Worktrees | Seconds | Median | Outcome |
| --- | --- | --- | --- |
| One clean | 114.5 | 114.5 | Passed |
| One warm | 61.7, 60.9 | 61.3 | Both passed |
| One edited | 64.5 | 64.5 | Passed |
| Two rebuilding | 107.7, 108.4 | 108.05 | Both passed |
| Two warm | 83.6, 84.0 | 83.8 | Both passed |
| Four mixed, two rebuilding | 150.8, 151.0, 161.7, 161.8 | 156.35 | Two warm passed, both rebuilding failed |
| Four warm | 126.0, 126.0, 126.0, 126.1 | 126.0 | All passed |
| Four edited | 127.5, 128.3, 128.9, 128.9 | 128.6 | All passed |

All final core selections passed. Both mixed failures reported LinkedListTests at line 50 during initial link opening and one reported ReaderReconnectTests at line 71. The simultaneous warm and edited runs do not explain this. Keep [issue 31](https://github.com/holmgr/unbound-pages/issues/31) separate. Investigate the first missed event in staggered worktrees before changing admission further. Keep the three-second fixture bound, concurrent reader checks and fail-on-error behavior.

The single-worktree warm median misses the 15–30 s goal. Swift execution alone took about 47 s. Hosted timing under three minutes is unverified. Local filtered records include `.build/final-bench.log` and `.build/issue41-results/`. Temporary benchmark edits were restored. Next, rerun `scripts/verify ui all` on a free unlocked desktop, investigate remaining failures and complete the hosted migration checks once available. The [owner checklist](../../TESTING.md#hosted-cutover) still applies. No milestone or release gate cleared.

## 29 December · M4 · PR 57 standard runner scheduling

Compared the actual `scripts/test` at `f32a79d`, `ed185dc`, `3a97d0e` and `bd43c9d` in the same four detached worktrees on the M2 Pro. Each command used its checkout's own build products. Started each batch together and measured elapsed time through exit using a monotonic clock. For mixed batches, two checkouts had warm builds and two started with no build directory. Used the reversible scheduler edit described above for the edited batch. Sampled foreground identity and console state without recording screens. Local filtered results are in `.build/pr57/`. Timings include preparation and failures.

At `f32a79d`, the overlap control failed because lint and the SwiftPM build ran in succession. A first implementation exposed a failed wrapper whose child could hold the output pipe open. The synthetic writer reached its escape marker before the fix. The runner now checks the wrapper's exit status during communication and stops owned process groups on failure or interruption. Independent review requested that regression, two-way overlap verification and an end-to-end sibling failure control. All passed on re-review.

At `ed185dc`, Debug and SwiftPM built together and driver replay overlapped the Swift tests. The initial warm batches passed in 50.5 s, 85.8–86.2 s and 115.5–116.1 s for one, two and four checkouts. In the mixed run the warm pair took 143.0–143.2 s and the rebuilding pair 181.3–181.4 s. The warm scene tests alone took 47–48 s. Three of four simultaneous edited runs failed during rendering in 113.1–113.3 s. Locations were LinkedListTests line 50, ReaderRevisionTests lines 273 and 515 and ReaderReconnectTests lines 419 and 509. All four core selections passed. After restoring the edit, subsequent one-, two- and four-worktree batches passed in 49.3 s, 75.4–75.5 s and 110.9–111.3 s. The underlying cause of the rendering failures remains open in [issue 31](https://github.com/holmgr/unbound-pages/issues/31).

Chose a more conservative schedule at `3a97d0e` to avoid those two sources of contention. Overlap the harness checks and lint with the ordered SwiftPM build and inventory. Then overlap Debug with replay. Run the existing Swift command alone after both succeed. No copies of built products, test sharding, retries or changes to fixtures, deadlines or result accounting. The new ordering control failed against `ed185dc`. All eight `python3 Tests/Checks/standard.py` controls passed after the change. The independent reviewer found no remaining blocker in the revised schedule.

### Intermediate schedule at `3a97d0e`

One baseline batch and two intermediate batches per worktree count. The median and maximum include every individual command in those batches. All seven baseline and fourteen intermediate commands passed the same 435 core, 153 rendering and four scene selections and the driver replay.

| Worktrees | Baseline median | Baseline max | Intermediate batches | Median | Max |
| --- | --- | --- | --- | --- | --- |
| 1 | 60.9 | 60.9 | 54.1 / 54.5 | 54.3 | 54.5 |
| 2 | 81.7 | 81.7 | 77.0, 77.5 / 72.5, 72.5 | 74.75 | 77.5 |
| 4 | 122.4 | 122.6 | 116.1, 116.4, 116.6, 116.6 / 113.8, 114.0, 114.0, 114.1 | 115.1 | 116.6 |

Two clean baseline builds passed in 170.5 and 170.8 s. The baseline mixed batch passed in 107.1 and 107.9 s warm, 183.3 and 183.8 s rebuilding. At `3a97d0e` both rebuilding runs passed in 171.6 and 171.9 s. The warm pair took 113.4 and 114.7 s. The first exited 1 at LocalReviewTests line 226, previously seen above, and the second passed. The failure was the return check after an uncoordinated PDF edit. The filtered log cannot establish whether a presenter check overlapped it. Keep this failure visible for #31. No standard test helper or UITest app was observed in front. The console was locked for some batches and unlocked for others.

All four simultaneous edited checkouts passed at `3a97d0e` in 164.4, 164.9, 164.9 and 164.9 s. Swift execution included 43–44 s in rendering and 97–98 s in core. In one disposable checkout reversed the equality at ManualTests line 8 without changing the inventory. `scripts/test` failed at that line with exit 1 and 435 core tests. Restored the test and app sources. Switching all four worktrees back to `f32a79d` and rebuilding the restored sources reproduced the LocalReviewTests line 226 failure in one checkout (125.5 s). The other three passed (130.6–130.9 s). This confirms the same assertion can fail on the original runner. The rate is unknown.

Repeating the forward edit on the baseline passed in 126.9, 127.2, 127.9 and 127.9 s. With `3a97d0e` back in all four worktrees, the restoration batch took 120.9–121.1 s. Three passed and one failed during readerBookmarkFailurePreservesTheRequestedFileUntilExplicitDiscard (ReaderBookmarkTests line 223). The filtered log identifies the case but leaves the failing operation and cause unknown.

All four commands failed on the next edit at `3a97d0e` (118.0–118.8 s). Each had rendering failures in LinkedListTests plus one or more of ReaderReconnectTests, ReaderRevisionTests and ReaderRecheckTests. Two also failed in core across PolicyJournalTests, PolicyRevocationTests, LinkedOpenTests and PublisherCheckTests. All four driver replays passed. The baseline then passed all four restorations (132.6–133.6 s) and all four edits (126.9–127.7 s). The display slept during these batches. Do not infer a cause from this comparison. Rejected overlapping replay with either the tests or the Debug build.

### Preparation only at `bd43c9d`

Preserve the original order of Debug, driver build, test inventory, the single Swift run and driver replay. Only lint and harness checks overlap the build sequence. Both must succeed before testing. The stricter ordering test failed against `3a97d0e`. All nine `python3 Tests/Checks/standard.py` controls passed after the change, including failure propagation in both phases and absence of replay after a failed Swift wrapper. Independent re-review found no remaining blocker.

One warm batch per worktree count for each version, timing every checkout in seconds. All seven warm commands on each version passed the same 592 Swift tests and driver replay. The 15–30 s target remains unmet.

| Worktrees | Baseline samples | Median | Preparation only | Median |
| --- | --- | --- | --- | --- |
| 1 | 60.9 | 60.9 | 54.8 | 54.8 |
| 2 | 81.7, 81.7 | 81.7 | 75.6, 75.7 | 75.65 |
| 4 | 121.7, 122.2, 122.6, 122.6 | 122.4 | 116.6, 116.6, 116.6, 116.6 | 116.6 |

All 19 measured commands at `bd43c9d` passed, each with nine standard scheduling and accounting controls, 4 scene, 153 rendering and 435 core tests and the driver replay. All four source restorations took 125.4 s. The mixed batch took 101.4 and 101.9 s warm, 169.3 and 169.8 s rebuilding. The simultaneous edits took 119.9, 121.6, 121.6 and 121.6 s. The observer recorded a locked console and a sleeping display during each batch, with no test helper or UITest app in front. These small samples cannot establish a failure rate. The previous intermittent failures remain open.

Repeated the same-count assertion reversal at `bd43c9d` outside the benchmark. The suite exited 1, reporting ManualTests line 8 and 435 core tests. Driver replay was not reported. Restored the source. `bash -n scripts/verify`, `python3 scripts/check-markdown.py` and `git diff --check` passed. No changes to the hosted cutover or outstanding nightly and UI requirements.

## 29 December 2026 · M4 · Rendering and Scenes profile

Profiled `dfcee1e` on the M2 Pro in disposable source exports. Unchanged `scripts/test` passed cold in 110.15 s and warm in 56.98 s, including all 592 selected Swift tests and driver replay. Warm Rendering used 11.72 s and Scenes 8.27 s. The remaining 36.99 s already exceed the 30 s target. Local aggregate evidence is in `.build/pr57/rendering-profile/`.

Ran `swift test -Xswiftc -warnings-as-errors list` and `scripts/test-swift --skip-build --filter "$selection" --skip fileDropTimesOutAfterFifteenSecondsAndCancelsTheProvider` with the standard selection minus Core. All three interval profiles passed 153 Rendering tests and four Scene tests, expanding to 210 and five cases. Storage was active for 10.21–10.57 s of 11.37–11.82 s in Rendering. Library collection setup used 2.93–3.08 s of 7.73–8.19 s in Scenes. A separate passing profile attributed 2.21 s of Rendering to pending markers and progress saves. Preserve both writes for crash recovery.

Compared the original scheduling and hosted setup with two serial storage queues for independent reader cases and a separate ReaderWindow for collection preparation. Kept the eight-case bound, real files, loopback requests, deadlines, hosted interactions and assertions. All 16 paired commands passed. Median elapsed seconds per copy for the filtered command were 20.98 → 17.23 at one, 27.58 → 23.77 at two and 41.03 → 36.48 at four. Each export used separate products. All 21 collection consumers passed with the alternate writer in 41.96 s. The saved-passage contract passed separately with each writer. Sharing immutable ScaleManual bytes alone passed one Rendering run in 11.34 s.

A separate Rendering run with Instruments during four clean builds failed in 30.06 s. The sample harness retained only the failing summary. Cause unresolved. Investigate the first missed event under load for issue 31. Evaluate the collection writer first. Require same-library ordering evidence before changing executors. Full experimental standard, mixed and edited worktree runs remain pending. No runner, test or release gate changed.

## 29 December 2026 · M4 · Library collection writer

At `31e7c62`, extended the saved-passage test to check positions for all six entries, including the hidden position of the expired link. At `857ac03`, moved collection preparation into its own fixture. Each call creates a new clock, store, temporary root, loopback publisher and reader. The reader closes before the test hosts its own windows. The six documents, requests, navigation, persistence, manual update choice, pinning and three-second readiness bound remain. The writer no longer needs a SwiftUI window. Other hosted writers, including recovery, are unchanged. No extra storage queues or changes to test selection.

Ran `scripts/test-swift -Xswiftc -warnings-as-errors --filter libraryCollectionReopensTheSavedAlmanacPassageWithoutPublisherContact` before and after the refactor. Both passed. The same command with the filter for all 21 collection consumers passed in 60.21 s before and 41.74 s after. Checked that all 21 test names matched and that the other seven files changed only at construction. Independent read-only review found no actionable issue with the change, cleanup or coverage.

### Full standard command

Ran `scripts/test` from four detached worktrees on the M2 Pro, each with its own build products. Started concurrent commands together, timing through exit. For warm comparisons all checkouts had up-to-date products. One batch per version and count, plus a second original single-worktree sample. All warm runs passed. Values are median seconds per checkout. A passing run includes 435 Core, 153 Rendering and four Scene tests plus driver discovery and replay.

| Worktrees | Hosted total | New total | Hosted Scenes | New Scenes |
| --- | --- | --- | --- | --- |
| 1 | 55.37 | 53.40 | 8.00 | 5.72 |
| 2 | 75.33 | 67.81 | 8.42 | 6.10 |
| 4 | 114.78 | 110.82 | 9.46 | 7.39 |

The change saved about two seconds in Scenes. Core alone varied by 5.24 s at two worktrees. The small samples cannot attribute the full command difference to this fixture. The 30 s goal remains open.

| New writer batch | Individual seconds | Passed |
| --- | --- | --- |
| Two mixed, warm then clean | 66.32, 111.93 | 2/2 |
| Four mixed, warm pair then clean pair | 105.97, 105.88, 175.19, 174.95 | 4/4 |
| One app edit | 53.38 | 1/1 |
| Two fixture edits | 77.70, 76.18 | 2/2 |
| Two app source restorations | 75.72, 75.72 | 2/2 |
| Four simultaneous app edits | 113.21, 113.25, 116.43, 111.23 | 1/4 |

Mixed runs started half the checkouts without a build directory. Used the reversible scheduler edit described above for app edits. For the two fixture edits added an explicit dictionary type to the fresh cache headers. Restored all sources. Local filtered logs and individual measurements are under `.build/pr57/library/` with the aggregate in `results.csv`.

### Four simultaneous edits

The new writer's first four-edit batch failed at ReaderBookmarkTests line 138, LocalReviewTests line 226 and PublisherCheckTests line 605, respectively in worktrees 0, 1 and 3. All four Scene selections passed. Failed commands exited 1 without driver replay. The hosted control passed all four edits in 117.26–117.94 s. Earlier logs also contain LocalReviewTests line 226 and PublisherCheckTests line 605. Lines 138 and 605 identify test declarations and do not locate the throwing operations. All three cases passed when selected together in all four worktrees on each revision with `scripts/test-swift --skip-build --filter 'readerBookmarksBlockReplacementOnFailedWriteAndRetryDuringClose|localReviewOnReturnChecksAnUncoordinatedEditAndPreservesDeferral|removingADownloadInvalidatesAnOlderForegroundRequestWaitingInAnotherStore'`.

Ran two additional four-way comparisons with both revisions under the same load. Swapped which worktrees used which writer in the second comparison. All eight preparation runs and all eight edited runs passed. Median edited totals for the new and hosted writer respectively were 115.53 and 117.34 s, then 117.80 and 119.71 s. Corresponding Scene medians were 6.63 and 9.26 s, then 6.91 and 9.53 s.

With all four worktrees back on the new writer, all four preparation runs passed and all four app edits passed in 117.93–118.41 s. Counting both homogeneous four-edit batches, five of eight commands passed. Across the complete matrix, all 66 Scene selections passed. The full command passed 36/39 with the new writer and 27/27 with the hosted writer across different workload mixes. The observer saw no test helper or UITest app in front during the monitored batches. The earlier failures remain unresolved for [issue 31](https://github.com/holmgr/unbound-pages/issues/31). These observations do not establish equal reliability. Keep the existing gates, assertions and timeouts. No production or native UI change. Hosted and nightly requirements remain open.

### Separate PR checkout verification

After recording the matrix, a separate `scripts/test` at `257c211` in the PR checkout exited 1 in 55.01 s. Scenes and Rendering passed. Core reported PublisherCheckTests line 171 and driver replay did not run. The same location appears in the earlier `.build/issue41-results/4-editw0.log`. Neither filtered summary identifies the throwing step. `scripts/test-swift --skip-build --filter checksUseTwoSlotsAndValidateQueuedPreferencesAtDispatch` passed in 0.21 s and `scripts/test-swift --skip-build --filter '^UnboundCoreTests\.'` passed all 435 in 26.20 s without Scenes or Rendering. Keep the failed full run visible alongside these diagnostics in `.build/pr57/library/head*.log`.

## 29 December 2026 · M4 · Standard and App migration

The owner selected two PR jobs and nightly interactive CI after two planning reviews. This supersedes the proposed label requirement. Keep the 15-second isolated launch and archive inspection on each PR because the launch control exposed a real crash in issue 4. Interactive regressions may first surface after merge. Keep focused local replay and a complete pre-release run. Retain the old core and label workflow until the hosted safeguards in [TESTING.md](../../TESTING.md#hosted-cutover) pass.

On the M2 Pro with Xcode 27.3 (27C47), starting at `eb98995`, the new selection test failed on all four private cases before `0ec5d93`. `python3 Tests/Checks/standard.py` and `scripts/test` passed after the change, including 435 core, 153 rendering and eight offscreen scene tests in 127.66 seconds overall. The driver invocation control failed against discovery alone. With `33e2478` the same commands passed 11 runner controls, 596 Swift tests and the complete 24-case Debug contract. The warm command took 73.00 seconds. These samples include different build states.

The summary control first observed no rows. The missed-run check rejected a no-op implementation accepting a skipped Mac. After `cb3c931` and `b108b07`, `python3 Tests/Checks/nightly.py` passed both synthetic controls including mixed failures, exit 75, cancelled, pending, skipped and absent runs. The 07:33 UTC Linux check uses the scheduled workflow and actual Mac job on main. It cannot catch a disabled workflow or both schedules being dropped. Review Actions on resuming development. No notification preferences changed.

A local YAML check first found no unconditional App verification job. Verified both names, independent scheduling, checkout pin, disabled credential persistence, merge SHA guard and commands after the split. `python3 Tests/Checks/window_tests.py` and `python3 Tests/Checks/launch.py` passed nine and three controls. `bash -n scripts/verify`, `python3 scripts/check-markdown.py` and `git diff --check` passed. Actionlint 1.7.12 flagged the existing xcode-27 runner label as unknown. Verified the [official label](https://github.blog/changelog/2026-10-15-xcode-27-runner-image-generally-available/) and ran `.build/issue41-delivery/actionlint -config-file .build/issue41-delivery/actionlint.yaml .github/workflows/*.yml` with that one extra label in an ignored local configuration. Passed.

At `f3ae4ed`, `scripts/verify app` passed locally in 184.09 seconds, including the isolated launch, both icon builds and ten archive controls. Ignored results under `.build/issue41-delivery/`. [Manual rehearsal on the published base](https://github.com/holmgr/unbound-pages/actions/runs/52509275915) queued on `eb98995`. Hosted checks on the implementation, the scheduled run and enforcement remain pending. No distribution or hardware gates cleared.

### Final implementation review

Three independent reviewers examined the migration through `48e5344` and the separate follow-up that removes the legacy jobs. The follow-up stays off main until the safeguards pass.

- **PR enforcement.** Require the two observed GitHub Actions checks with strict freshness and administrator enforcement before merging the migration. Keep the current PR requirement, preserve the zero external approvals policy and verify blocking before cleanup.
- **Driver.** Synthetic tests demonstrated that an isolated discovery method could pass and that prints could reach both streams in direct nightly use. At `f06e542` discovery covers the whole module, requires critical checks by name, rejects skipped, failed or incomplete results and suppresses both streams during execution. `python3 Tests/Checks/standard.py` passed 11 controls and `python3 Tests/Driver/contract.py .build/debug/unbound-driver --complete` passed 24 cases.
- **Schedule.** The date test first queried the execution day. After fixing the date, a successful rerun still masked the original result. At `d16968c` use the monitor run's original UTC day, require a first-attempt success and isolate manual and scheduled concurrency. `python3 Tests/Checks/nightly.py` passed both controls. Confirm notification routing to the last cron editor on GitHub.

The migration run of `scripts/verify core` passed all 756 Swift tests, 24 Debug contracts and the harness including survey and output controls in 291.74 seconds before the review fixes. The local cleanup rehearsal first failed when its synthetic checkout omitted the PR policy. Removing the obsolete calls and marker restored `python3 Tests/Checks/standard.py`, `python3 Tests/Checks/nightly.py`, `python3 Tests/Checks/window_tests.py` and `scripts/test` (596 Swift tests and 24 contracts). Keep the shared group and audit inventory for local and nightly use.

After the review fixes `scripts/test` at `d16968c` passed 596 Swift tests and 24 contracts in 87.06 seconds. Actionlint with the same runner label configuration and the Markdown checks passed. Pending hosted PR checks, full manual and scheduled Mac runs, notification delivery and required-check enforcement. No change to release acceptance.

The [manual run on eb98995](https://github.com/holmgr/unbound-pages/actions/runs/52509275915/job/162450630098) ended after 15 minutes without a runner. GitHub cancelled the Mac job after multiple acquisition attempts. No step started. The standard macOS 26 image lists Xcode 26.6 as its newest version. Keep xcode-27 and the exact 27C47 check. Verify availability on the implementation PR and dispatch the full rehearsal on that revision.

### 29 December 2026 · M4 · hosted Library keyboard failure

The [second Core attempt](https://github.com/holmgr/unbound-pages/actions/runs/52511937122/job/162468040056) on merge `29d3981` for `ebf1826` ran on macOS 27.0.1. All eight failing scene cases timed out reaching the native Library sort menu via Tab or Shift-Tab. Rendering, Core and comparison products passed. The Standard subset does not include these cases. Keep the migration gate in place.

On macOS 27.3 the original three tests passed, including a temporary in-process probe reporting Full Keyboard Access off. An assertion before the next layout pass failed for all eight forward and reverse transitions in the keyboard round trip. Removing the SwiftUI focus binding alone also broke traversal out of Sort. In `a3acf3b` use the panel's weak reference to the pop-up and the window's actual first responder in both directions. Keep the settled focus and accessibility assertions. The exact reason for the longer hosted timeout is unconfirmed.

- `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibraryKeyboard(RetriesPartialListings|ShowsAllPDFs|ReachesFilters)'` passed all three tests with the fix.
- `scripts/ui preview library` passed three tests and produced 20 ordinary images under `.build/OrdinaryScene/8c35cbd2-1466-403b-81b2-907ba8deeffc`. Inspected the compact Light and sidebar Dark Library layouts.
- `scripts/verify ui LibraryTests/testLibraryKeyboardReturnFollowsTheDocumentAcrossReadingAndSorting` passed in 56.322 seconds including opening Sort with Space, going back to search and changing order. Ordinary evidence under `.build/WindowTests/Runs/tmptsl8_xgc`.
- `scripts/test` passed 596 Swift tests and 24 contracts. Local logs under `.build/issue41-delivery/focus.JwF9YY`.
- `scripts/verify core` passed 756 Swift tests (164 scene, 154 rendering, 435 core and three comparison), 24 contracts and the harness checks. `scripts/verify app` passed all builds, isolated launch and archive inspection including ten archive controls. No Release launch.

Pending fresh hosted checks and a complete manual nightly before requiring checks or merging. The scheduled run and notification safeguards still apply to cleanup.

### 29 December 2026 · M4 · Tab out of the native sort menu

The [Core retry](https://github.com/holmgr/unbound-pages/actions/runs/52518062861/job/162489198432) on merge `0fc5bb1` for `bdad06c` reached Sort in all eight previously failing cases. Each then timed out on the next Tab to Try Again, Show All PDFs or the table. The other three test products passed. Keep the existing window events and add direct native delivery to the same keyboard round trip. On macOS 27.3 both forward and reverse probes timed out before the change. At `fef8d9c` the active pop-up sends direct Tab and Shift-Tab to the panel's existing focus order. Unhandled keys still use AppKit.

- `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibraryKeyboard(RetriesPartialListings|ShowsAllPDFs|ReachesFilters)'` passed all three tests.
- `scripts/ui preview library` passed three tests. Inspected both compact appearances. All 20 ordinary images under `.build/OrdinaryScene/bb856728-74d4-4e9f-8514-693e099d9c84` matched the previous set byte for byte.
- `scripts/verify ui LibraryTests/testLibraryKeyboardReturnFollowsTheDocumentAcrossReadingAndSorting` passed in 47.384 seconds under `.build/WindowTests/Runs/tmpg6djidlp`.
- `scripts/test` passed 596 Swift tests and 24 contracts. Local verification logs under `.build/issue41-delivery/sort-tab.KE9D7K`.
- `scripts/verify core` passed 164 scene, 154 rendering, 435 core and three comparison tests, 24 contracts and the harness checks. `scripts/verify app` passed all builds, the isolated launch and archive inspection with ten archive controls. No Release launch.

Hosted confirmation on macOS 27.0.1 and the full manual nightly are pending before enforcement and merge. Retain the scheduled and notification checks before removing the legacy workflows.

### 29 December 2026 · M4 · hosted accessibility and sanitizer follow-up

For `f7d1214`, [App](https://github.com/holmgr/unbound-pages/actions/runs/52524203526/job/162548523410) and [Core](https://github.com/holmgr/unbound-pages/actions/runs/52524203526/job/162548523862) again received no runner and ran no steps. Standard succeeded. The [manual nightly](https://github.com/holmgr/unbound-pages/actions/runs/52524225572/job/162501100404) on the same head passed Core, App, Release and Address Sanitizer, including the offscreen keyboard round trip. Native UI and Thread Sanitizer failed. Another retry of the two PR jobs alone would leave those failures outstanding.

- At `f4c959a`, use the primary text color for the two Welcome instructions identified by both hosted audits. Before the change the new 9:1 check failed in Light. `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneExplainsOptInBeforeSavingAnything|ordinarySceneWelcomesBothFilesAndAddressesAtMinimumSize|emptyLinkPanelKeepsLegibleHintsWithIncreasedContrast'` passed all three after the change. Both instructions measured at least 12.27:1 at 1× and 2× across Light and Dark. Inspected both appearances under `.build/OrdinaryScene/0496a001-5817-481a-ad9d-70164b809fb7`. `scripts/ui preview open-url` passed two cases. `scripts/verify ui WelcomeTests/testWelcomeAccessibility` and `scripts/verify ui WelcomeTests/testWelcomeAccessibilityWhileHoveringOpen` passed.
- At `604d453`, the wide Continue Reading layout no longer hides the drop instruction at 585–640 pt. The new test first failed on the missing hint. The regular weight then missed the stroke count at 9:1. Medium primary text passed at both scales. `scripts/ui preview library` passed three cases and checked for overlap with the last row at three heights. Inspected the short layout in both appearances. Final ordinary preview set under `.build/OrdinaryScene/419916ed-2041-4db3-b55a-510ccf3aa27d`. `scripts/verify ui LibraryTests/testLibraryAndContinueReadingAccessibility` passed.
- At `4f856d2`, wait for the native menu to close after Escape before returning through the filters to Search. The hosted test reached Sort but received no text in Search. No local reproduction of this final transition. `scripts/test-swift -Xswiftc -warnings-as-errors --filter ordinarySceneLibraryKeyboardReachesFilters` passed including immediate reversal. `scripts/verify ui LibraryTests/testLibraryKeyboardReturnFollowsTheDocumentAcrossReadingAndSorting` passed in 48.862 seconds. Hosted outcome pending.
- The hosted Thread Sanitizer lane reported a diagnostic and assertions in file drop, transfer cancellation and local file review. The previous report omitted the category and frames. The baseline local `scripts/verify thread` passed all 756 on macOS 27.3. At `b89b56c`, keep only fixed categories and bounded known project locations. The synthetic report initially lost its category. `python3 Tests/Checks/test_output.py` now passes eight controls including privacy markers and the frame cap. `python3 Tests/Checks/standard.py` passed eleven. No sanitizer suppression or timeout changes. The hosted report remains open.

Final local verification at `b89b56c` on macOS 27.3 (26C62), Xcode 27.3 (27C47), arm64. `scripts/verify ui accessibility` passed all four audits together in 57.782 seconds. `scripts/test` passed 596 Swift tests and 24 contracts. `scripts/verify core` and `scripts/verify thread` each passed all 756 Swift tests. Core also passed 24 driver contracts and all supporting controls. `scripts/verify app` passed all builds, isolated launch and archive inspection including ten archive controls. No Release launch. Logs under `.build/issue41-delivery/mac.PnTBwr`. Pending fresh hosted PR and complete nightly results before enforcement and merge. Retain the scheduled and notification safeguards before cleanup.

### 29 December 2026 · M4 · hosted rendering and foreground review

On `df737ef` the [PR Core job](https://github.com/holmgr/unbound/actions/runs/52543416690/job/162610937982) reached a Mac after earlier cancellations. It reported 48 issues in the rendering suite, clustered around opening synthetic links. The [manual nightly](https://github.com/holmgr/unbound/actions/runs/52543438612/job/162566899819) passed Core, App, Release and Thread Sanitizer on the same head. All 35 ordinary UI tests passed, including the Library keyboard case. The Welcome audits failed on the drop instruction. Address Sanitizer reported one failed foreground removal assertion with no sanitizer diagnostic.

- `87d4784` uses medium weight for the Welcome drop instruction and checks its rendered contrast at 9:1 in addition to the system audit. Both `scripts/ui preview open-url` cases and the focused `ordinarySceneExplainsOptInBeforeSavingAnything` test passed. Inspected the Welcome previews in Light and Dark under `.build/OrdinaryScene/ff9eff66-3eaf-490f-99b8-ba94fb4c9b49`. All four `scripts/verify ui accessibility` audits passed in 72.37 s.
- `703cd62` and `900f618` cover loopback setup in the rendering fixture limit. The new setup requirement failed in 13 cases across ten tests, including one indirect user of SavedReader. With those cases scoped and up to eight slots bounded by active processors, `scripts/test-swift -Xswiftc -warnings-as-errors --filter '^UnboundRenderingTests\.'` passed 154 tests in 15.23 s. A separate baseline run with a 256 descriptor soft limit also passed. The hosted cause remains unconfirmed. No network policy, timeout, assertion or concurrency inside a scenario was relaxed.
- `cd8b04d` isolates the missing-notification scenario. The fixture initially failed the new check for an unregistered presenter. Temporarily unregistering only its own presenter leaves the stamp monitor active and prevents a delayed automatic check from competing with the foreground check. Kept all return, deferral, removal, restoration and close assertions. Other cases still exercise presenter delivery, revocation and active checks. All nine LocalReviewTests passed and the focused foreground case passed under Address Sanitizer.

Local macOS 27.3 (26C62), arm64, Xcode 27.3 (27C47) through `900f618`. `scripts/test` passed 596 Swift tests and 24 driver contracts. `scripts/verify core` and `scripts/verify address` passed all 756 Swift tests each. Core passed all supporting controls and 24 driver contracts. `scripts/verify app` passed the builds, isolated launch and archive inspection with ten controls. Logs under `.build/issue41-delivery/render.DXnpOV`. Hosted checks and all six manual nightly lanes remain pending before enforcement and merge. Scheduled success on main and confirmed notifications remain prerequisites for cleanup.

### 29 December 2026 · M4 · shared startup recovery

For `89261c1` the [PR workflow](https://github.com/holmgr/unbound/actions/runs/52560851474) ultimately passed Standard, App and Core. All six PR checks passed, but main had advanced by six survey documentation commits. The [manual nightly](https://github.com/holmgr/unbound/actions/runs/52560881885/job/162666429128) started on its fourth attempt after three failures to acquire a hosted Mac. Core, App, UI (35 ordinary tests and all four audits), Release and Address Sanitizer passed. All 756 tests under Thread Sanitizer completed, but the sanitizer reported a data race between the startup flag read and write in LibraryStore, with WindowRecovery and the minimum-size Welcome scene in the frames. The lane failed.

- `2d2b767` incorporates main at `d5630c8`. `e60ecc3` exercises eight windows sharing one temporary library, checking initial cleanup, reuse of the completed check, and explicit invalidation. All four WindowRecoveryTests passed. The baseline sanitizer runs with `--maximum-repetitions 20` on `ordinarySceneWelcomesBothFilesAndAddressesAtMinimumSize` and `--maximum-repetitions 150` on `windowsShareStartupRecoveryUntilCleanupIsRequestedAgain` did not reproduce the hosted report.
- `72aff80` explicitly synchronizes all access to the startup flag. The store actor still serializes the operation, authorization precedes the fast path and disk operations remain outside the flag lock. No sanitizer suppression or changes to the recovery or conflict policy. The focused run of WindowRecoveryTests, RecoveryNoticeTests, CatalogPressureTests, DownloadRetentionTests, PolicyRevocationTests and the Welcome scene passed 28 cases with warnings as errors. The eight-window test passed the same repeated Thread Sanitizer run. Hosted confirmation remains necessary.

Local macOS 27.3 (26C62), arm64, Xcode 27.3 (27C47) at `72aff80`. `scripts/test` passed 597 Swift tests and 24 contracts. `scripts/verify core` and `scripts/verify thread` passed all 757 Swift tests each, including the Welcome scene. Core also passed 24 driver contracts and all supporting controls. `scripts/verify app` passed all builds, the isolated 15-second launch and all ten archive controls. Logs under `.build/issue41-delivery/startup.39cjsS`. The repository has no matching UI labels. Verify the complete hosted native inventory including all audits in the manual nightly before enforcement and merge. The scheduled run and notification safeguards still apply to cleanup.

### 29 December 2026 · M4 · manual full verification

The owner paused scheduled verification until a future evaluation of Xcode Cloud after Apple Developer Program enrollment. This supersedes the earlier requirement to prove a successful scheduled run and notification delivery. Keep Standard suite and App verification on every PR, local replay for affected interactions, and all six lanes on the exact release candidate. An interaction or sanitizer failure can now first appear during a manual run. Review the [in-flight manual rehearsal](https://github.com/holmgr/unbound/actions/runs/52586770193) at `7311563` and address any failures before merging. Its first attempt failed to acquire a Mac. The retry started. The [PR jobs](https://github.com/holmgr/unbound/actions/runs/52586743580) passed on merge revision `1f55c40`, including Standard, App and the temporary full Core job.

- `191df51` removes both schedules, the monitor and its Actions read permission. Keep the existing workflow path and `scripts/verify nightly` command for manual use. A local YAML check first found the additional schedule. The revised workflow passed the manual-only trigger, single-job, pinned checkout, read-only permission, revision and complete command checks. The simulated six-lane success, pending desktop and failure cases passed with `python3 Tests/Checks/nightly.py`.
- `ce887d4` removes the duplicate Core job and label workflow, reusing the reviewed cleanup. The local two-job check first detected the extra Core job. The updated Standard fixture failed while the runner still depended on the retired label checks. After cleanup the YAML checks and Actionlint passed. The two remaining PR jobs are unconditional and check the merge revision. All nine window harness and three preview controls passed. `scripts/test` passed 597 Swift tests and 24 contracts including all eleven Standard runner controls and eight output controls. `bash -n scripts/verify`, Markdown checks and cumulative diff checks passed. Local logs and workflow checks under `.build/issue41-delivery/manual.uLpILz`. No app or test scenario changes since the rehearsal started.

Pending the manual rehearsal result, current hosted PR results, strict required check enforcement and merge. No changes to signing, publishing or Apple services.

## 30 December 2026 · M4 · Single PR job proposal

Local candidate `eacdc3d` on fresh main `817cdb6`. Issue 41 was open and unassigned with no open PRs. Removing the parallel App job saves one Mac allocation per revision. Keeping both jobs would retain automatic launch, profile, icon and archive coverage. A [real startup crash](issue-4.md) passed builds. Owner acceptance of these risks is pending. Until then retain both requirements. On acceptance the [local policy](../../TESTING.md#requested-native-coverage) supersedes issue 4’s label review and the [20-run follow-up](../../TESTING.md#hosted-cutover) replaces the precondition. Manual Full verification remains required on the exact release candidate.

Local checks passed on arm64 macOS 27.3 (26C62), Xcode 27.3 (27C47), with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.

- Ruby YAML comparison against `git show 817cdb6:.github/workflows/mac.yml` matched after deleting only `jobs.app`. Full verification matched the base byte for byte with only `workflow_dispatch`. Reused the earlier issue 41 Actionlint 1.7.12 binary and configuration (`"$lint" -config-file "$lint.yaml" .github/workflows/*.yml`, adding only the existing xcode-27 label).
- `python3 scripts/check-markdown.py` and `for check in markdown standard nightly window_tests launch; do python3 "Tests/Checks/$check.py"; done` passed under `set -e`. `scripts/test` passed the Debug build, harness, lint, 597 discovered and selected Swift tests including eight offscreen cases, and 24 driver contracts. `git diff --check` and `git diff --cached --check` passed.
- Cumulative self-review and independent read-only review found no actionable issues. Desktop and hardware checks were out of scope for workflow and documentation edits. No release gate or milestone changed.

No publication or protection change. Hosted results remain pending. With authorization, verify Standard on the transition merge SHA and confirm missing App blocks merge before proceeding with the [cutover and rollback procedure](../../TESTING.md#hosted-cutover).

### 30 December 2026 · M4 · Owner decision

After reviewing `4229100`, the owner accepted that startup, profile isolation, icon and archive failures can reach main and authorized the transition PR. The [local checks](../../TESTING.md#requested-native-coverage) supersede the issue 4 label-review condition. Track 20 ordinary runs after cutover. Both required checks stay in place for this PR pending separate authorization to change protection and merge. Verify Standard on the current merge SHA and confirm that missing App blocks merge.

## 30 December 2026 · M4 post-cutover readback

At 10:02 UTC the repository showed [PR #112](https://github.com/holmgr/unbound/pull/112) merged with one passed check. Main was `c888fc7`. The pull request inventory had no open PR and no ordinary PR after the change. The 20-run monitoring sample therefore has no observations yet. Do not count the transition, previous PRs or local runs. The first ordinary run still needs confirmation that pending Standard blocks merge.

The protection readback required only Standard suite from GitHub Actions (app 15368), with strict updates, enforcement for administrators and zero required approvals. Both workflow files matched main. The PR workflow runs Standard and the six-lane workflow is manual. I updated the pending wording in the tracker and testing guide. No check, workflow, branch rule or GitHub setting changed. Neither this readback nor the transition PR establishes a hosted pass for the release candidate.

The 24 local controls for selection, full lane accounting, native inventory and launch passed on the integration tree with `9adf1fd` as its code revision. Markdown references and four link-checker tests passed alongside the documentation.

```sh
gh api repos/holmgr/unbound/branches/main/protection --jq '{checks:.required_status_checks.checks, strict:.required_status_checks.strict, enforceAdmins:.enforce_admins.enabled, requiredReviews:.required_pull_request_reviews.required_approving_review_count}'
git diff c888fc7 -- .github/workflows
python3 scripts/check-markdown.py
for check in standard nightly window_tests launch markdown
do
    python3 "Tests/Checks/$check.py" || exit 1
done
```

## 31 December 2026 · M4 maintainer-run PR pilot

On base `a20fda5`, added an opt-in launcher that runs Standard suite on GitHub's exact test merge in a fresh checkout. A separate check from the private Unbound Local CI app records the actual result. The app is installed on Unbound only with Checks write access and webhooks disabled. Keep GitHub Actions as the required source during the pilot.

`python3 Tests/Checks/local_pr.py` passed four controls for PR eligibility, changed merge parents, stale results and scoped reporting. `python3 scripts/check-markdown.py` and `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer scripts/test` passed on the pilot tree. On Apple silicon with Xcode 27.3 (27C47), `scripts/check-pr-locally 116` passed 974 selected Swift cases and 26 driver contracts at test merge `03692b79c3042b17fabb987abbbf7a037bc3f04d`. App-authenticated publication and trial merge enforcement are pending. Full verification and release gates are outside this pilot.

## 31 December 2026 · M4 local pilot publication

On pilot base `3502c21`, interrupted the first reporting run after finding that a check on the test merge can change which commit GitHub evaluates for required checks. The interruption exposed a checkout cleanup race. The launcher now waits for Standard suite to stop before releasing the checkout. The pilot posts on the PR head and records the tested merge SHA in the summary and external ID. This retains the current Actions check evaluation. See [GitHub's required-check documentation](https://docs.github.com/en/pull-requests/how-tos/merge-and-close-pull-requests/troubleshooting-required-status-checks#conflicts-between-head-commit-and-test-merge-commit).

`python3 Tests/Checks/local_pr.py` passed five controls. A process smoke test observed the child handle interruption before the launcher exited. `python3 scripts/check-markdown.py` passed. The app authentication probe returned an installation token covering Unbound only. The credential is stored outside project checkouts.

On [PR #116](https://github.com/holmgr/unbound/pull/116), the reporting invocation of `scripts/check-pr-locally` passed 974 selected Swift cases and 26 driver contracts on Xcode 27.3 (27C47) in 3:33 elapsed. It published a [successful pilot check](https://github.com/holmgr/unbound/runs/163663733050) on PR head `e14e27e70c4d8ee96b41ef813eac5d386b4a5fa3`. The external ID matches tested merge `03692b79c3042b17fabb987abbbf7a037bc3f04d`. The PR rollup showed the pilot passing and the cancelled Actions check, and the PR remained blocked. Protection readback still required only Actions Standard suite, with strict updates and admin enforcement. Trial merge enforcement with the pilot as a required source is pending. No release gate changed.

## 31 December 2026 · M4 required check from hosted or maintainer-run evidence

On `90e22e8`, moved the required Actions **Standard suite** check to Ubuntu. It accepts a hosted pass from the same workflow run or a completed result from Unbound Local CI with the matching PR head and test merge. The hosted macOS job starts in parallel and stays available for forks and offline maintainers. Strict branch updates, the required Actions context and the release lanes retain their existing policy.

An independent review identified partial reruns that could overlook a retained hosted pass, transient API failures and mismatched app setup instructions. The gate now reads the newest hosted job of the same immutable run across attempts, retries API reads and documents the installed app. Local failures require a new passing local result to supersede them when the gate reads them.

`python3 Tests/Checks/standard_gate.py` passed eight focused controls and `python3 Tests/Checks/local_pr.py` passed five. The reviewer rechecked the API data shape and accepted the existing real PR #116 pilot result with the exact head and merge. The local gate read that result from GitHub and returned success. The workflow parsed as YAML, Markdown links passed and `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer scripts/test` passed 974 selected Swift cases and 26 driver contracts. Live required-check and mergeability evidence remains pending.

## 31 December 2026 · M4 agent-driven local PR checks

Starting from main `83619ac`, switch trusted same-repository PRs targeting main to `scripts/ci PR_NUMBER` during agent delivery. The owner accepts same-user execution for this hobby project. Keep the existing App, exact merge validation and required Ubuntu check. This avoids duplicate hosted Mac runs without adding a persistent runner. Forks and other base branches remain hosted because the reporter refuses them. Browser-only updates need a manual invocation. Full verification remains manual before release.

Local Xcode 27.3 (27C47) `scripts/test` passed 974 Swift cases and 26 driver contracts. The launcher and gate controls passed 17 tests including missing key, rejected arguments, delayed merge readiness, changed revision, wrong publisher, hosted-only fork routing and local-only main routing. GitHub rollout and live check acceptance remain pending.

## 31 December 2026 · Retire hosted-run monitoring

[PR #118](https://github.com/holmgr/unbound/pull/118) merged into main at `caea2cf`. The [required gate](https://github.com/holmgr/unbound/actions/runs/52959083239/job/163967210951) accepted the local result for merge `6299708` and the [hosted Mac job](https://github.com/holmgr/unbound/actions/runs/52959083239/job/163967213365) skipped. The owner retired [#114](https://github.com/holmgr/unbound/issues/114) because the sample excluded local verification. No replacement quota was introduced. GitHub readback confirmed closure as not planned. [#21](https://github.com/holmgr/unbound/issues/21) still requires collaborator verification and [#31](https://github.com/holmgr/unbound/issues/31) retains focused regression controls alongside the current Standard suite. Full release verification is unchanged.
