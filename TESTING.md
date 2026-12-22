# Verification and definition of done

## Bootstrap

Use Xcode 27.3 (27C47), Swift 6 language mode and macOS 14 or newer as the deployment target. Use the full Xcode installation even if Command Line Tools is the system default.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild -version
swift build
scripts/test-swift
xcrun swift-format lint --strict -r App UITests Sources Tests Package.swift
```

Use `scripts/test-swift` for focused checks too. It runs SwiftPM’s test command with the supplied arguments and filters both output streams before the terminal or CI sees them. A failed assertion can expand an entire document in Swift Testing. Retain only anonymous counts, known source locations and fixed diagnostic categories. No completed tests is a failure. Run `python3 Tests/Checks/test_output.py` for injected pass, failure, compiler, sanitizer and private marker controls. Diagnose a failure at the reported line with a narrow fixture and noncapturing assertions. Keep protected scenes out of XCTest recording even with the filter in place.

### CI lanes

The [Mac workflow](.github/workflows/mac.yml) and local checks use the same commands from the repository root. Every PR runs the three standard lanes. A manual extended run also exercises the Release package and each sanitizer in a separate job. A nightly schedule uses the repository variable `UNBOUND_NIGHTLY=true` to opt into recurring hosted compute. Leave that variable unset until the owner has allocated minutes. No result bundles, traces, snapshots or builds are uploaded.

| Command | Evidence |
| --- | --- |
| `scripts/verify core` | Strict format lint, Swift build and test with warnings as errors, CLI integration, benchmark calculation checks |
| `scripts/verify app` | Scheme discovery, Debug, test build, separate raster build, local Release archive and inspection |
| `scripts/verify ui` | Logged-in ordinary window tests, pixel checks and accessibility audits |
| `scripts/verify release` | Optimized Swift tests, driver and zero leaks on ordinary reader-smoke using Apple's `leaks --noContent --atExit` |
| `scripts/verify address` | Address Sanitizer in a separate scratch directory |
| `scripts/verify thread` | Thread Sanitizer in a separate scratch directory |

The [xcode-27 arm64 image](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md) advertises 27.3 build 27C47 at the versioned path. The script checks the exact build. [Standard hosted images](https://github.com/actions/runner-images#available-images) do not provide macOS 14. Test the archived binary separately on a dedicated macOS 14 Mac and on the current system. Compiling for 14 does not prove runtime compatibility. Package tests alone cannot verify the app. Record benchmarks as they land. EPUBCheck applies only when export ships.

Run all applicable rows. Add coverage at the lowest level that can detect the failure and exercise critical workflows across boundaries.

### Native app

```sh
xcodebuild -list -project Unbound.xcodeproj
xcodebuild -project Unbound.xcodeproj -scheme Unbound -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/DerivedData -configuration Debug build
xcodebuild -project Unbound.xcodeproj -scheme Unbound -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/DerivedData test -testPlan Ordinary -parallel-testing-enabled NO
xcodebuild -project Unbound.xcodeproj -scheme Unbound -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/DerivedData -configuration Release -archivePath .build/Unbound.xcarchive archive
```

Debug and UITest use separate bundle identifiers. The Ordinary plan requires a logged-in display. Its window screenshots and Xcode-generated diagnostics stay local. Keep protected tests out of this plan. Examine appearances in the resulting test bundle. To verify the raster catalog separately, use the Debug command with `-derivedDataPath .build/Raster` in place of its usual derived data directory and append `EXCLUDED_SOURCE_FILE_NAMES=Unbound.icon ASSETCATALOG_COMPILER_APPICON_NAME=AppIcon`. Separate output directories prevent stale ICNS files from previous builds. Normal app builds use only the layered icon. Local archives use ad hoc signing. Never distribute them.

Run `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'localBookmark|localFiles|localSnapshot'`. Use a disposable file. Verify real Foundation bookmark creation and resolution across separate readers, balanced access on success and failure, locked or revoked denial, stale and damaged input, and that only the original file exists. [Apple’s sandbox guidance](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox) describes explicit read-only scopes. Resolving a stored bookmark must neither show an access dialog nor mount a volume. The package check alone cannot prove restoration by a signed sandboxed app on another launch.

Use `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'rememberedFile|protectedStorageBinds'` for explicit file retention, a new reader and store, exact passage, mode and style, an in-place rewrite, a coordinated atomic replacement, corruption during recovery and protection boundaries. Inspect only the isolated catalog root for the synthetic marker. The separate source directory deliberately retains the original outside the app. No local PDF body should be stored in either library.

Run `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'localProgress|focusedNavigation|interruptedProtectedProgress'`. Save a later focused edit from window two, then a passive save and an earlier navigation from window one. Recreate both stores. Check both the new-open default and window one’s independent record. Lock between a protected recovery marker and its final write, reject the late save and verify the previous position after reauthentication.

Use `scripts/test-swift -Xswiftc -warnings-as-errors --filter windowProgress` for a burst of 13 moves followed by a passive mode change, a rejected save to a blocked scratch directory, retry with newer input and a protected lock immediately after queuing a write. Require a saved state only after storage acknowledges it. Replacing the document or revoking access clears the old queue and its observable document ID.

Use `scripts/test-swift -Xswiftc -warnings-as-errors --filter readerLockDrops` without capture. Revoke a window twice before any page opens, interrupt a new open, unlock before its callback, then revoke with a displayed page and a pending retry. Inspect only the assertions for cleared requests, retry state, dimming and drop target. Pair it with `scripts/render-lab protected`.

Use `scripts/test-swift -Xswiftc -warnings-as-errors --filter readerRetention` for opt-in persistence, restored preferences that differ from application defaults, revocation of the protected list, grant loss, and retrying an open when the previous document’s position could not be saved. The last case blocks the directory in a disposable profile and restores it before retry. The old reading must remain in place until the retry succeeds.

Run `RememberedReadingTests` in the Ordinary plan. In Light and Dark cancel the ⌘S explanation, explicitly remember a synthetic file, change page and mode, quit and launch with the same disposable profile. Use Continue Reading and compare the position, mode and original bytes. Only this fixture build can select a temporary profile by UUID. Run `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneContinue|readerRetention|readerLockDrops|windowProgress'` to exercise the SwiftUI accessibility tree at minimum size, the four most recent buttons, long names, activation, ordered saves, storage failure, retry and revocation without system UI. Enabling accessibility in the test view’s SwiftUI environment leaves macOS settings unchanged. A screen reader and the system audit still need separate checks.

