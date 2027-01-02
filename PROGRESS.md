# Unbound · implementation tracker

**2 January 2027 · Library-first work approved · Mac release on HOLD.** The owner adopted the [Mac plan](docs/library-first-plan.md) and a one-time clean start. [#62](https://github.com/holmgr/unbound/issues/62) tracks the #72 study and the fresh store in #80. #75 and #78 are complete. PDF export research #74 and implementation #90 are deferred. [Independent review #79](docs/progress/issue-79.md) is complete. The approved design, automated walkthrough and offline storage checks permit isolated #81 using disposable profiles. Keep app entry points unchanged. Require signed #80 isolation and recovery before production activation in #135 and human #72 validation on the working reader before release in #63. [#63](https://github.com/holmgr/unbound/issues/63) requires #135, the six revised journeys, signed and human evidence, all release checks and independent review. Earlier [candidate evidence](docs/progress/issue-63.md) predates the new scope. No distribution is authorized.

**Mac interaction design frozen.** The owner approved the [single list and continuous Reader](docs/library-first-plan.md#frozen-mac-design). #72 still needs human validation before release. #105 now gates #135 for local moves. Storage and release gates remain open.

**Implementation pending.** Current builds still use references and caches. New imports will create independent copies with automatic progress, an optional source and manual updates. The previous library and keys stay untouched. Readers reimport any originals they want. [Adoption record](docs/progress/issue-62.md).

**Verification** The [Standard suite](TESTING.md#ci-lanes) builds Debug without launching it and remains the sole required PR check. For trusted Unbound branches targeting main, run [local CI](TESTING.md#maintainer-run-pr-verification) after each PR update. Forks and other targets use hosted macOS. Full verification is manual and remains required before release. Track [accessibility audit timeouts](https://github.com/holmgr/unbound/issues/5) separately from [automation startup](docs/progress/issue-5.md#30-december-2026--m4-retry-after-native-reader-changes). Preserve the earlier [Dark Open URL failure](docs/progress/issue-6.md#two-display-recheck), [integrated results](docs/progress/issue-9.md#integrated-verification) and [CI corrections](docs/progress/issue-15.md#ci-corrections).

**Release evidence still required**

| Stage | Available evidence | Remaining proof |
| --- | --- | --- |
| M0 | [Architectural review](docs/m0-review.md), [storage](docs/storage-trial.md) and [transport](docs/transport-trial.md) trials | Installed icon, hardware and protected rendering, controlled HTTPS and performance on the reference Mac |
| M1 | [Fidelity corpus](docs/fixtures.md), [renderer comparison](docs/renderer-trial.md) and [development survey](docs/progress/issue-12.md) | Human assessment, illustrated memory and progressive rendering targets, final renderer decision |
| M2 | [Persistence and authorization review](docs/m2-review.md), local progress and lock regression coverage | Signed offline reopening, Keychain and real authentication, private removal, keyboard and appearance |
| M3 | [Earlier update review](docs/m3-review.md) and recovery tests | URL import, isolated offline reopen, manual update, deferral, rollback and failure recovery |
| M4 | [Continue Reading and Library](docs/progress/issue-42.md), [native Library guide](docs/testing/library-rehearsal.md) and [independent component reviews](docs/progress/issue-63.md) | First-time use, oldest and current OS, signed installation and upgrade, complete verification and independent release review |

## M0 · Evidence before adoption

- [ ] M0.1 Verify Branding/Unbound.icon in Icon Composer and integrate per Branding/README.md. Use the raster fallback if needed. Repository baseline, deployment floor, pinned toolchain, shared schemes, sandbox, CI and verified commands.
- [x] M0.2 Headless list, reader-smoke, private-lock, schema and replay tests. Independent cold processes share only an isolated scenario profile.
- [x] M0.3 Paired manual, marked mixed page, protected fixture, benchmark machine and frozen scoring rules.
- [ ] M0.4 Compare TextKit 2 and WKWebView with Original, dark appearance, VoiceOver and protected rendering. Record 005 after M0.5.
- [ ] M0.5 Protected stream and storage experiment, forced termination, sentinel checks, actual authentication and late callbacks.
- [ ] M0.6 Two-window acceptance, rollback, fresh library isolation, interrupted import and HTTPS fixture.
- [ ] M0.7 Performance report, self-review and independent architectural review. Resolve findings before adopting production dependencies.

## Reader release candidate

Live VoiceOver trials are deferred to [#56](https://github.com/holmgr/unbound/issues/56). Full Keyboard Access, protected accessibility-state checks and all four automated audits remain required for the M4 decision.

- [ ] M1 Expand corpus and pass reading quality, source mapping and progressive rendering gates.
- [ ] M2 Local and private reading, appearance, real lock lifecycle, keyboard and editor-switch exercise.
- [x] Independent [persistence and authorization reviews](docs/m2-review.md) received. Both interfaces remain provisional.
- [ ] M3 URL download and import, offline restart, manual checks, deferred acceptance and recovery.
- [ ] M4 Library and Reader, Private in place, byte-for-byte PDF retention, batch intake, automatic passage resume, usability observations, polish, installed icon verification, full release matrix and independent release review.

## Later scope

After #63 revisit deferred work only when prioritized under [#62](https://github.com/holmgr/unbound/issues/62). Mobile, sync, sharing, moves, Favorites, tags and full #106 parity do not gate the Mac candidate.

- [ ] M5 Only when requested, split view, annotations, history and OCR trials.
- [ ] M6 Only when requested, optional EPUB export.

## Append-only evidence log

Append each checkpoint to one file in [docs/progress/](docs/progress/). Use `issue-N.md` for issue N or `pr-N.md` for a pull request without an issue. Keep the historical milestone files intact. Update this tracker only when milestone status or a release gate changes.

**Protect reader privacy.** Follow the [sensitive test rules](TESTING.md#sensitive-test-runs-and-https). Never include private captures, document data, personal paths or raw diagnostic logs.

For each checkpoint record date, milestone, commit, completed work, exact commands and results, sanitized evidence paths, hardware or manual checks, findings and disposition, remaining blockers and next action. Use pending, passed, failed or out of scope with rationale. Link significant decisions and preserve failed observations alongside retest results.

Historical checkpoints by milestone · [M0](docs/progress/m0.md) · [M1](docs/progress/m1.md) · [M2](docs/progress/m2.md) · [M3](docs/progress/m3.md) · [M4](docs/progress/m4.md)

References to ignored files such as `.build/*.log` describe local evidence. These files are absent from a fresh checkout.
