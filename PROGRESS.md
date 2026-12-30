# Unbound · implementation tracker

**Status** M4 is underway. M0 through M3 still need evidence. [GitHub issues](https://github.com/holmgr/unbound/issues) are the work queue. The two planning reviews do not satisfy implementation review gates.

**Recent work** The [private library removal command](docs/progress/issue-9.md#independent-review-and-retests) now has a [confirmation and recovery interface](docs/progress/issue-10.md). [Continue Reading and Library](docs/progress/issue-42.md) restore the saved passage. The [reader and navigation checks](docs/progress/issue-44.md) cover position, keyboard controls and recovery.

**Verification** The [standard suite](TESTING.md#ci-lanes) builds Debug without launching it and is the sole automatic PR check after the [hosted cutover](TESTING.md#hosted-cutover). Record the next 20 ordinary runs in the [issue 41 log](docs/progress/issue-41.md). Full verification is manual and remains required before release. Track [accessibility audit timeouts](https://github.com/holmgr/unbound/issues/5) separately from [automation startup](docs/progress/issue-5.md#30-december-2026--m4-retry-after-native-reader-changes). Preserve the earlier [Dark Open URL failure](docs/progress/issue-6.md#two-display-recheck), [integrated results](docs/progress/issue-9.md#integrated-verification) and [CI corrections](docs/progress/issue-15.md#ci-corrections).

**Release gates** Provisioned authentication, Keychain and private removal checks remain open. Manual keyboard and VoiceOver checks for bookmarks and Library, the six release journeys, signing, self-review and independent release review are still required.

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
