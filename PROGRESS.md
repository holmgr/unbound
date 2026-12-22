# Unbound · implementation tracker

**Status** M0 in progress. Existing handoff and branding history preserved on private `holmgr/unbound-pages`. App name follows the handoff, **Unbound**. The two planning reviews do not satisfy implementation review gates.

**Next action** M0.4–5. Measure reversible TextKit 2 and WKWebView prototypes against the same source pages. Exercise bounded encryption, crash recovery and private rendering before adopting either path. M0.2 cold process profiles, M0.6 policy experiments and device checks remain pending.

## M0 · Evidence before adoption

- [ ] M0.1 Verify Branding/Unbound.icon in Icon Composer and integrate per Branding/README.md. Use the raster fallback if needed. Repository baseline, deployment floor, pinned toolchain, shared schemes, sandbox, CI and verified commands.
- [ ] M0.2 Headless list, reader-smoke, private-lock, schema and replay tests. Independent cold processes share only an isolated scenario profile.
- [x] M0.3 Paired manual, marked mixed page, protected fixture, benchmark machine and frozen scoring rules.
- [ ] M0.4 Compare TextKit 2 and WKWebView with Original, dark appearance, VoiceOver and protected rendering. Record 005 after M0.5.
- [ ] M0.5 Protected stream and storage experiment, forced termination, sentinel checks, actual authentication and late callbacks.
- [ ] M0.6 Two-window acceptance, rollback, external replacement, cache expiry, restricted responses and HTTPS fixture.
- [ ] M0.7 Performance report, self-review and independent architectural review. Resolve findings before adopting production dependencies.

## Reader release candidate

- [ ] M1 Expand corpus and pass reading quality, source mapping and progressive rendering gates.
- [ ] M2 Local and private reading, appearance, real lock lifecycle, keyboard, VoiceOver and editor-switch exercise.
- [ ] Review persistence and authorization implementation independently before freezing those interfaces.
- [ ] M3 Linked PDFs, offline restart, storage management, refresh, deferred acceptance and recovery.
- [ ] M4 Bookmarks, usability observations, polish, installed icon verification, full release matrix and independent release review.

## Later scope

- [ ] M5 Only when requested, split view, annotations, history and OCR trials.
- [ ] M6 Only when requested, optional EPUB export.

## Append-only evidence log

For each checkpoint record date, milestone, commit, completed work, exact commands and results, sanitized evidence paths, hardware or manual checks, findings and disposition, remaining blockers and next action. Use pending, passed, failed or out of scope with rationale. Update the current status above when resuming or handing off. Link significant decisions and preserve failed observations alongside retest results.

- 2026-12-22 · Pre-M0 · Recorded baseline `833e0fb` and standardized the product and icon package names on **Unbound** at the owner’s request. Checked local Markdown links and icon manifest paths with Python, then ran `git diff --cached --check`. Icon Composer and app builds remain pending in M0.1.

