# Unbound · implementation tracker

**Status** M0 in progress. Existing handoff and branding history preserved on private `holmgr/unbound-pages`. App name follows the handoff, **Unbound**. The two planning reviews do not satisfy implementation review gates.

**Next action** Build the sandboxed app, shared scheme and UI plan around the package. Verify icon builds, CI entry points and ordinary window launch. Then extend the driver to authenticated sessions and the paired manual.

## M0 · Evidence before adoption

- [ ] M0.1 Verify Branding/Unbound.icon in Icon Composer and integrate per Branding/README.md. Use the raster fallback if needed. Repository baseline, deployment floor, pinned toolchain, shared schemes, sandbox, CI and verified commands.
- [ ] M0.2 Headless list, reader-smoke, private-lock, schema and replay tests. Independent cold processes share only an isolated scenario profile.
- [ ] M0.3 Paired manual, marked mixed page, protected fixture, benchmark machine and frozen scoring rules.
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
