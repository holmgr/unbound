# M4 · Reader window maintenance

26 December 2026 · [Issue 18](https://github.com/holmgr/unbound-pages/issues/18) · Base `b475421`, macOS 27.3 (26C62), Xcode 27.3 (27C47).

## Characterization and extraction

- `6a36839` adds tests on unchanged production code. A stalled item provider is cancelled at the real 15-second deadline. A synthetic loopback transfer reports the first bytes, throttles intermediate increments to at least one percent and reports completion. A failed file registration preserves the passage and succeeds on retry after the temporary store is restored. The initial test build required explicit `self` in the observation callback.
- `ac9cf5f` moves the error enum and mapping. `df01785` moves the ordinary recent menu. `b459b47` moves drop and paste decoding, leaving admission, grants, cancellation and result handling in the window. `22177c8` gives each window observable preferences with the same public access and protected-scope rules.
- Registration remains in the window because it coordinates session authority, bookmarks, in-flight position changes, catalog refresh and close handling. Moving it would require callbacks into the same state. The open and recovery group and library observer remain together. Compared against the base, the request and recovery code from `receive` through `clearReading` differs only at two calls into preferences. No existing test assertion changed.

## Local verification

Used `export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.

- `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'UnboundRenderingTests'` passed 128 tests at every step above, starting with the characterization-only version.
- `scripts/verify core` passed on `22177c8`, including 671 Swift tests, 24 driver tests and 27 supporting checks.
- `scripts/verify app` passed on `22177c8`. Debug, UITest build, three launch controls, 15-second survival, raster fallback, Release archive and nine archive checks passed. The local log is `.build/batch-app.log`.
- The first `scripts/verify thread` run reported five failed assertions in `localReviewOnReturnChecksAnUncoordinatedEditAndPreservesDeferral` at [lines 169–174](../../Tests/UnboundRenderingTests/LocalReviewTests.swift), matching [the earlier run on issue 9](issue-9.md#integrated-verification). No race was reported. `scripts/test-swift --scratch-path .build/sanitizer-thread --sanitize thread --filter LocalReviewTests` passed all seven tests in isolation. An unchanged file stamp alone cannot explain the failure at line 171, which expects false. An overlapping check or a move notification can also make `checkOnReturn()` return nil. The cause is unconfirmed. The monitor, local review, original assertions and deadlines are unchanged.
- A second full `scripts/verify thread` run on the identical commit reproduced the same five assertions. The other three suites passed both times. The sanitizer gate remains failed. Next isolate the file presenter event and check state immediately after synthetic removal before proposing a change.
- `scripts/verify ui` before and after the extraction is pending. The logged-in display was locked and asleep. Run the ordinary window tests and both-appearance audits with the display available. Hosted verification is pending.

## File presenter timing under Thread Sanitizer

26 December 2026 · Full `scripts/verify thread` also failed the same five assertions at unchanged `b475421` (local log `.build/batch-thread-baseline.log`). Temporary diagnostic builds of the base and `22177c8` recorded only fixed categories for presenter events, check state and results. Neither probe ships.

Writing the duplicate revision delivered a presenter change during a return check. After a 180 ms debounce, the automatic check waited for the prior work and began reading. The next three calls to `checkOnReturn()` encountered an active check. They returned nil without checking the file stamp. The isolated test was fast enough to avoid this overlap.

`77ad9a9` separates the two contracts. One test starts a check and confirms that returning during it leaves the active check in place. The existing sequence waits up to four seconds for a running presenter check to finish between edits. It exercises each return once, retains all original assertions and leaves the production monitor and timing unchanged.

- `scripts/test-swift -Xswiftc -warnings-as-errors --filter UnboundRenderingTests` and `scripts/test-swift --scratch-path .build/sanitizer-thread --sanitize thread --filter UnboundRenderingTests` passed all 129 cases each.
- On `77ad9a9`, `scripts/verify thread` passed all 672 Swift tests. `scripts/verify core` passed 672 Swift tests, 24 driver tests and 27 supporting checks. Local logs are `.build/batch-thread-sync.log` and `.build/batch-core-sync.log`. Launch and archive checks apply unchanged because the follow-up modifies only the test fixture. Native UI remains pending.