Run `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'relink|readerRetention|ordinarySceneContinue'`. Check an explicit open, an identical copy, changed bytes, a missing grant, a wrong choice, a conflicting path, a successful renewal, stale pending requests, protected isolation and independent fresh and restored positions. Pairs of minimum-size previews include the recovery bar. `RememberedReadingTests/testLocatePDFRenewsAccessThroughTheFilePanel` removes the original synthetic source between launches and reconnects a matching copy using the system panel. Repeat with an actual sandboxed file grant on a provisioned test Mac.

Run `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'RecoveryTests|RecoveryNoticeTests|SceneSaveRecovery'`. A damaged marker stops cleanup. Check denial after lock, another window’s attempted dismissal, a second interruption during review, a pending transfer, and a failed acknowledgement. Verify notices disappear only after the transaction finishes. For the minimum-size ordinary windows, run `UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter ordinarySceneSaveRecovery`. Check both appearances with four recents and with unavailable storage. Open a local document, restore access and retry without moving the passage.

Run `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'readerClosing|windowProgress'`. Close at opt-in and right after turning a page, quit with a closed window still saving, block storage during an active save, retry after recovery and verify synchronous private revocation. Include `RememberedReadingTests/testQuitAfterClosingAWindowKeepsTheLastPage` in the Ordinary plan for the real ⌘W, ⌘Q and relaunch path. Verify the failure dialogs manually with an isolated development profile.

