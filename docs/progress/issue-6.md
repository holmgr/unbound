# Issue 6 · Open URL text contrast

26 December 2026 · M4 · Mac14,9, macOS 27.3 (26C62), Xcode 27.3 (27C47). The four empty-state labels already inherit the full adaptive foreground from [the earlier correction](issue-5.md#address-contrast-and-minimal-comparison) in `87491cb`. No additional color change was needed.

## Measurements

Contrast relative to 1, rounded to two decimals. Every original measurement had to meet 4.5 before rounding. Each pair is **Light / Dark**.

| Label | Ordinary scene 1× | Ordinary scene 2× | System window 2× | Increased 1× | Increased 2× |
| --- | ---: | ---: | ---: | ---: | ---: |
| Instructions | 16.10 / 13.61 | 14.94 / 12.27 | 14.94 / 10.81 | 20.62 / 16.67 | 21.00 / 16.67 |
| Publisher hint | 15.52 / 13.48 | 14.94 / 12.27 | 14.94 / 10.81 | 20.62 / 16.67 | 21.00 / 16.67 |
| Update schedule | 14.94 / 13.23 | 14.94 / 12.27 | 14.94 / 10.81 | 20.26 / 16.67 | 21.00 / 16.67 |
| Storage hint | 17.58 / 14.11 | 14.94 / 12.27 | 14.94 / 10.81 | 21.00 / 16.67 | 21.00 / 16.67 |

The system window uses `assertTextContrast` on each accessibility element before typing. The 480 × 420 point test scene draws into a 1× sRGB bitmap and the native 2× cache. Both use the same [luminance calculation](../../Sources/UnboundFixtures/TextContrast.swift) on the individual text bounds. Each scene label also needs five qualifying ink pixels against the panel background. The control checks the SwiftUI Increase Contrast environment in both appearances.

The [hosted Light findings](issue-5.md#baseline) predate the change from 80% opacity. The audit and the luminance extrema test sample differently, and the 1× rendering varies across labels. The historical failure did not reproduce locally even before the change. These measurements cannot isolate the cause or establish what the hosted audit will do. No audit or threshold changed.

## Replay

Set `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` and run the following in the issue worktree.

```sh
xcodebuild -project Unbound.xcodeproj -scheme Unbound -destination platform=macOS,arch=arm64 -derivedDataPath .build/DerivedData test -testPlan Ordinary -parallel-testing-enabled NO -only-testing:UnboundUITests/LinkEntryTests/testOpenURLShortcutAndValidationInLightMode -only-testing:UnboundUITests/LinkEntryTests/testOpenURLShortcutAndValidationInDarkMode -only-testing:UnboundUITests/PixelTests
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LinkEntrySceneTests|BookmarkSceneTests'
```

- `1956151` passed both keyboard tests. After `b0614e1` both passed with identical ratios and the embedded color profile check passed. See the fixed `Link contrast` rows in `.build/issue6-native.log` and `.build/issue6-shared.log`. Strict formatting caught an extension access modifier, corrected in `db4e587`.
- The first increased-contrast check failed in both appearances. A separate AppKit probe resolved the two accessibility names to regular Aqua and Dark Aqua. The SDK's NSAppearance.h designates these names for matching only. This also affected the earlier bookmark previews. In `f46abac` the test host sets SwiftUI's underscored writable contrast value and checks the public value. No app or macOS setting changed. All 13 tests passed. See `.build/issue6-injected.log` and the ordinary preview measurements in `.build/OrdinaryScene/link-{empty,increased}-{light,dark}.txt`. Inspected the Light and increased Dark previews.
- Physical 1×, a manual system Increase Contrast toggle and the hosted Mac remain pending. The 1× bitmap and test override exercise local rendering without proving the system settings or a hosted result.

## Combined verification

26 December 2026 · M4 · Both scene checks passed in the full `scripts/verify core` run at `8be7bd6` and the complete sanitizer control at `3959aae`. The [initial integrated UI run](issue-9.md#integrated-verification) stalled before Open URL and the full audits. The focused system measurements above remain separate evidence.

## Two-display recheck

26 December 2026 · M4 · `0a2bc1a` · [Integrated UI verification](issue-9.md#window-verification-on-two-displays). The four Open URL labels passed both keyboard tests in the 31-test run on the primary 2× display. A separate full audit on that display reported all four as failing in Dark at a different window position. Repeated the two keyboard tests with the original 31-test window placement, then all three full audits against the same candidate build. Each label measured 14.94:1 in Light and 11.31:1 in Dark. The audits passed. The earlier failure remains unexplained. These results do not isolate position, timing or display profile as the cause. The full audit and 4.5:1 checks remain mandatory.