- 2026-12-22 · M0.1 · Existing clean `main` through `0892ccd` pushed to private origin, verified by `gh repo view holmgr/unbound-pages --json visibility` and `git ls-remote origin refs/heads/main`. Ignore and attribute checks at `46f080d`. Mac14,9, M2 Pro, 32 GB, macOS 27.3 (26C62), Xcode 27.3 (27C47), Swift 6.4.4. The 16 GB reference machine is pending. System xcode-select points at Command Line Tools, use the per-command DEVELOPER_DIR in [TESTING.md](TESTING.md). Xcode first-launch status returned 69, though SDK discovery, SwiftPM and actool work. No machine-wide changes.
- 2026-12-22 · M0.1–2 · `044bda8`, `35375c0`, `c77b1bd`. The [bootstrap and driver commands](TESTING.md#bootstrap) passed in the working tree, four Swift tests and four CLI contract tests. Explicit appearance initially ignored overrides. Locked queries initially returned empty. Both failed before correction and passed afterwards. The driver covers denial, schema, error exits, virtual wait deadlines, replay, redaction and parallel invocations. No real authentication, reading or cold restart claim yet.
- 2026-12-22 · M0.1 · Inspected a disposable copy of Branding/Unbound.icon using Icon Composer 27.3. Verified three groups, five layers, alignment, three strokes, Default and Dark previews down to small sizes, then saved and reopened. Compared decoded JSON to source, equal. Separate `xcrun actool` runs for Unbound and AppIcon with minimum deployment 14.0 emitted Assets.car and ICNS under ignored `.build/IconCheck/` with no asset warnings. Mono preview thumbnail only. Installed appearances, Dock, Finder, Spotlight, app switcher and macOS 14 remain pending.
- 2026-12-22 · M0.1 · Native app step after `246b8f9`. [Native commands](TESTING.md#native-app) built Debug, the UITest bundle, raster fallback and Release archive. Observed Xcode's AppIntents metadata warning for targets without AppIntents, CoreDevice mismatch, stale CoreSimulator and test launcher debugger lookup diagnostics. No Swift or asset warnings. Ad hoc archive verified by `codesign --verify --deep --strict` and `codesign -d --entitlements -`, hardened runtime, sandbox and user-selected read-only only. Deployment 14.0, generated Unbound.icns, no driver/resources from tests. The UI test runner gets Xcode-only exceptions and cannot prove release sandbox behavior.
- 2026-12-22 · M0.1 · Initial blank app failed to expose welcome.title. Corrected the view and used the Mac text label for its heading. Measured 3.095:1 for the secondary subtitle against light, then changed to adaptive primary opacity. Both appearances passed the 4.5:1 check. Verified ordinary screenshots and ⌘, / ⌘W with the Ordinary test command plus `-only-testing:UnboundUITests/WelcomeTests/testWelcomeInBothAppearances` and separately `-only-testing:UnboundUITests/WelcomeTests/testNativeSettingsKeyboardShortcut`. **Failed** `testWelcomeAccessibility`, XCTest audit error −56 after 60 seconds. Reproduced independently and with just the action audit. Runner sample shows XCTest waiting on the test manager audit result. Xcode first launch incomplete. Original full audit remains required. Rerun after component setup on this Mac or a provisioned runner. No private UI on this capturing runner.

- 2026-12-22 · M0.1 · App `6858a84`, release inspection `62688e1`, CI `37abf78`. `scripts/verify core` and `scripts/verify app` passed locally and in a new temporary directory populated by `git checkout-index -a --prefix="$work/"`. Verified debug, ordinary test build, separate raster build, ad hoc layered archive, four Swift tests, four driver tests and three archive controls. `scripts/verify release`, `scripts/verify address`, `scripts/verify thread` passed locally. `scripts/verify ui` returned 65 with two passes and testWelcomeAccessibility failing −56. Test remains mandatory. Hosted CI pending PR or manual run. GitHub lists Xcode 27.3 build 27C47 on xcode-27. No macOS 14 hosted image or registered dedicated runner. Nightly hosted compute requires explicit budget opt-in. The app is a window shell at this checkpoint.

- 2026-12-22 · M0.2–3 · `30ed499` rejects late authentication, invalidates permits immediately, isolates windows and keeps scripted credentials in the development executable. `e39ff60` supplies the annotated manual, inserted, duplicated and deleted variants, marked mixed page and ephemeral private variant. [Provenance and frozen scoring](docs/fixtures.md) use the M2 Pro above for local measurements and retain the separate 16 GB release requirement. No held-out evaluation yet.
- 2026-12-22 · M0.2–4 · `4db6ea6`, `bd5f126`, `ecb7847`, `85e0e35`. PDFKit and Core Graphics position text, identify drawings and map reflowed offsets through original source ranges. Verified the first page, out-of-order opens, failed replacement, revocation, anchor and mode changes. Clean `scripts/verify core` and `scripts/verify app` passed again through 85e0e35. `7b620cb` and `3d3b784` added palette contrast and continuous flow maps. `scripts/verify core` passed 20 Swift and seven CLI tests including both documented scenarios. CLI tests caught early cleanup overwriting the final locked state, then passed with cleanup deferred. PDFKit itself emits attributedStringScaled counts on this OS, no document values observed in that output. Renderer pixels, real authentication, late worker cleanup, large files and process relaunch remain open.