Run `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'windowDestination|readerRestore|ordinarySceneRestoresOnly|ordinarySceneIgnores'`. Test [window restoration](docs/storage-trial.md#window-restoration-and-renewed-file-access) with missing and malformed state, a newly selected file, out-of-order writes across books, a protected session and damaged metadata. On a dedicated test account with window restoration enabled, quit with two remembered windows on different pages. Relaunch and verify both positions, Original or Reader mode and focus. Recheck with restoration disabled and use Continue Reading. The Ordinary UI fixture normally disables macOS restoration to isolate tests.

Run `scripts/test-swift -Xswiftc -warnings-as-errors --filter localMonitor`. Coordinate an atomic write and a move followed by deletion. Confirm immutable source bytes, callback suppression on private lock and replacement, and access balancing after disposal. The SwiftPM fixture writer sends the move notification inside its coordinated write. It runs outside App Sandbox and needs no sandbox rename grant. Only the reader registers a presenter. Repeat in Finder with a read-only user-selected grant to check a real provider and sandbox. Also run `scripts/test-swift -Xswiftc -warnings-as-errors --filter localReviewOnReturn` for changes reported without coordination, unchanged stamps, disappearance, return, deferral and lock. Switch from another editor back to the reader to check the native activation event.

Run `UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneRemoval|readerRemoval|readerLibraryChanges|forgetLocal|forgetWindow|ordinarySceneForgetting'`. Check the named accessibility action on a missing recent PDF. Inspect the confirmation and retry views hosted offscreen in both appearances. Verify that only the chosen library and remembered copies are affected. Compare the source bytes, restoration token, pending saves and cold catalog. Exercise private revocation on both sides of the commit and a lock during blocked registration. Run `ForgetFileTests` in the Ordinary plan for the actual popover, sheet, Escape, File menu and relaunch.

Use `UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneSavedChange|readerSavedChange|savedReplacement|revisionMapping'`. Reopen a known location with new bytes, then change it again before acceptance. Require fresh consent, cancellation, exact or chosen anchors, old state preservation and private revocation. A new path still needs the old digest to relink. In the Ordinary plan use `LocalUpdateTests/testChangingAFileBetweenLaunchesRequiresAnotherDecision` for Escape, Return and the shifted page after a quit.

Run `UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneUpdate|localReview|rememberedReplacement'`. Review the bottom update bar at 480 × 420 in Light and Dark. Check unchanged viewport and source anchor on notification, Later, review of a newer file, duplicate and missing passages, unavailable bytes, deletion, consent, two-window isolation and cancellation just before and after the database commit. Run `LocalUpdateTests` in the Ordinary plan. The fixture writes a replacement, chooses Later and uses ⇧⌘R to accept it from the keyboard. In Finder repeat with the file open twice. Use ⌘R for an explicit check. Confirm the other window stays on its snapshot, including after closing the first window.

Run `FileEventTests/testOpeningAFileFromOutsideTheApp` in the Ordinary plan. Launch the fixture app by sending a file URL containing spaces, then separately send a truncated document. Check for a single window, the expected text and inline recovery. The archive inspection requires alternate PDF viewer registration. Its controls reject broader file claims, ownership and editing roles. In Finder, use Open With on a synthetic PDF and confirm the system's default app remains unchanged.

`FileEventTests/testOpeningMultiplePDFsKeepsTheExistingReader` sends two file URLs together through NSWorkspace to the running UI fixture, with recent items disabled. Require the previous manual and each new title exactly once, close all three using ⌘W and send one more to the same process. Run `scripts/test-swift -Xswiftc -warnings-as-errors --filter externalEvents` for the transient grants, simultaneous events, private-window isolation, no replay and closed windows. Check an actual Finder multi-selection separately.

Run `UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'fileDrop|FileDrop'`. Verify the light and dark `file-drop` and `after-drop` previews under `.build/OrdinaryScene/`. The outline must appear and disappear at minimum size. The item-provider tests cover a local URL with Unicode, cancellation, delivery after closure, an invalid file promise and a batch dropped on a single window. Use Finder to drag one synthetic file over both Reader and Original, leave without dropping, then drop it and check the title, content and error recovery. Use Finder’s Open With to open a batch in separate windows.

The Ordinary plan includes `LocalReadingTests`. In its isolated target only, the system Open sheet starts inside a freshly generated folder. Use ⌘O to open the four-page Guide in both appearances. Verify its unique name in the sheet before using keyboard type selection and Return. Confirm the named Reader text view, canvas pixels, cancellation with Escape, invalid-file recovery, and a working Open action after dismissing the problem. Inspect the ordinary Reader window captures for layout and contrast. In a separate hands-on run check changing views, both page boundaries and focus returning to the document. Never point the fixture runner at personal files.

The core lane also hosts the same SwiftUI scene without driving system UI. In a local checkout use `UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter ordinaryScene` to inspect ordinary content previews under `.build/OrdinaryScene/`. Check the wide and minimum window, ink, adaptive backgrounds, retained reading on failure and the narrow recovery bar. The SwiftPM host uses the system's placeholder app icon. These views omit the title bar and cannot verify real input delivery, first-frame timing, installed branding or the file panel.

Run the Ordinary plan with `-only-testing:UnboundUITests/LocalReadingTests/testKeyboardFindAndWrap`. Use ⌘F, type the fixture phrase without clicking, press Return, repeat with ⌘G and dismiss with Escape. Check the named field, result, wrapped status and selected text. In the four-page Guide, press ⌘↑ and confirm the page indicator goes from 2 to 1. In the two narrow Find previews confirm that the previous and next controls, status and Done fit together. `scripts/test-swift -Xswiftc -warnings-as-errors --filter FieldEditorTests` checks the field editor, a backwards wrap, a miss with the previous selection intact, and focus returning to the document. These cases take turns driving the app’s keyboard. The two-window case moves focus explicitly between live editors and checks each query and selection. Use the window tests for cancellation and revocation without capturing private content.

The Ordinary cases `LocalReadingTests/testGoToPageByKeyboard` and `LocalReadingTests/testOpenChapterFromTheToolbar` exercise ⌘L and the Contents toolbar button. Inspect both Contents sheets, including keyboard focus, the current page, a nested heading and its page number. On the four-page Guide, entering 5 must keep the sheet open with a range hint. Correcting it to 3 must move to page 3. Choosing the second observation goes to its exact position on page 2. In `testChooseChapterUsingArrowKeys`, check the page field’s accessible name. Press ↓ to move into the list, navigate in both directions and use Return on the fourth heading. Check that the selected row has a focus ring. Run `scripts/test-swift -Xswiftc -warnings-as-errors --filter contentsPanel` for localized digits, out-of-range input, an empty outline and teardown while loading.

In `LocalReadingTests/testKeyboardSwitchesBetweenTheDiagramAndReading`, press ⌥⌘↓ twice, ⌘2, ⌘1 and ⌥⌘↑. Require the page values 2, 3, 3, 3 and 2, including the switch to PDFKit. Inspect the ordinary Keyboard-Original capture for the diagram. Try the corresponding View and Go menu items with a document open, at the ends, and with an empty window.

The two `LocalReadingTests/testReadingAppearanceIn…Mode` cases start from a known typography baseline. Inspect the Appearance attachments after ⌘= and Sepia. Check the point-size value, Reset and the restored canvas in both app appearances. In the shared scene tests, change every palette and the typeface, line width and spacing with a selected match. Verify the same source position and text range. Dim and restore the original diagram without replacing PDFKit's document or changing any bytes. Exercise the stored style in a disposable defaults domain and require private changes to leave that domain alone.

After archiving and building the UITest configuration, use the profile check and its negative controls.

```sh
python3 scripts/check-archive.py .build/Unbound.xcarchive/Products/Applications/Unbound.app
python3 Tests/Checks/archive.py .build/Unbound.xcarchive/Products/Applications/Unbound.app .build/DerivedData/Build/Products/UITest/Unbound.app
```

File capabilities must match user-selected read-only and [app-scoped security bookmarks](https://developer.apple.com/documentation/professional-video-applications/enabling-security-scoped-bookmark-and-url-access). The controls also re-sign local copies containing forbidden driver artifacts and require rejection. Do not add general file access for restoration.

The check inspects entitlements, deployment floor, runtime flags, signature, resources and known fixture names. Review new dependencies and the final link graph too. Developer ID, notarization, Gatekeeper and installation checks remain separate.

### Development driver

```sh
swift run unbound-driver list --json
swift run unbound-driver schema --json
swift run unbound-driver run reader-smoke --json
swift run unbound-driver run private-lock --json
swift run unbound-driver run local-restart --json
swift run unbound-driver run cold-restart --json
swift run unbound-driver run policy-restart --json
swift run unbound-driver run linked-refresh --json
swift run unbound-driver run - --seed 1 --json < Sources/UnboundDriver/Scenarios/private-lock.json
swift build && python3 Tests/Driver/contract.py .build/debug/unbound-driver
```

[Version 1](docs/decisions/004-headless-testing.md) accepts an allowlisted scenario or JSON from standard input. Commands complete in order. The [reader-smoke scenario](Sources/UnboundDriver/Scenarios/reader-smoke.json) verifies an actual [synthetic PDF](docs/fixtures.md) passage through Dark, type size and Original round trips. The `findPassage` and `findAbsent` commands search only for fixed test phrases. The first visits the exact match, the second checks a miss without changing position. No query text enters the trace, schema or replay. Optional `expect` fields check error, mode, appearance, pointSize, atPassage and offlineReady without logging document content. The private-lock scenario uses a driver-only scripted authenticator for cancellation, retry and revocation. Real device authentication needs hardware. Waits inspect the current window state and advance virtual time to the deadline on a miss. See `schema` for the supported fields and limits. Results use one-based step numbers. Exit 0 means success, 1 means an assertion or wait failed and 2 means invocation, profile or validation failure before a useful run. Replays contain only validated scenario values. No input paths, user content or public network access.

The [private-lock scenario](Sources/UnboundDriver/Scenarios/private-lock.json) also exercises `{"command":"advance","milliseconds":299999}` (1 through 86,400,000), `activity`, `deactivate` and `activate`. Advance moves the fixture’s monotonic clock. Activity extends only a still-valid grant. A wait checks immediately and again at its virtual deadline. Deactivation revokes private access. Reactivation never unlocks. `python3 Tests/Driver/contract.py .build/debug/unbound-driver -k private_idle` checks the last millisecond, invalid intervals, replay and the unaffected ordinary window.

Run `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'privateLifecycle|DeviceAuthenticatorTests|LibraryCredentialsTests|MacOwnerChallengeTests'` for independent idle deadlines, interrupted setup, cancellation, stale replies, grant checks while the timer is delayed, cover before surface cleanup and disposal. All prompts here are injected. Verify the signed app separately without any screenshot or recording.

`visitChapter` resolves the second observation in the reference manual through the same window-bound table of contents used by the app. It requires the exact source line and omits titles from the trace. Exercise it in reader-smoke and verify locked denial in private-lock. Run `scripts/test-swift -Xswiftc -warnings-as-errors --filter documentContents` for direct and nested PDF destinations, rejection of external actions, a bounded 2,049-entry fixture, cancellation, stale destinations and heading detection when there is no usable outline.

`prepareReader` in reader-smoke and private-lock checks the visible page, monotonically expanding adjacent ranges, a maximum of seven pages and the unchanged source anchor. A locked replay must return `locked` without the text or a page range in the trace.

The [local-restart scenario](Sources/UnboundDriver/Scenarios/local-restart.json) runs `recoverLocal` in an isolated ordinary profile. A child generates the manual, explicitly remembers its security bookmark, sets page two, size and mode as focused input, passively records page three for this window, and exits by SIGKILL. A fresh process and the parent independently look up an opaque window ID and require the third page. Each also resolves the bookmark in a new window, checks the original passage on page two and verifies the source bytes. Switch to Reader and require the same passage in the first prepared region. The command accepts no path. A file on disk does not count as a pinned offline copy. A real sandboxed launch remains a separate check.

The [cold-restart scenario](Sources/UnboundDriver/Scenarios/cold-restart.json) runs recoverCommit, recoverStage and recoverRename. Each operation starts a writer in the disposable ordinary profile. It dies by SIGKILL after the pinned pointer and position have committed, after sealing another body, or after exclusive rename. A separate child with no transport checks the expected recovery counts, exact PDF bytes, offline eligibility, pin, revision, Original mode and exact passage. The scenario then opens the recovered reading in the parent and checks state. Each child has an eight-second wall limit separate from virtual time. A child failure reports restartFailed. Protected authentication is never involved. Signed installed app restart remains a separate check.

The [policy-restart scenario](Sources/UnboundDriver/Scenarios/policy-restart.json) starts ordinary writers with a pinned manual, a saved passage and a positive check for its quote in the catalog. A local fixture withdraws storage permission. The recoverWithdrawal command kills the writer at SQLite commit on a 304. The recoverPurge command kills it after unlink on an identical 200 response. Separate offline children check the expected orphan counts, confirm the absence of the quote and PDF in regular files and verify that an attempted open is denied. These commands exercise independent profiles and leave the parent window unchanged.

The [linked-refresh scenario](Sources/UnboundDriver/Scenarios/linked-refresh.json) uses the application’s URLSession path with scripted loopback HTTP responses and an injected outage. It opens, pins, saves the passage, validates with a 304, reopens offline, interrupts a transfer, defers and accepts an insertion, rechecks and rolls back. Assert edition, check, pinned and update fields only while authorized. A locked step can report denial without emitting these fields. The reopenLink command uses a new store with the same window and no transport. Use cold-restart for separate processes.

Maintain one local entry point per CI lane. Keep display-dependent tests on a logged-in Mac and document which steps require hardware.

| Change or checkpoint | Required evidence |
| --- | --- |
| Every code commit | Build affected targets and run focused tests. Resolve new warnings. For documentation, check links, commands and diff hygiene. |
| Application behavior | Run affected headless scenarios before committing and the full suite on every pull request. Verify JSON contracts, replay, invalid input, timeouts, profile isolation, redaction and exit codes. |
| Appearance | Compare light and dark screenshots for every changed ordinary surface. Exercise system changes, launch, unlock, contrast, keyboard focus and preserved position. |
| Private windows | Test locked command denial, stale callbacks, cancellation, cross-window isolation, protected storage and sentinel leakage. Verify Touch ID, Mac password fallback and lifecycle events on hardware before release. |
| Reflow and reading | Swift Testing with annotated real PDFs. Check page mapping, semantic order, required passages, original-page fallback, progressive rendering, selection, search and stable position through resize and theme changes. |
| Networking | Use injected time and a controlled local HTTP server through production URLSession code. Assert conditional headers, 304, missing validators, identical bodies, redirects, stale responses, cache directives, HTML, truncation, timeouts, 404, cost restrictions, backoff and cancellation. Keep test transport exceptions out of production. |
| Persistence | Relaunch with networking unavailable. Test pinned retention, cleanup, no-store, revalidation requirements, corrupt or missing bodies, full disk, migration, interrupted promotion, local file replacement and removal during refresh. Verify original files remain untouched and permitted user state survives. |
| Revision changes | Use paired PDFs with inserted, duplicated and deleted passages. Test Later across restart, View Update, rollback, ambiguous bookmarks and note recovery. Verify background work cannot move the viewport. |
| Optional EPUB export | When implemented, test the chosen revision, links, navigation, images, archive structure, EPUBCheck, destination collisions and failure isolation. |
| UI or interaction | XCUITest critical paths, accessibility audits and visual comparisons on a pinned runner. Inspect the changed states in the running app. Only ordinary fixtures may be captured. Private rules below take precedence. |
| Before review | Run the standard macOS CI suite, including integration and end-to-end tests on a small corpus. Check the cumulative diff and commit history. |
| Nightly and before release | Full corpus, seeded randomized cases, large manuals, repeated refresh and offline restarts, sanitizers in separate jobs, interruption recovery and release-build performance measurements. Compare with recorded budgets on reference hardware. |
| Release candidate | Verify the signed sandboxed build on the oldest supported and current macOS. Check clean install, upgrade, Gatekeeper, entitlements, notarization and offline operation. Only when shipping export, read sample EPUBs in Apple Books and a second reader. |

- Use controlled clocks, deterministic workers and observable conditions. Avoid arbitrary sleeps. Exercise real platform adapters in integration tests. Keep test data isolated and clean up temporary files.
- Use synthetic or redistributable fixtures with recorded provenance. Never commit private documents, credentials, signing material or generated build products.
- Inspect every changed golden file or screenshot. Explain intentional changes. Never regenerate baselines blindly, weaken assertions, disable checks or rely on retries to turn failures green.
- Maintain per-class quality thresholds and a held-out corpus. Track word errors, missing passages, chapter detection and image retention. Investigate regressions even when extraction reports success. Record a reproducer for each new failure.

## Evidence by milestone

Apply suites as their capabilities land. Include newly implemented behavior immediately. Record absent future features as out of scope. Never mark an unavailable test as passed.

- **M0** Record machine, OS, Xcode, fixture provenance and exact commands. Compare both renderers with the same manual and two appearances. Test private transfer, full and interrupted writes, restart and authentication on a sandboxed Mac. Inspect app-owned files, temporary files, SQLite journals, caches and restoration during transfer and after forced termination. Record only pass/fail and sanitized locations. Exercise the multi-window sequence in 001 and real child processes in 004.
- **M1** Freeze labels and thresholds before using held-out samples. Hold out at least 20% of the corpus. For clean text-based prose, require at least 99% normalized word accuracy per document (one minus word edit distance divided by reference word count), ordered required passages and no unsupported-page fallback for designated clean passages. Normalize Unicode, whitespace and annotated line-wrap hyphens only. For manuals, every required passage, diagram, table and code sample must be accurate in context or explicitly flagged with a working Original link. For mixed scans or unsupported layouts require every marked gap to be identified. No silent omissions or incorrect source links. Include a page with selectable text and a missing diagram. Human-check figure meaning and reading order.
- **M2** Require exact anchor recovery for every unambiguous fixture and no silent match for ambiguous ones. Exercise VoiceOver, keyboard-only reading, increase contrast, dark first frame and restored focus. Check contrast against PLAN.md. Alternate between a protected manual and an editor ten times. Record prompts, interruptions and lost positions with Touch ID and password fallback. No lost committed state. Review friction before changing defaults.
- **M3** Test every row in 003 through the real request pipeline. Use a virtual clock for expiry, a policy-changing 304 and changed 200 with no-store. Assert labels, request counts, conditional headers, open revision, allowed actions and persisted data on relaunch. Cover offline pinning, disk full, storage pressure, retries, redirects, stale responses and lock during refresh.
- **M4** Rehearse all six journeys, migrations, clean install, upgrade, lowest supported and current macOS, release entitlements and test-code exclusion. For direct distribution check Developer ID, hardened runtime, notarization, stapling and Gatekeeper with authorized credentials. Record unavailable signing or hardware checks as release blockers. Never publish automatically.
- **M5–6** Gate editing on durability tests, OCR on measured accuracy per language and export on EPUBCheck with zero errors, reviewed warnings, links, packaging, images and two-reader inspection. These features do not block M4.

## Initial performance budgets

Use an Apple silicon Mac with 16 GB as reference, record the exact model and OS, test release builds and repeat 20 times per case. Use the 19th ordered sample for p95. Measure app-controlled latency separately from network and OS authentication. On a fixed 300-page text manual up to 25 MB target p95 at most 2 seconds to first readable content from local open and 1 second for an eligible cached reopen. For a 100 MB illustrated stress fixture target peak app plus renderer memory under 1 GB and no sustained growth over 20 reopen cycles. No viewport jump on progressive extraction. Check scrolling hitches with Instruments. First visible lock cover must appear by the next rendered frame with immediate command denial.

These are proposed engineering budgets, not measured results. Record baseline and any justified changes in M0 before held-out evaluation. A missed budget requires diagnosis and a recorded decision. Never adjust thresholds merely to pass.

## Sensitive test runs and HTTPS

- Suppress automatic failure screenshots, video, attachment dumps, accessibility trees and private traces in sensitive suites. Use live inspection and noncapturing assertions. Intentionally fail a sentinel test and inspect the result bundle before any upload. If capture cannot be disabled, keep private UI checks out of that runner and use a controlled local inspection. Report sanitised outcomes only.
- Exercise production URLSession trust behavior against a controlled HTTPS fixture with a trusted test certificate on an isolated runner. Cover invalid trust, downgraded and private redirects, and redirect limits. Test destination policy separately with public and nonpublic inputs including resolved addresses. Check the release archive for fixture-only routes, trust changes and driver code. No public network dependency in CI.

## Completion rule

At every milestone, demonstrate the exit journeys, pass applicable automated and manual checks, inspect usability and accessibility, verify performance and privacy, review architecture and dependencies, update commands and decisions, and record a self-review. Require the independent checkpoints in AGENTS.md. No unresolved data loss, unauthorized disclosure, inaccessible core action, unexplained regression or failing required check. Pending evidence keeps a milestone open.

References · [HTTP caching](https://www.rfc-editor.org/rfc/rfc9111) · [URLSession](https://developer.apple.com/documentation/foundation/urlsession) · [PDFKit](https://developer.apple.com/documentation/pdfkit) · [Swift Testing](https://developer.apple.com/documentation/testing) · [EPUBCheck](https://www.w3.org/publishing/epubcheck/)

### Renderer experiments

Run `scripts/render-lab ordinary` on a logged-in Mac after setting DEVELOPER_DIR above. It builds an optimized ad hoc sandboxed lab in an isolated bundle and uses generated pages. Verify the six ordinary previews under `.build/RenderProof/` locally. Compare the selected passage after changing appearance, the WebKit search result, the unchanged Original diagram and its surrounding canvas. The lab checks canvas pixels, the diagram's blue fill and command results. The lab's network client entitlement allows WebKit's content process to start on this Mac. The HTML has a restrictive content security policy, uses a nonpersistent store and blocks navigation. No server is involved. Keep the experiment targets out of the app.

Run `scripts/render-lab protected` separately. The supervisor pipes an ephemeral marker to each child and checks the output in memory. An intentionally failing control must report only a failure code. The lab tests two private sessions alongside an ordinary window, both renderers, Original, revocation during loading and an abrupt child exit. It scans regular files and names in its dedicated container and sandbox temporary directory during use, after lock and on fresh launches after normal exit and SIGKILL. It never follows links or captures private windows. No XCTest, result bundle, private trace or image. This probe can detect literal UUIDs, UTF-16 variants and base64 in readable files. It cannot prove the absence of other encodings, OS-managed data outside the container or content in memory. Test authentication here is injected. Real Keychain access, visible lock timing, full accessibility and system lifecycle checks remain separate.

### First-page timings

Run `scripts/render-lab benchmark` while the Mac is idle. Two separate Release sandbox processes use the same [300-page manual](docs/fixtures.md#performance-inputs). Each process interleaves 20 repetitions of local open and eligible cache reopen, each in Light and Dark. A new window session and reading surface are created each time. The interval starts immediately before the shared open command and ends after the first page’s offscreen bitmap is available. The lab rejects missing text, an unexpected warning, a blank draw, incomplete groups and a 19th ordered sample above the budget. It prints only timing summaries. Local open includes file coordination and hashing. Cached reopen includes policy, database and body verification. The timer excludes fixture preparation, process startup, window construction, post-draw checks, OS compositing and network. These are warm process experiments. Repeat on the reference Mac with the signed reader and measure launch separately.

### Large-document traversal

Run `scripts/render-lab traverse` in an idle session. Separate Release sandbox processes traverse all 300 pages in Light and Dark. Each trial draws 15 new pages, sends a page-down command to the document view, then selects a phrase on the last page of the section. Each action must produce a legible bitmap and the last two must change the sampled ink mask. No images are saved. The shared search and source mapping run before the clock starts. The 19th of 20 ordered samples per action includes offscreen drawing and pixel checks. WebKit searches for the phrase again in its own view. TextKit reveals the shared match by source position. Screen compositing, continuous scroll hitches, real keyboard delivery and VoiceOver still need on-screen evaluation.

### Cached read memory

Run `scripts/render-lab read-memory`. A separate setup process writes a disposable [100 MiB atlas](docs/fixtures.md#performance-inputs) and eligible ordinary cache entry. A fresh Release process checks the opening page and graphics warning on 20 consecutive cached opens. Reject a high-water mark equivalent to two uncompressed bodies (200 MiB) and any group of five closes with a median footprint of 100 MB or more. This isolates storage and extraction from the display views. Compare with the full 1 GB process and renderer gate separately.

### Illustrated memory trial

Run `scripts/render-lab memory` with free space for both local and cached copies. A separate setup process writes a disposable [atlas](docs/fixtures.md#performance-inputs). Each engine and source pair gets a fresh Release process. Each performs 20 open and close cycles alternating Light and Dark. Keep the four-page Reader surface alive when drawing the first and last charts in Original. Require the warnings and blue bars. Take the process high-water mark from TASK_VM_INFO and measure the remaining footprint 120 ms after each close. The report uses decimal MB. Reject a peak of 1,000 MB or more and flag successive increases in all four five-cycle medians for investigation. Inspect any additional growth with Instruments. TextKit and PDFKit run in this process. WKWebView includes additional processes that this command cannot attribute. Require separate combined measurements before accepting WebKit. Repeat for protected inputs and the signed app before release.

### Sandboxed storage interruption

Run `scripts/render-lab storage` locally. A parent generates a fresh opaque directory ID, marker and ephemeral 256-bit key for each case. Children receive them through pipes. They use the development-only injected key, the same library store as the app and generated input chunks. No server, personal profile, credentials on disk, screenshots or result bundle. The command checks mid-write revocation, SIGKILL after the completed stage, after rename and after the pinned pointer commit, followed by isolated process recovery. It also writes and reopens the 100 MiB illustrated atlas. After each trial a final child removes only its disposable UUID directory under the lab container. Keep real network interruption and device authentication as separate gates.

### Publisher transport

The core suite starts isolated Network.framework HTTP fixtures bound to the IPv4 loopback address. Only the fixture target maps validated logical URLs to a local port. Run `scripts/test-swift --filter 'PublisherRouteTests|PublisherEndpointTests|PublisherSocketTests|PublisherHTTPTests|HTTPWireTests|HTTPStreamTests|BoundLoadTests|NetworkOpenTests|NetworkRefreshTests|ValidatedViewTests|ValidatedActivationTests'` for routing, headers, bounded streaming, cancellation, controller and storage checks. Keep all private values synthetic. Never enable HTTP diagnostics containing request headers or URLs.

Run `scripts/render-lab network` to check a 100 MiB protected transfer in the signed local sandbox experiment. The supervisor gives the server entitlement only to this lab mode. Its in-process fixture listens on 127.0.0.1. The client follows the same URLSession data-task path as a real link. Inspect for markers during the transfer, after lock, after SIGKILL during staging and after a committed transfer with a saved page. Require cold recovery with the transport absent. Authentication uses a disposable injected key. This is separate from the HTTPS trust and hardware checks.

### System TLS checks

The core suite runs `scripts/test-swift --filter platformTLSRejects` as part of the full Swift tests. The [local fixture](Tests/Driver/https_fixture.py) makes an untrusted, short-lived test identity in an isolated temporary directory and listens on IPv4 loopback only. The client must report a trust failure. The server independently checks that it received no HTTP request. A second test also requires the expected TLS server name when connecting to a numeric address. See [the transport trial](docs/transport-trial.md) for the address substitution control, connection limits and proxy restrictions. No trust-store updates or URLSession trust overrides.

Use `scripts/verify tls` on a separately provisioned isolated runner for both negative and positive checks. Point UNBOUND_TEST_CERTIFICATE and UNBOUND_TEST_KEY only at that runner’s readable PEM fixture files. Use a dedicated test identity valid for the IP address 127.0.0.1 with the certificate chain already trusted by that runner's normal system policy. The trusted variant opens the generated four-page manual through the same URLSession pipeline and requires memory-only storage. Unavailable material fails this lane explicitly. Never use personal identities or commit certificates or keys.

### Device authentication

Run `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'MacOwnerChallengeTests|DeviceAuthenticatorTests|LibraryCredentialsTests'`. These tests use injected outcomes, temporary directories and in-memory Security attributes. Calls that reach the native adapter must fail before any prompt or item operation. Use a different, noncapturing lane for real authentication.

Run `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'privateOpening|privateReader|privateGate|privateWindows|privateLifecycle|privateFind'` for [private scenes](docs/storage-trial.md#private-window-lifecycle). Use only in-memory assertions. Check the synthetic marker while unlocked, then absence from both the window and view hierarchies. Exercise the native editor, undo, minimum-size disclosures, cancellation, focus, repeated lock, independent windows, unauthorized selection, and a fresh host restoring the saved Original page. These tests use injected authorization and notification centers. They cannot establish real VoiceOver output, physical screen coverage or system prompt behavior.

On the test Mac, use ⇧⌘N and File → Open in Private Window…. Require the system panel only after a successful unlock. Try each with an ordinary window active. Keep a second private window beside it. Test ⇧⌘L, minimization, five minutes of inactivity in just one window, opening and cancelling a sheet, switching spaces, closing a window and quitting with a save in flight. Inspect the menu, title, first visible frame, search, undo and VoiceOver focus on Unlock after each return. No capture, recording or exported accessibility tree.

On a dedicated Mac test account, use a provisioned, sandboxed development app with an isolated bundle identifier. Verify its app identifier and Keychain group before use. Enroll through the private window only after reading the explanation. Try Touch ID, Use Password, Cancel, simultaneous windows, a change of active app during the prompt, screen lock and sleep. Verify a new prompt and the same synthetic marker after an offline restart. Fail if cancellation exposes an item, setup requires a second prompt, a missing key replaces existing material, or deactivation leaves a private session usable. Inspect app-owned files as in the protected renderer trial. Keep only a sanitized outcome and prompt count. Repeat on the signed release candidate in a clean test account. Never change device credentials to run a test.

### Reading-quality checks

Run `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'Corpus|DocumentProofTests|WordScoreTests'` for the [corpus and negative controls](docs/fixtures.md#reading-quality-corpus). The same cases run in `scripts/verify core` and the optimized and sanitizer suites. Read each document's word errors and count separately. A short document cannot be offset by high accuracy in a longer one. Keep the separately required order, source geometry and Original checks even when word accuracy passes.

The core, release and sanitizer lanes keep individual held-out regression counts under ignored `.build/Quality/` with UTC, lane and unique suffix. Only the five allowlisted numeric result lines enter those files. Incomplete and duplicate counts fail verification. Counts by themselves do not establish that the associated run passed. Check the command's exit status and remaining tests.
