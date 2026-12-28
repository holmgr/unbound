# Issue 4 · Catch launch failures in PR builds

26 December 2026 · M4 · `747af74` · Xcode 27.3 (27C47).

The [app lane](../../TESTING.md#ci-lanes) launches only the UITest bundle. Checking the identifier protects the ordinary library. Uncaught AppKit exceptions must terminate this process because a damaged app can otherwise survive a simple liveness check. The Release archive still gets inspected without launching it.

- In an isolated worktree based on `cc31140`, temporarily substituted `App/SystemPublisherActivity.swift` from `55cd0a9^`. The original `scripts/verify app` passed despite the crash. With the new check the same command failed at launch with status −5 (SIGTRAP). The script printed only the exit status for that failure.
- Restored the scheduler from `cc31140`. `scripts/verify app` passed, including 15 seconds of app survival, both icon builds and nine archive checks. No change to the scheduler is included.
- `python3 Tests/Checks/launch.py` passed three controls for clean and nonzero early exits, diagnostic suppression, refusal of the production identifier and cleanup on interruption even if the child ignores termination.

The hosted PR run remains pending. Window behavior and the full accessibility audits require the separate UI lane.

## 28 December 2026 · M4 migration decision for issue 41

Retain the PR app lane through [hosted cutover](../../TESTING.md#hosted-cutover). Once replacements are verified, require `ui: all` for changes to startup, identity and build profiles. It runs the 15-second fatal-exception monitor on the exact Ordinary product before testing. Keep the same check in the nightly app lane. This gives desktop-free standard runs but delays detection of an unlabelled startup regression until nightly. The owner must accept that risk and require label review before retiring the current gate.

On a disposable export of `4df0bd6`, used `git show '55cd0a9^:App/SystemPublisherActivity.swift' > App/SystemPublisherActivity.swift`, then `xcodebuild -project Unbound.xcodeproj -scheme Unbound -destination platform=macOS,arch=arm64 -configuration UITest -derivedDataPath .build/DerivedData build-for-testing -testPlan Ordinary` and `python3 scripts/desktop.py launch python3 scripts/check-launch.py`. The control failed as expected with status −5 and no app output. The [issue 41 log](issue-41.md) records the positive control and remaining checks. No change to the production scheduler.
