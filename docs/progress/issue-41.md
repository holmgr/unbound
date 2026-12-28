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
