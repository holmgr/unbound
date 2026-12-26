# Unbound · implementation tracker

**Status** M4 underway on validated paths. M0 through M3 remain open for outstanding evidence. Existing handoff and branding history preserved on private `holmgr/unbound-pages`. App name follows the handoff, **Unbound**. The two planning reviews do not satisfy implementation review gates.

**Next action** M4 · Connect personal bookmarks to app lifecycle, menus and accessible reading controls. Add confirmed protected data removal. Rehearse release journeys, self-review and request independent review. Keep unresolved device, signing and manual gates open.

## M0 · Evidence before adoption

- [ ] M0.1 Verify Branding/Unbound.icon in Icon Composer and integrate per Branding/README.md. Use the raster fallback if needed. Repository baseline, deployment floor, pinned toolchain, shared schemes, sandbox, CI and verified commands.
- [x] M0.2 Headless list, reader-smoke, private-lock, schema and replay tests. Independent cold processes share only an isolated scenario profile.
- [x] M0.3 Paired manual, marked mixed page, protected fixture, benchmark machine and frozen scoring rules.
- [ ] M0.4 Compare TextKit 2 and WKWebView with Original, dark appearance, VoiceOver and protected rendering. Record 005 after M0.5.
- [ ] M0.5 Protected stream and storage experiment, forced termination, sentinel checks, actual authentication and late callbacks.
- [ ] M0.6 Two-window acceptance, rollback, external replacement, cache expiry, restricted responses and HTTPS fixture.
- [ ] M0.7 Performance report, self-review and independent architectural review. Resolve findings before adopting production dependencies.

## Reader release candidate

- [ ] M1 Expand corpus and pass reading quality, source mapping and progressive rendering gates.
- [ ] M2 Local and private reading, appearance, real lock lifecycle, keyboard, VoiceOver and editor-switch exercise.
- [x] Independent [persistence and authorization reviews](docs/m2-review.md) received. Both interfaces remain provisional.
- [ ] M3 Linked PDFs, offline restart, storage management, refresh, deferred acceptance and recovery.
- [ ] M4 Bookmarks, usability observations, polish, installed icon verification, full release matrix and independent release review.

## Later scope

- [ ] M5 Only when requested, split view, annotations, history and OCR trials.
- [ ] M6 Only when requested, optional EPUB export.

## Append-only evidence log

Append each checkpoint to one file in [docs/progress/](docs/progress/). Use `issue-N.md` for issue N or `pr-N.md` for a pull request without an issue. Keep the historical milestone files intact. Update this tracker only when milestone status or a release gate changes.

**Protect reader privacy.** Follow the [sensitive test rules](TESTING.md#sensitive-test-runs-and-https). Never include private captures, document data, personal paths or raw diagnostic logs.

For each checkpoint record date, milestone, commit, completed work, exact commands and results, sanitized evidence paths, hardware or manual checks, findings and disposition, remaining blockers and next action. Use pending, passed, failed or out of scope with rationale. Link significant decisions and preserve failed observations alongside retest results.

Historical checkpoints by milestone · [M0](docs/progress/m0.md) · [M1](docs/progress/m1.md) · [M2](docs/progress/m2.md) · [M3](docs/progress/m3.md) · [M4](docs/progress/m4.md)

References to ignored files such as `.build/*.log` describe local evidence. These files are absent from a fresh checkout.
