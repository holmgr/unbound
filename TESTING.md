# Verification and definition of done

[Bootstrap](#bootstrap) · [CI lanes](#ci-lanes) · [Test procedures](#test-procedures-by-area) · [Required evidence](#required-evidence) · [Milestones](#evidence-by-milestone) · [Budgets](#initial-performance-budgets) · [Sensitive runs](#sensitive-test-runs-and-https) · [Completion](#completion-rule)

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

Use `@Test(.libraryFixture)` in UnboundCoreTests for temporary libraries, including helpers that create a `ScratchSpace`. Up to twelve independent cases share the storage executor at once. Each case still runs all its windows, stores and transfers concurrently. Launching hundreds of separate SQLite profiles together can delay processing an already delivered loopback response past the three-second fixture deadline. Keep the deadline and the check that the server received the request.

Run `python3 scripts/check-markdown.py` from the repository root to check local Markdown links and heading anchors without network access. The core lane also runs `python3 Tests/Checks/markdown.py` against temporary documents.

### Focused scenes

For each UI edit start with the narrowest applicable scene. These commands use the same SwiftUI views, synthetic inputs, filtered diagnostics and assertions as the core suite.

```sh
scripts/ui test reader
scripts/ui preview find
scripts/ui preview bookmarks
scripts/ui preview open-url
scripts/ui preview reader
scripts/ui preview library
```

Both modes accept all five names. `test` suppresses file export. `preview` prints only complete, successful sets under a fresh `.build/OrdinaryScene/<UUID>/`. Inspect the paths printed by this invocation. Each run reports its replay command and elapsed time including the Swift build. Run `python3 Tests/Checks/ui.py` for stale, incomplete and failed output controls.

| Scene | Ordinary images in Light and Dark |
| --- | --- |
| find | Narrow search, two images |
| bookmarks | Consent, list, increased contrast, confirmation and empty list, ten images |
| open-url | Welcome, blank address, publisher preview and increased contrast, eight images |
| reader | Welcome, reading, failed open and narrow recovery, eight images |
| library | Continue Reading and Library at 480, 880 and 1200 points, compact recovery and keyboard return with and without the toolbar, twenty images |

For other states use the focused filters below. Keep protected scenes out of capture. Offscreen checks cannot establish keyboard delivery, window placement or composited pixels. Run affected native cases for those changes and keep the full integration gates.

### CI lanes

The [Mac workflow](.github/workflows/mac.yml) and local checks use the same commands from the repository root. Every PR runs `core` and `app`. Run `scripts/verify ui` locally before merging a change to the app, or start the workflow manually with `ui` selected. The nightly run includes it. A manual extended run also exercises the Release package and each sanitizer in a separate job. A nightly schedule uses the repository variable `UNBOUND_NIGHTLY=true` to opt into recurring hosted compute. Leave that variable unset until the owner has allocated minutes. No result bundles, traces, snapshots or builds are uploaded.

| Command | Evidence |
| --- | --- |
| `scripts/verify core` | Strict format lint, Swift build and test with warnings as errors, CLI integration, personal build source checks, benchmark calculation checks |
| `scripts/verify app` | Scheme discovery, Debug and optimized DevRelease, test build, profile isolation, 15-second launch check of the isolated UITest app with fatal exceptions and suppressed output, separate raster build, local Release archive and inspection |
| `scripts/verify ui` | Logged-in ordinary window tests and pixel checks, then the accessibility audits in a second run. Add new audits to the list in `scripts/window-tests`. |
| `scripts/verify release` | Optimized Swift tests, driver and zero leaks on ordinary reader-smoke using Apple's `leaks --noContent --atExit` |
| `scripts/verify address` | Address Sanitizer in a separate scratch directory |
| `scripts/verify thread` | Thread Sanitizer in a separate scratch directory |

The [xcode-27 arm64 image](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md) advertises 27.3 build 27C47 at the versioned path. The script checks the exact build. [Standard hosted images](https://github.com/actions/runner-images#available-images) do not provide macOS 14. Test the archived binary separately on a dedicated macOS 14 Mac and on the current system. Compiling for 14 does not prove runtime compatibility. Package tests alone cannot verify the app. Record benchmarks as they land. EPUBCheck applies only when export ships.

Run all applicable rows. Add coverage at the lowest level that can detect the failure and exercise critical workflows across boundaries.

For an intermittent audit timeout, first run the [isolated full Welcome audit](docs/progress/issue-5.md#baseline) on an unobstructed logged-in Mac. Then run `scripts/verify audit-probe action` to check one type on the same ordinary Welcome window in Light and Dark. Other available types are `parentChild`, `contrast`, `elementDetection`, `hitRegion` and `sufficientElementDescription`. Each command requires exactly one type, a successful XCTest exit and both pairs of start and finish markers. Keep local results under `.build/AuditProbe/Logs/Test`. The diagnostic uses a separate build. Always run `scripts/verify ui` for the required complete audits.

Record macOS and Xcode builds, `xcodebuild -checkFirstLaunchStatus`, screen lock, occlusion and the last marker. XCTest code 1000 while enabling automation precedes the first test. Audit code −56 indicates a timed-out audit. Inspect the local result if neither is clear. Run `python3 Tests/Checks/audit_probe.py` to exercise selector and reporting failures without starting UI automation.

### Native desktop coordination

Use `scripts/verify ui LocalReadingTests/testKeyboardFindAndWrap` for one keyboard case or `scripts/verify ui BookmarkTests` for one class. The unfiltered command remains mandatory before integration. Prefer these commands over raw Xcode invocations. Focused and complete runs use `.build/WindowTests` separately from the app lane.

One method uses a single Xcode test action. A class or full run builds once for testing and enumerates that generated Ordinary `.xctestrun`. Both execution stages reuse it. Keep the checkout stable during the build. Results in `.build/WindowTests/Runs/` must contain the selected passes, including all four audits on a full run. The Library audit covers populated Continue Reading and Library in both appearances. Zero tests, skips and a failed first stage remain failures. Use `python3 Tests/Checks/window_tests.py` for the runner controls. See the [benchmark and native pilot replay](docs/progress/pr-25.md).

Local window tests, audit probes and the app lane’s 15-second launch check share a nonblocking, per-user desktop lock across checkouts. A busy fixture or a locked, asleep or unavailable display exits with 75. Record pending evidence, continue offscreen checks and repeat on an unobstructed desktop. The launch monitor needs no input and can run while locked. Explicit screenshots and audits require a nonempty target fully on the active primary display. A placement failure means the capture is unverified. Move only the ordinary fixture, then repeat. Placement cannot prove the absence of occlusion. The lock only coordinates cooperating scripts. Never kill another agent’s process, change desktop settings or use retries to erase a failed assertion. Exercise contention and interruption with `python3 Tests/Checks/desktop.py`.

## Test procedures by area

[App](docs/testing/app.md) · [Driver](docs/testing/driver.md) · [Transport](docs/testing/transport.md) · [Storage and authentication](docs/testing/storage.md) · [Rendering and reading quality](docs/testing/renderer.md)

### Native app

[Build the app and check ordinary windows, opening, navigation and archives](docs/testing/app.md).

### Personal build

Run `python3 Tests/Checks/personal_build.py` for clean, dirty, unpublished and feature-branch cases using temporary repositories. Follow the [personal build instructions](README.md#use-unbound-while-developing) from a clean main checkout after verification. The helper archives and checks the selected commit without installing or launching it. Rehearse installation and upgrades only in a dedicated test login as described in [Build and launch](docs/testing/app.md#build-and-launch). Ad hoc archive checks do not verify provisioned authentication.

### Catalog upgrades

[Verify schema migration and recovery](docs/testing/storage.md#catalog-upgrades).

### Personal bookmarks

[Exercise bookmark commands, persistence and recovery](docs/testing/app.md#personal-bookmarks).

### Returning to a previous version

[Check revision history, rollback and saved positions](docs/testing/app.md#returning-to-a-previous-version).

### Development driver

[Run headless scenarios and cold restarts](docs/testing/driver.md).

### Renderer experiments

[Compare ordinary and protected rendering](docs/testing/renderer.md#renderer-experiments).

### First-page timings

[Measure time to the first page](docs/testing/renderer.md#first-page-timings).

### Large-document traversal

[Check scrolling and restoration in the long manual](docs/testing/renderer.md#large-document-traversal).

### Cached read memory

[Measure memory when reopening a cached document](docs/testing/renderer.md#cached-read-memory).

### Illustrated memory trial

[Measure memory with illustrations](docs/testing/renderer.md#illustrated-memory-trial).

### Sandboxed storage interruption

[Interrupt protected writes and inspect recovery](docs/testing/storage.md#sandboxed-storage-interruption).

### Publisher transport

[Check refresh, downloads, retries and storage limits](docs/testing/transport.md).

### System TLS checks

[Verify server trust with the isolated TLS fixture](docs/testing/transport.md#system-tls-checks).

### Device authentication

[Exercise private windows and hardware authentication](docs/testing/storage.md#device-authentication).

### Protected library removal

[Verify confirmation, interrupted cleanup and key deletion](docs/testing/storage.md#protected-library-removal).

### Reading-quality checks

[Check the corpus and scoring rules](docs/testing/renderer.md#reading-quality-checks).

### Local PDF survey

[Run the local survey with a separate set of PDFs](docs/testing/renderer.md#local-pdf-survey).

## Required evidence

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
| Before review | Run the core and app lanes on every pull request. Include integration and end-to-end checks on a small corpus. For app changes, run the full UI lane separately on a logged-in Mac or by manual workflow dispatch before merging. Check the cumulative diff and commit history. |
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
