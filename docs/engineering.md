# Engineering requirements

## Design for agent-driven verification from the first commit

- Read the [driver contract](decisions/004-headless-testing.md). Build the shared Swift application layer and development-only unbound-driver in M0. Route SwiftUI and driver actions through the same typed commands, state queries and authorization checks. Keep window and system services behind adapters.
- For each behavior, add a deterministic scenario or extend one. Prefer command and observable-state assertions for logic. Reserve XCUITest for actual macOS interactions and rendering. Provide stable accessibility identifiers without embedding document data.
- Support discovery, versioned JSON input and output, stable error codes, bounded waits, failure exit status and exact replay commands. Document implemented commands in the [driver guide](testing/driver.md) as they land. The command examples in decision 004 are targets until verified on a clean checkout.
## Build for macOS

- Use Swift 6 with strict concurrency, SwiftUI and Observation where available. Prefer native controls, menus, settings, file panels and system behaviors. Use AppKit for specific platform gaps. Respect deployment availability. Justify new dependencies and review their licenses.
- Keep presentation on the main actor. Isolate refresh and reading state, bound concurrent work and keep extraction, OCR, archive writing and directory scans off the main actor. Confine PDFKit objects to their processing context. Pass immutable Sendable values between boundaries. Avoid unchecked concurrency escape hatches.
- Keep the reading engine independent of UI. Separate source access, revision storage, extraction and layout where their responsibilities differ. Use structured concurrency and cooperative cancellation between stages and pages. Measure performance with Instruments before optimizing.
- Enable App Sandbox early. Request the least access needed. Balance security-scoped access on every exit path. Retain no file grant after import. A file grant may exclude its parent. Do not request export permissions.
- Use PDFKit for Original. Preserve source ranges in semantic blocks. Evaluate TextKit 2 and WKWebView with real reading and accessibility tests. If using WebKit, isolate generated content from scripts and remote resources.
- Never edit source PDFs. Make unsupported pages easy to inspect in Original. Defer export and OCR.

## Make Dark Mode a release requirement

- Follow macOS by default. Support System, Light and Dark across the entire app, with explicit Reader palette overrides. Resolve appearance before first paint. Use adaptive semantic colors for content, metadata, comments, selection and controls.
- Preserve figure and Original PDF colors. Keep dimming display-only. Inspect bright transitions during launch, loading, unlocking and theme changes. Preserve focus and reading position. Meet the contrast targets in the [appearance contract](../PLAN.md#appearance-contract) and verify Increase Contrast.
- Treat missing dark states and unreadable text as incomplete work. Headless checks cover theme resolution. Actual pixels, flash-free transitions and VoiceOver require UI verification.

## Treat polish as part of every feature

Follow the [Apple Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines/). Review each changed interaction before moving on.

- Make drag and drop, File → Import PDFs (⌘O), Import from URL (⇧⌘O), paste and keyboard navigation equally usable. Show immediate drop feedback, accurate offline status and honest progress. Keep selection and focus stable. Make cancellation responsive and recovery available inline.
- Use system typography, semantic colors, SF Symbols and standard spacing. Inspect light and dark appearances, minimum and expanded windows, long filenames, localization and right-to-left layouts. Respect Reduce Motion and Increase Contrast.
- Give controls accessible names, values and actions. Convey status beyond color. Verify Full Keyboard Access, focus after failure and progress announcements that avoid chatter. For M4, defer live VoiceOver trials to [#56](https://github.com/holmgr/unbound/issues/56).
- Exercise real Finder and Safari drops, cold offline relaunch, update deferral, Reader/Original switching, permission prompts, closing and reopening the window, and quitting during work. Pair automation with human review for interactions that need judgment. Track outstanding manual checks explicitly.

## Fast UI feedback

Start with the smallest relevant driver scenario or filtered `scripts/test-swift` check. For view edits use [focused scenes](../TESTING.md#focused-scenes) by default. Run `scripts/ui preview find`, `open-url`, `reader` or `library` and inspect the new ordinary images in both appearances. Use `scripts/ui test <scene>` for assertions alone. Keep private checks capture-free.

For input, focus, menus, panels, window behavior, accessibility or displayed pixels, run `scripts/verify ui ClassTests/testMethod` or the [matching groups](../TESTING.md#requested-native-coverage) locally on a free desktop. Run `scripts/verify ui all` for startup, app identity or build-profile changes. It includes the isolated launch monitor. Run `scripts/verify app` for packaging, entitlements, build profiles, icons or archive changes. Run both when applicable. Record the revision, outcomes and remaining gaps. Explain material omissions. Exit 75 means pending. Continue independent work and retry on a free desktop.
