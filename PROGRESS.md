# Unbound · implementation tracker

**Status** M4 underway on validated paths. M0 through M3 remain open for outstanding evidence. Existing handoff and branding history preserved on private `holmgr/unbound-pages`. App name follows the handoff, **Unbound**. The two planning reviews do not satisfy implementation review gates.

[GitHub issues](https://github.com/holmgr/unbound-pages/issues) are the work queue. The 26 December local build includes [launch verification](docs/progress/issue-4.md), [bookmark durability](docs/progress/issue-7.md), [PDF survey tooling](docs/progress/issue-11.md), [separate progress records](docs/progress/issue-15.md), [offline recovery](docs/progress/issue-24.md), [audit diagnostics](docs/progress/issue-5.md) and [bookmark controls](docs/progress/issue-8.md).

**Verification status** The [current batch](docs/progress/issue-9.md#integrated-verification) adds the [README](README.md), [Open URL measurements](docs/progress/issue-6.md), [line movement diagnostics](docs/progress/issue-23.md) and the [private removal command](docs/decisions/002-private-storage.md#removing-the-private-library). Local core, app and storage checks passed. The full Thread Sanitizer rerun passed after a local file review test failed once. [Window verification](docs/progress/issue-9.md#window-verification-on-two-displays) passed all 31 ordinary cases and all three full accessibility audits on the candidate in two stages. An earlier [Dark Open URL audit failure](docs/progress/issue-6.md#two-display-recheck) remains unexplained. Hosted checks remain pending. See the [CI corrections](docs/progress/issue-15.md#ci-corrections) to the historical M4 results.

**Release gates** The [private removal review](docs/progress/issue-9.md#independent-review-and-retests) covers the command and recovery. The [confirmation interface](https://github.com/holmgr/unbound-pages/issues/10) and provisioned authentication and Keychain checks remain open. Manual bookmark accessibility checks, the six release journeys, signing, self-review and independent release review are still required.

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
