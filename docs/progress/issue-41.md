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
