# M4 · Reader scene maintenance

26 December 2026 · [Issue 17](https://github.com/holmgr/unbound-pages/issues/17). Started at `b475421` after the bookmark changes.

## Characterization

The original 113 scene tests passed on macOS 27.3 with Xcode 27.3 (27C47). Commit `e7a1e4c` added two hosted cases before any app edits. They exercise the ordinary offscreen window with a synthetic four-page manual. The toolbar case opts into the AppKit toolbar bridge and queries the window's accessibility navigation tree. It checks page navigation in both directions, disabled controls at each end, accessible page values, and hiding and restoring the toolbar around bookmarks. The failure case checks that a missing file moves focus to Try Again and dismissal returns it to the retained passage.

During test preparation the offscreen segmented picker did not expose a single identifier for the group, and a native toolbar item returned false even when it opened the bookmark panel. The test verifies the resulting panel, toolbar visibility and preserved page. The native window tests cover switching reading modes. Only the new case enables the bridge. Existing tests retain their original hosting and assertions.

## Extraction checks

With `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`, `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'UnboundSceneTests'` passed all 115 cases on the unchanged app at `e7a1e4c` and after each step.

- `221a4ed` moved the localized problem messages together.
- `8e63d3c` passed the scene's focus binding into the recovery bar so each recovery action still uses the shared focus state.
- `0a39a4d` extracted page controls and kept the existing navigation closure.
- `aadea77` passed that closure and the scene's appearance binding to the toolbar. The scene retains the document and overlay checks, revision guards, focus transitions, panels and lifecycle modifiers.

The scene went from 438 lines to 217. Self-review against `b475421` compared all four moved bodies, accounting for indentation, bindings and the page-control call site. Labels, identifiers and modifier order are unchanged. Existing scene assertions are intact. `git diff --check b475421..aadea77` passed.

## Integration

- `scripts/verify core` passed on `aadea77` with 670 Swift tests, 24 driver checks and 27 supporting checks.
- `scripts/verify app` passed on the same source, including Debug and UITest builds, three launch controls, the 15-second launch check, raster fallback, Release archive and nine archive checks. Local build log at `.build/batch-app.log`.
- The baseline desktop preflight returned 75 while the Mac was locked and asleep. No native window tests started. Run `scripts/verify ui` on both `b475421` and `aadea77` in sequence with the Mac unlocked and compare results before merging. Hosted CI and manual VoiceOver checks remain pending.

## Hosted recovery focus

26 December 2026 · [PR 27](https://github.com/holmgr/unbound-pages/pull/27). Hosted app passed on `e35bb69`, but core timed out at the retry-focus check in `ReaderControlsTests.swift`. The filtered log cannot establish the runner's keyboard settings. A local application-class override and volatile preference alone did not reproduce the timeout in 40 isolated cases. Explicitly making buttons ineligible for focus in the offscreen host did reproduce it, with Try Again present and enabled.

The revised test waits for the native passage to take focus on its own and gives buttons keyboard eligibility in that fixture only. It still requires Try Again to receive focus, checks that the passage loses it, and requires the same passage to regain it on dismissal. The three-second deadline and app code are unchanged. Temporarily removing only the retry button's production focus binding failed the same assertion. Restored the binding and verified a clean app diff.

- `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneToolbar|ordinarySceneRecoveryMoves'` passed both tests.
- `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'UnboundSceneTests'` passed all 115 tests on `a7fc57b`. Hosted core rerun and native window comparison remain pending.
