# Original PDF zoom · #13

## 31 December 2026 · M4

Started from `21dd0c1` on macOS 27.3 (26C62) with Xcode 27.3 (27C47).
`xcodebuild -checkFirstLaunchStatus` passed. The owner chose ⌘0 for Actual Size,
⌘9 for Zoom to Fit and continuity across accepted updates of the same PDF.

- `scripts/test-swift --filter originalScaleChanges` reproduced unwanted page reports and a hidden match in a 480 × 1180 window. The initial wider run picked up the same new regression during its build.
- `d7bfcb9` separates the logical destination from the geometric center when the document fits. Coalesce scale and resize notifications through the next main queue turn and realign without calling the PDFKit scale delegate. `scripts/test-swift --filter 'originalScaleChanges|OriginalReaderTests|hostedCanvas'` passed 13 tests. `.build/debug/unbound-driver run reader-smoke --json` and `.build/debug/unbound-driver run private-lock --json` passed.
- `scripts/test-swift --filter manualOriginalScale` initially lost the scale after a mode switch and replacement of the revision. The hosted retest passed after binding the native scale to the window. A first bound check assumed 24 steps would span the range. A disposable PDFKit probe showed 0.1–100 with approximately 1.189× steps. Exercise the final step from just inside each native limit instead.
- `scripts/verify ui LocalReadingTests/testOriginalZoomShortcutsFollowTheFocusedMode` and `scripts/verify ui` returned 75, pending an awake, unlocked console with an active display. No native test or audit ran. Physical pinch and Full Keyboard Access remain pending. Live VoiceOver is deferred to #56.
- `38522cc` adds per-window commands and observes native scale changes. `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'OriginalReaderTests|ReaderCanvasTests|ReaderDefaultsTests|StyleSceneTests|privateCanvas|protectedOriginalAccessibility|ReaderWarningTests'` passed 31 tests. Both driver runs passed again. `scripts/ui preview reader` passed. Inspected all eight ordinary images under `.build/OrdinaryScene/60da2d29-a147-4898-bc64-2f2d4c0cea02/`. The text and recovery controls were legible in both appearances, including narrow error wrapping. The previews do not show native menus.
