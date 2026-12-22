# Unbound · implementation tracker

**Status** Ready to begin M0. No application builds or tests have run. The two planning reviews are incorporated. They do not satisfy implementation review gates.

**Next action** Inspect the Mac toolchain, then land a buildable package and focused smoke test. Next implement the first typed command with a failing-then-passing locked-read regression case and add its headless scenario in a separate logical step. See [AGENTS.md](AGENTS.md).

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
