# M4 · Private library removal interface

26 December 2026 · [Issue 10](https://github.com/holmgr/unbound-pages/issues/10) · Based on `b475421`. The [existing command and recovery protocol](../decisions/002-private-storage.md#removing-the-private-library) still own deletion and authentication.

- `8017696` adds confirmation at the locked gate. The first two tests failed on the missing removal action. They now cover cancellation, unavailable credentials, a denied owner challenge, retry, success and explicit enrollment. The 24 focused tests passed. The question explains what stays outside the library. It contains no private document details.
- `1a5337a` adds File → Remove Private Library… to private windows. A stale question remained open after lock in the first test. The command now validates the original unlocked grant and dismisses the question on lock. The 25 focused tests passed, including a two-window trial with a pending position, revoked permits, an unchanged source PDF, no termination warning and no hidden gate after deactivation. Successful removal returns both windows to setup so the reader can start again or cancel without enrolling.
- SwiftUI’s default shortcut handled Return but missed Escape in the shielded scene. A window-local AppKit key equivalent handles Escape. Both synthetic keys now cancel in Light and Dark at 480 × 420, with and without the increased contrast test override. These layout and accessibility assertions use no captures.
- `2213287` separates retries before and after the irreversible rename. The initial peer-window test failed to find a recovery action. A locked gate now checks cleanup status, and a committed retry can only resume the previous cleanup. The 35 focused tests passed, including repeated key deletion failure, cold recovery, Return to retry, and another process finishing cleanup and enrolling a new key before the stale retry.

## Replay

Use isolated synthetic profiles and injected credentials only. The [private scene checks](../../TESTING.md#device-authentication) prohibit recording.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'privateGate|privateWindows|privateReader|privateOpening|privateFind|privateLifecycle|ScheduledChecksTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'privateGate|privateWindows|privateReader|privateOpening|privateFind|privateLifecycle|ScheduledChecksTests|LibraryCredentialsTests|WindowProtectionTests'
git diff --check b475421
```

The focused checks and whitespace comparison passed. Actual VoiceOver, Full Keyboard Access, physical appearance and device prompts remain pending on a provisioned disposable account under [issue 22](https://github.com/holmgr/unbound-pages/issues/22). Never exercise the command on a personal library.

## Review and retests

26 December 2026 · M4 · Apple silicon, macOS 27.3 (26C62), Xcode 27.3 (27C47). Before review, `scripts/verify core` at `2213287` passed 673 Swift tests, 24 driver tests and 27 supporting checks. The integration lead’s `scripts/verify app` passed the isolated launch check, raster build and nine archive checks. Local logs are ignored under `.build/issue-10-core.log` and `.build/batch-app.log`.

- Self-review reproduced a duplicate publisher-check callback after cancellation. Both counts were wrong through the next unlock. `9f7f5fd` ties the callback to the private window’s actual unlock. The 36 focused tests passed.
- Independent review found a missed success when the retired directory was gone and a retry completed the final parent sync. The two-window regression failed on the missing completion. `0cbe648` checks for the absence of both directories under the enrollment lock and verifies durability. A replacement library returns the reader to Unlock. No second deletion or owner prompt is needed. The 23 tests selected by `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'privateWindows|LibraryCredentialsTests|DirectoryLeaseTests|WindowProtectionTests'` passed.
- Independent review found that cancelling a removal question could retry a missing PDF and discard an unsent address. A save completing behind the question could also lose its restoration update. Both regressions failed before `dcefb02`. The persistent private window now observes the opaque restoration ID and restores once per unlock. The broader replay command above passed all 39 focused tests.
- Re-review found a false success after a transient parent sync error at cold open, even when only a key existed. The key-only regression failed before `56b2f94`. The gate now distinguishes an unavailable check from a prior removal. On retry it checks status without attempting cleanup and leaves the existing key intact. All 40 focused tests passed. The earlier `scripts/verify core` run on `dcefb02` passed 677 Swift tests, 24 driver tests and 27 supporting checks.
- The independent reviewer confirmed both initial findings addressed in `dcefb02` and the key-only case addressed in `56b2f94`. No additional material findings were reported. The integration lead’s app run on `dcefb02` also passed. Private tests remained in-process with injected credentials throughout.

## Final verification

26 December 2026 · M4 · At `56b2f94`, `scripts/verify app` passed Debug and UITest builds, three launch controls, 15-second survival, raster build, Release archive and nine inspection tests. See the local `.build/batch-app-status.log`.

The first `scripts/verify core` at this commit passed all 123 scene tests but reported four failures at `ReaderMonitoringTests.swift:22`. The two ordinary rendering cases share a ten-second wait for the first slice. No change in this branch touches those tests or that rendering path. The app build overlapped this run, but the cause is unconfirmed. See `.build/issue-10-core-final.log`. Without changes, `scripts/test-swift -Xswiftc -warnings-as-errors --filter ReaderMonitoringTests` passed both tests in 0.46 seconds and `scripts/test-swift -Xswiftc -warnings-as-errors --filter UnboundRenderingTests` passed all 125 in 11.26 seconds. The original deadlines and assertions remain in place.

The separate full `scripts/verify core` rerun at `56b2f94` exited successfully with 678 Swift tests, 24 driver tests, 27 supporting checks and 273 local Markdown links. The 125 rendering tests completed in 9.974 seconds. See `.build/issue-10-core-isolated.log`. Monitor the ordinary first-slice wait in hosted CI. Live verification on a provisioned test account remains open as described above.
