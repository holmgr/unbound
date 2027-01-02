# Verification and definition of done

[Bootstrap](#bootstrap) · [CI lanes](#ci-lanes) · [Test procedures](#test-procedures-by-area) · [Required evidence](#required-evidence) · [Milestones](#evidence-by-milestone) · [Budgets](#initial-performance-budgets) · [Sensitive runs](#sensitive-test-runs-and-https) · [Completion](#completion-rule)

## Library-first transition

Verify the [frozen design](docs/library-first-plan.md#frozen-mac-design) in both appearances and window sizes. Test selection through filtering and sidebar toggles, keyboard menus, continuous reading, progress fade, passage restoration, appearance changes, inline batch cancellation and retry. Exercise ordinary import followed by both authenticated moves and interruption. Never capture Private. Earlier Continue Reading cases below cover the current build only.

The [six journeys](docs/testing/rehearsal.md) define the target. Commands, counts and selectors below describe the current checkout. Retain regression coverage for earlier workflows while they remain. Update the driver, Standard scenes, fixture data, native inventory, audit groups and expected markers alongside each changed view. Replace Welcome and its hover audit with empty Library and Import hover. Retain URL entry and populated Library for four audits. Record missing new journeys as pending.

Use only disposable installations to test the [one-time fresh start](docs/library-first-plan.md#start-with-a-fresh-library). Verify old storage, keys and restoration remain isolated, including removal from either build. Test clean installation and signed app upgrade. A later restart of the new store must preserve every acknowledged import.

## Bootstrap

Use Xcode 27.3 (27C47), Swift 6 language mode and macOS 14 or newer as the deployment target. Use the full Xcode installation even if Command Line Tools is the system default.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild -version
scripts/test
```

Use `scripts/test-swift` for focused checks too. It runs SwiftPM’s test command with the supplied arguments and filters both output streams before the terminal or CI sees them. A failed assertion can expand an entire document in Swift Testing. Retain only anonymous counts, known source locations and fixed diagnostic categories. ThreadSanitizer reports include up to 12 distinct known Swift source locations, without symbol names, process IDs, addresses or paths. No completed tests is a failure. Run `python3 Tests/Checks/test_output.py` for injected pass, failure, compiler, sanitizer and private marker controls. Diagnose a failure at the reported line with a narrow fixture and noncapturing assertions. Keep protected scenes out of XCTest recording even with the filter in place.

Use `@Test(.libraryFixture)` in UnboundCoreTests for temporary libraries, including helpers that create a `ScratchSpace`. Up to twelve independent cases share the storage executor at once. The short-deadline key deletion test uses `@Test(.isolatedLibraryFixture)` to reserve those slots in its own test process while it exercises the commit boundary. Each case still runs all its windows, stores and transfers concurrently. Launching hundreds of separate SQLite profiles together can delay processing an already delivered loopback response past the three-second fixture deadline. Keep the deadline and the check that the server received the request.

Use `@Test(.readerFixture)` in UnboundRenderingTests for multi-window cases and loopback publishers. Start each server with `ReaderFixture.publisher`, which checks that the case holds a slot. The limit is one case per active processor, up to eight per process. Windows and transfers within a case still run concurrently.

Run `python3 scripts/check-markdown.py` from the repository root to check local Markdown links and heading anchors without network access. The core lane also runs `python3 Tests/Checks/markdown.py` against temporary documents.

### Focused scenes

For each UI edit start with the narrowest applicable scene. These commands use the same SwiftUI views, synthetic inputs, filtered diagnostics and assertions as the core suite.

```sh
scripts/ui test reader
scripts/ui preview find
scripts/ui preview open-url
scripts/ui preview reader
scripts/ui preview library
```

Both modes accept the same scenes. Run `scripts/ui --help` for the current list. `test` suppresses file export. `preview` prints only complete, successful sets under a fresh `.build/OrdinaryScene/<UUID>/`. Inspect the paths printed by this invocation. Each run reports its replay command and elapsed time including the Swift build. Run `python3 Tests/Checks/ui.py` for stale, incomplete and failed output controls.

| Scene | Ordinary images in Light and Dark |
| --- | --- |
| find | Narrow search, incomplete coverage and no searchable text, six images |
| open-url | Welcome, blank address, publisher preview and increased contrast, eight images |
| reader | Welcome, reading, failed open and narrow recovery, eight images |
| library | Continue Reading and Library at 480, 880 and 1200 points, compact recovery and keyboard return with and without the toolbar, twenty images |

For other states use the focused filters below. Keep protected scenes out of capture. Offscreen checks cannot establish keyboard delivery, window placement or composited pixels. Run the relevant native groups locally for those changes. Record the intended journey, failure, cancellation and recovery observations and any missing evidence. Use the driver or temporary probes to explore uncovered states and turn confirmed defects into deterministic tests.

### CI lanes

Run `scripts/test` from each checkout. The [PR workflow](.github/workflows/mac.yml) starts the required **Standard suite** gate on Ubuntu for opened, reopened and synchronized PRs. For Unbound branches targeting main, [run local CI](#maintainer-run-pr-verification) after each update. Forks and PRs targeting other branches start **Hosted Standard suite**, which runs the same command on the test merge. The gate accepts only the designated source for each PR. GitHub cancels superseded workflow runs. Local standard runs need neither GitHub access nor the desktop lease. Keep the Mac awake. The standard command uses only checkout-local build products, synthetic inputs and temporary profiles. It never orders a window on screen, launches the app or waits for another checkout.

Only preparation runs in parallel. The harness checks and lint overlap the build sequence, which runs Debug, the SwiftPM driver build and test discovery in order. All three tasks must pass before the single filtered Swift test invocation starts. Driver replay follows a successful Swift run. A failure or interruption stops the remaining work. Run `python3 Tests/Checks/standard.py` to exercise ordering, cancellation, output filtering and result accounting with synthetic commands.

`swift test list` discovers required products and case counts. The standard filter includes every core case and every rendering case except the real 15-second file-drop timeout. It requires the offscreen Find, Continue Reading passage restoration, offline recovery and Library keyboard return cases. Five capture-free checks cover window concealment, reader text and accessibility, Find editor cleanup, retained Find controls after idle expiry and stale Library edits. Missing selections, failed builds and incomplete summaries fail the run. Rendering limits unrelated heavy reader fixtures to one per active processor and at most eight per process while preserving simultaneous work within each case. Keep the three-second deadline and the independent core limit. The standard suite uses the [complete Debug driver contract](docs/testing/driver.md#scenario-commands). Only complete runs validate the H01–H05 report.

Run [Full verification](.github/workflows/nightly.yml) manually in GitHub Actions on a trusted branch, or run `scripts/verify nightly` locally on a free logged-in display. The command keeps its original name for compatibility. There is no automatic schedule. Before release, dispatch on main and compare the logged checkout SHA with the exact candidate. Require all six lanes, including every native test and all four audits. A missing, skipped, pending or failed lane leaves verification incomplete.

Each lane runs separately in the order below. Failures survive subsequent successes. Exit 75 denotes pending desktop work when nothing else failed. The job summary shows the result and duration of each completed lane. No result bundles, traces, snapshots or builds are uploaded.

| Command | Evidence |
| --- | --- |
| `scripts/test` | Markdown links, selection and redaction controls, strict format, Debug app, package tests and driver with warnings as errors, selected cases and the full Debug driver contract |
| `scripts/verify nightly` | All six complete lanes below, including all harness controls, scenes, synthetic survey sandbox, corpus and optimized checks |
| `scripts/verify core` | Strict format lint, Swift build and test with warnings as errors, CLI integration, personal build source checks, benchmark calculation checks |
| `scripts/verify app` | Scheme discovery, Debug and optimized DevRelease, test build, profile isolation, 15-second launch check of the isolated UITest app with fatal exceptions and suppressed output, separate raster build, local Release archive and inspection |
| `scripts/verify ui` | Logged-in ordinary window tests and pixel checks, then the accessibility audits in a second run. Register new audits in `scripts/ui_groups.py`. |
| `scripts/verify release` | Optimized Swift tests, driver and zero leaks on ordinary reader-smoke using Apple's `leaks --noContent --atExit` |
| `scripts/verify address` | Address Sanitizer in a separate scratch directory |
| `scripts/verify thread` | Thread Sanitizer in a separate scratch directory |

The [xcode-27 arm64 image](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md) advertises 27.3 build 27C47 at the versioned path. The script checks the exact build. [Standard hosted images](https://github.com/actions/runner-images#available-images) do not provide macOS 14. Test the archived binary separately on a dedicated macOS 14 Mac and on the current system. Compiling for 14 does not prove runtime compatibility. Package tests alone cannot verify the app. Record benchmarks as they land. EPUBCheck applies only when export ships.

Run all applicable rows. Add coverage at the lowest level that can detect the failure and exercise critical workflows across boundaries.

For an intermittent audit timeout, first run the [isolated full Welcome audit](docs/progress/issue-5.md#baseline) on an unobstructed logged-in Mac. Then run `scripts/verify audit-probe action` to check one type on the same ordinary Welcome window in Light and Dark. Other available types are `parentChild`, `contrast`, `elementDetection`, `hitRegion` and `sufficientElementDescription`. Each command requires exactly one type, a successful XCTest exit and both pairs of start and finish markers. Keep local results under `.build/AuditProbe/Logs/Test`. The diagnostic uses a separate build. Always run `scripts/verify ui` for the required complete audits.

Record macOS and Xcode builds, `xcodebuild -checkFirstLaunchStatus`, screen lock, occlusion and the last marker. XCTest code 1000 while enabling automation precedes the first test. Audit code −56 indicates a timed-out audit. Inspect the local result if neither is clear. Run `python3 Tests/Checks/audit_probe.py` to exercise selector and reporting failures without starting UI automation.

### Requested native coverage

Choose affected driver scenarios and filtered Swift tests. Inspect [focused previews](#focused-scenes) in Light and Dark for view changes. Keep private checks capture-free. For input, menus, focus, window behavior, pixels and accessibility, run the relevant native cases or groups locally. Combine groups with `scripts/verify ui library,links`.

- Run `scripts/verify ui all` for startup, app identity or build-profile changes. It monitors the isolated UITest product for 15 seconds with fatal exceptions enabled before running native cases. A surviving process alone cannot establish first paint or responsiveness.
- Run `scripts/verify app` for packaging, entitlements, build profiles, icons or archive changes. This lane includes the launch monitor during Full verification. Never launch Release on a personal login.
- Run both commands when applicable, including for build profiles. Record the revision, selection, outcomes and remaining gaps. Explain material omissions. Exit 75 means pending.

| Local group | Expected coverage |
| --- | --- |
| `reader` | LocalReadingTests, FileEventTests and ordinary WelcomeTests including Settings |
| `library` | LibraryTests including the Library and Continue Reading audit, RememberedReadingTests and ForgetFileTests |
| `links` | LinkEntryTests including the Open URL audit, and LocalUpdateTests |
| `accessibility` | All four registered audits, including both Welcome cases |
| `all` | Full discovered plan including fixture and pixel controls. Supersedes other groups |

The [shared selection](scripts/ui_groups.py) validates discovered classes and audit membership. Hosted interactive checks run only during manual Full verification.

### Hosted cutover

[PR #112](https://github.com/holmgr/unbound/pull/112) reduced automatic PR verification to **Standard suite**. The [owner accepted the tradeoff](docs/progress/issue-41.md). Startup, profile isolation, icon and archive failures can reach main. A [startup crash](docs/progress/issue-4.md) previously passed build checks. Run the [required local checks](#requested-native-coverage) for affected changes and all six Full verification lanes before release.

[PR #118](https://github.com/holmgr/unbound/pull/118) moved routine verification for Unbound branches targeting main to the maintainer Mac. The [hosted-run study](https://github.com/holmgr/unbound/issues/114) is retired. Confirm the required **Standard suite** gate accepts the result for the current merge revision before merging. See [local verification and recovery](#maintainer-run-pr-verification).

To roll back with owner authorization, restore the app job and matching policy via PR. Verify both jobs pass on the current merge SHA before requiring App verification again. Preserve strict updates, the GitHub Actions binding, admin enforcement, the PR requirement with zero approvals and all other rules. Confirm protection and record final evidence. Never substitute a synthetic result.

Keep fork approval and read-only workflow permissions. Use only pinned checkout with no persisted credentials and no repository secrets. Never run fork code on personal machines. See [issue 21](https://github.com/holmgr/unbound/issues/21).

Run `python3 Tests/Checks/standard.py`, `python3 Tests/Checks/nightly.py` and `python3 Tests/Checks/window_tests.py` for suite selection, lane accounting and native inventory controls.

### Maintainer-run PR verification

After opening, reopening or updating a trusted Unbound PR targeting main, review its changes and dependencies, then run this from a trusted checkout on the maintainer Mac. Replace `123` with the PR number.

```sh
scripts/ci 123
```

Agents run the command as part of PR delivery. For browser edits and missed runs, invoke it manually. No daemon watches PRs. The command uses the installed **Unbound Local CI** App (ID `6474543`, Checks read/write and Metadata read for `holmgr/unbound` only). Keep `~/.config/unbound-local-ci/app.pem` outside checkouts with permissions `600`. Rotating the key keeps the App ID. Replacing the App requires updating the launcher and gate together.

The launcher briefly retries while GitHub computes mergeability, refuses forks, fetches the test merge into a temporary checkout, checks both parents and runs `scripts/test` with Xcode 27.3 (27C47). Set `DEVELOPER_DIR` if Xcode is outside `/Applications/Xcode.app`. A changed revision discards the result. For a diagnostic run without publishing, use `scripts/check-pr-locally PR_NUMBER`.

The reporter opens the key after the suite has exited and posts **Standard suite (local pilot)** on the PR head, with the tested merge SHA in the check details and external ID. The command uploads no logs. The temporary home separates build settings and products. Processes still run as the local user, so run only code and dependencies you trust with access to that account. The check is an assertion by the maintainer's machine. The Ubuntu job retains the **Standard suite** name and GitHub Actions binding. It validates the app ID, head SHA and test-merge SHA before accepting a local pass. A local failure observed by the gate fails the check. Correct the failure or supersede it with a passing local run, then rerun the gate. Fork PRs use hosted verification exclusively.

If the head or base changes, update the branch as needed and run `scripts/ci PR_NUMBER` for the new merge. If the Ubuntu gate has failed or reached its 40-minute timeout, publish a passing local result first, then choose **Re-run failed jobs** on the current Mac verification run. Confirm **Standard suite** passes before merging. A local pass alone cannot reopen a finished gate.

Run `python3 Tests/Checks/local_pr.py` and `python3 Tests/Checks/standard_gate.py` for the reporter and gate controls.

### Native desktop coordination

Use `scripts/verify ui LocalReadingTests/testKeyboardFindAndWrap` for one keyboard case or `scripts/verify ui RememberedReadingTests` for one class. The unfiltered command runs the complete plan during full verification. Prefer these commands over raw Xcode invocations. Focused and complete runs use `.build/WindowTests` separately from the app lane.

One method uses a single Xcode test action. A class or full run builds once for testing and enumerates that generated Ordinary `.xctestrun`. Both execution stages reuse it. Keep the checkout stable during the build. Results in `.build/WindowTests/Runs/` must contain the selected passes, including all four audits on a full run. The Library audit covers populated Continue Reading and Library in both appearances. Zero tests, skips and a failed first stage remain failures. Use `python3 Tests/Checks/window_tests.py` for the runner controls. See the [benchmark and native pilot replay](docs/progress/pr-25.md).

Local window tests, audit probes and the app lane’s 15-second launch check share a nonblocking, per-user desktop lock across checkouts. A busy fixture or a locked, asleep or unavailable display exits with 75. Record pending evidence, continue offscreen checks and repeat on an unobstructed desktop. The launch monitor needs no input and can run while locked. Explicit screenshots and audits require a nonempty target fully on the active primary display. A placement failure means the capture is unverified. Move only the ordinary fixture, then repeat. Placement cannot prove the absence of occlusion. The lock only coordinates cooperating scripts. Never kill another agent’s process, change desktop settings or use retries to erase a failed assertion. Exercise contention and interruption with `python3 Tests/Checks/desktop.py`.

## Test procedures by area

For an identified Mac candidate, [rehearse the six release journeys](docs/testing/rehearsal.md) and record [hardware and participant results](docs/progress/issue-22.md) before the release decision. Live VoiceOver trials, including [Library recovery](docs/testing/library-rehearsal.md), are deferred to [#56](https://github.com/holmgr/unbound/issues/56) for M4. Full Keyboard Access, protected accessibility-state checks and all four automated audits remain required.

[App](docs/testing/app.md) · [Driver](docs/testing/driver.md) · [Transport](docs/testing/transport.md) · [Storage and authentication](docs/testing/storage.md) · [Rendering and reading quality](docs/testing/renderer.md)

### Native app

[Build the app and check ordinary windows, opening, navigation and archives](docs/testing/app.md).

### Personal build

Run `python3 Tests/Checks/personal_build.py` for clean, dirty, unpublished and feature-branch cases using temporary repositories. Follow the [personal build instructions](docs/testing/app.md#prepare-a-personal-copy) from a clean main checkout after verification. The helper archives and checks the selected commit without installing or launching it. Rehearse installation and upgrades only in a dedicated test login as described in [Build and launch](docs/testing/app.md#build-and-launch). Ad hoc archive checks do not verify provisioned authentication.

### Catalog upgrades

The approved design, automated walkthrough and offline storage checks permit isolated #81 using disposable profiles. Keep app entry points unchanged. Require signed #80 isolation and recovery before production activation in #135 and human #72 validation on the working reader before release in #63.

[Test fresh library recovery and signed isolation](docs/testing/storage.md#fresh-library-recovery) for #80. [Verify schema migration and recovery](docs/testing/storage.md#catalog-upgrades) for the earlier store.

### Personal bookmarks

Reader-created bookmarks are retired. [Verify automatic resume and file access](docs/testing/app.md#personal-bookmarks) instead.

### Returning to a previous version

[Check revision history, rollback and saved positions](docs/testing/app.md#returning-to-a-previous-version).

### Development driver

[Run headless scenarios and cold restarts](docs/testing/driver.md).

Run `swift run unbound-driver run file-import --json` for the
[isolated import and offline restart](docs/testing/driver.md#isolated-file-import)
checks. Only generated PDFs are accepted.

Run `swift run unbound-driver run library-setup --json` for the
[ordinary setup and Private removal interruptions](docs/testing/driver.md#fresh-library-setup).
This command uses only a generated disposable profile.

Run `swift run unbound-driver run passage-history --json` for `back` and `forward`
after a chapter or Find jump. Check the same source position across type changes
and Original. An empty direction returns `invalidPosition`. The `private-lock`
scenario also verifies denial of both commands while locked.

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

Apply every matching row, including indirect effects. Check the applicable [milestone evidence](#evidence-by-milestone), [performance budgets](#initial-performance-budgets) and [completion rule](#completion-rule). For example, a change to Make Private can affect persistence, PDF retention, authentication and visible controls. Follow the [library-first transition](#library-first-transition) when choosing between current and planned journeys.

Maintain one local entry point per CI lane. Keep display-dependent tests on a logged-in Mac and document which steps require hardware.

| Change or checkpoint | Required evidence |
| --- | --- |
| Every code commit | Build affected targets and run focused tests. Resolve new warnings. For documentation, check links, commands and diff hygiene. |
| [Application behavior](docs/decisions/004-headless-testing.md) | Run affected [driver scenarios](docs/testing/driver.md) before committing, the standard suite on each PR and the full suite before release. Verify JSON contracts, replay, invalid input, timeouts, profile isolation, redaction and exit codes. |
| [Appearance](PLAN.md#appearance-contract) | Compare light and dark screenshots for every changed ordinary surface. Exercise system changes, launch, unlock, contrast, keyboard focus and preserved position. |
| [Private in Library](docs/decisions/002-private-storage.md) | Test locked command denial, stale callbacks, cancellation, cross-window isolation, protected storage and sentinel leakage. Verify Touch ID, Mac password fallback and lifecycle events on hardware before release. |
| [Reflow and reading](docs/testing/renderer.md) | Swift Testing with annotated real PDFs. Check page mapping, semantic order, required passages, original-page fallback, progressive rendering, selection, search and stable position through resize and theme changes. |
| [Networking](docs/decisions/003-offline-caching.md) | Use [controlled transport](docs/testing/transport.md) through the production pipeline. Validate public HTTPS and redirects, compare identical and changed files, cancel, interrupt, inject HTML, 404, corruption and disk pressure. Assert no traffic during reading, reopening or source edits. Keep transport exceptions out of production. |
| [Persistence](docs/testing/storage.md) | Remove the disposable original. Verify byte identity, offline cold restart, missing or corrupt bodies, low disk, interrupted setup and import, stale deletion, Undo and Restore. Check no duplicate on retry or cross-collection disclosure. |
| [Revision changes](docs/decisions/001-document-lifecycle.md) | Use paired PDFs with inserted, duplicated and deleted passages. Test Later across restart, Review Update, Restore Previous PDF, ambiguous passages and saved-position recovery. Verify background work cannot move the viewport. |
| PDF retention | Compare authorized stored bytes with synthetic inputs after import, moves, update and rollback. Verify neither collection offers export or requires a writable destination grant. Keep private checks capture-free. |
| Optional EPUB export | When implemented, test the chosen revision, links, navigation, images, archive structure, EPUBCheck, destination collisions and failure isolation. |
| [UI or interaction](docs/engineering.md#fast-ui-feedback) | Follow [requested native coverage](#requested-native-coverage) locally. Inspect changed states in the running app. Capture only ordinary fixtures. Require all native cases and audits during manual Full verification. |
| [Before review](#maintainer-run-pr-verification) | Run `scripts/test` locally. Verify Standard suite on the current PR merge SHA. Record applicable local native and app results and explain gaps. Check the cumulative diff and commit history. |
| Before release | Run the complete suite with `scripts/verify nightly`, including full corpus, restarts, interruption recovery and independent sanitizer builds. Separately run seeded stress trials, large manuals, repeated refresh and release performance measurements on reference hardware. Keep trusted TLS, hardware authentication, signing, manual accessibility and release journeys separate. See [issue 22](https://github.com/holmgr/unbound/issues/22) and [issue 38](https://github.com/holmgr/unbound/issues/38). |
| [Release candidate](docs/testing/rehearsal.md) | Verify the signed sandboxed build on the oldest supported and current macOS. Check clean install, upgrade, Gatekeeper, entitlements, notarization and offline operation. Only when shipping EPUB export, read sample EPUBs in Apple Books and a second reader. |

- Use controlled clocks, deterministic workers and observable conditions. Avoid arbitrary sleeps. Exercise real platform adapters in integration tests. Keep test data isolated and clean up temporary files.
- Use synthetic or redistributable fixtures with recorded provenance. Never commit private documents, credentials, signing material or generated build products.
- Inspect every changed golden file or screenshot. Explain intentional changes. Never regenerate baselines blindly, weaken assertions, disable checks or rely on retries to turn failures green.
- Maintain per-class quality thresholds and a held-out corpus. Track word errors, missing passages, chapter detection and image retention. Investigate regressions even when extraction reports success. Record a reproducer for each new failure.

## Evidence by milestone

Apply suites as their capabilities land. Include newly implemented behavior immediately. Record absent future features as out of scope. Never mark an unavailable test as passed.

- **M0** Record machine, OS, Xcode, fixture provenance and exact commands. Compare both renderers with the same manual and two appearances. Test private transfer, full and interrupted writes, restart and authentication on a sandboxed Mac. Inspect app-owned files, temporary files, SQLite journals, caches and restoration during transfer and after forced termination. Record only pass/fail and sanitized locations. Exercise the multi-window sequence in 001 and real child processes in 004.
- **M1** Freeze labels and thresholds before using held-out samples. Hold out at least 20% of the corpus. For clean text-based prose, require at least 99% normalized word accuracy per document (one minus word edit distance divided by reference word count), ordered required passages and no unsupported-page fallback for designated clean passages. Normalize Unicode, whitespace and annotated line-wrap hyphens only. For manuals, every required passage, diagram, table and code sample must be accurate in context or explicitly flagged with a working Original link. For mixed scans or unsupported layouts require every marked gap to be identified. No silent omissions or incorrect source links. Include a page with selectable text and a missing diagram. Human-check figure meaning and reading order.
- **M2** Require exact anchor recovery for every unambiguous fixture and no silent match for ambiguous ones. Exercise keyboard-only reading, Increase Contrast, dark first frame and restored focus. Track live VoiceOver verification in #56. Check contrast against PLAN.md. Alternate between a protected manual and an editor ten times. Record prompts, interruptions and lost positions with Touch ID and password fallback. No lost committed state. Review friction before changing defaults.
- **M3** Exercise [003](docs/decisions/003-offline-caching.md) through the real request pipeline. Test cold offline reopen, explicit check, restart after Later, stale offers, rollback and source removal. Verify requests, revisions and unchanged progress in two windows and after lock.
- **M4** Rehearse all six journeys, mixed batch intake, private parity, retained revision fidelity, clean install, fresh-start upgrade, lowest supported and current macOS, release entitlements and test-code exclusion. For direct distribution check Developer ID, hardened runtime, notarization, stapling and Gatekeeper with authorized credentials. Record unavailable signing or hardware checks as release blockers. Never publish automatically.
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
