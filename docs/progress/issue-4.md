# Issue 4 · Catch launch failures in PR builds

26 December 2026 · M4 · `747af74` · Xcode 27.3 (27C47).

The [app lane](../../TESTING.md#ci-lanes) launches only the UITest bundle. Checking the identifier protects the ordinary library. Uncaught AppKit exceptions must terminate this process because a damaged app can otherwise survive a simple liveness check. The Release archive still gets inspected without launching it.

- In an isolated worktree based on `cc31140`, temporarily substituted `App/SystemPublisherActivity.swift` from `55cd0a9^`. The original `scripts/verify app` passed despite the crash. With the new check the same command failed at launch with status −5 (SIGTRAP). The script printed only the exit status for that failure.
- Restored the scheduler from `cc31140`. `scripts/verify app` passed, including 15 seconds of app survival, both icon builds and nine archive checks. No change to the scheduler is included.
- `python3 Tests/Checks/launch.py` passed three controls for clean and nonzero early exits, diagnostic suppression, refusal of the production identifier and cleanup on interruption even if the child ignores termination.

The hosted PR run remains pending. Window behavior and the full accessibility audits require the separate UI lane.
