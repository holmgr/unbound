# Issue 22 · Hardware and participant evidence

## 29 December 2026 · M4 preparation

[Owner checks](https://github.com/holmgr/unbound/issues/22) and [live VoiceOver trials](https://github.com/holmgr/unbound/issues/56) require the [candidate](issue-63.md) and a disposable test account. All rows below are **pending**. No provisioning, signed install, live authorizations or human observations are claimed by this checklist. An ad hoc build cannot exercise the provisioned Keychain group.

### Before a trial

1. Choose one revision. Record the full commit, build, signing category, date, exact Mac model, memory, macOS and Xcode builds, appearance and a short anonymous trial ID. Link each result to that setup. Use separate setups for the [isolated development identity](../testing/app.md#build-and-launch) and installed candidate. Reserve one desktop. Keep the personal installation and profile untouched.
2. Use only the [disposable fixtures and controlled publisher](../testing/rehearsal.md#prepare-privately). Only the owner handles signing, provisioning, installations, user settings or destructive trials. No private captures, recordings, transcripts, accessibility dumps, identifiers, paths, network addresses or credential details. Stop if recording cannot be disabled.
3. Append one observation per row, mode and system tested. Distinguish an assisted trial from a first-time pass. Record the last completed step and a separate defect reference for a failure. Link each retest to the original and retain both. Repeat affected checks on the actual integration revision after fixes.

### Trial register

| Trial ID and setup | Check and variant | Result and last completed step | Defect or prior trial |
| --- | --- | --- | --- |
| — | — | Pending | — |

### Required checks

Each item below can produce multiple rows. Run on macOS 14 and current macOS as required by the [release matrix](../../TESTING.md#required-evidence).

| Area | Record separately |
| --- | --- |
| Signing first | Owner verifies the sandbox, app identifier and Keychain group on the provisioned isolated build. Inspect [archive identity, entitlements and exclusions](../testing/app.md#archive-inspection) again on the final candidate. |
| [Private windows](../testing/storage.md#device-authentication) | Setup, Touch ID, password fallback, Cancel, two simultaneous windows, switching apps during a prompt, screen lock, sleep, offline relaunch. Check immediate command denial, cover by the next frame and no access from stale callbacks. Keep only a sanitized outcome and prompt count. Repeat with the installed candidate. |
| [Private removal](../testing/storage.md#protected-library-removal) | Disposable library only. Check cancellation, fresh authorization, locked recovery, noninteractive key deletion, interrupted cleanup and relaunch. Keep the ordinary library and source files intact. |
| Reading beside an editor | Ten manual switches between a private manual and an editor. Exercise Touch ID and password fallback. Count prompts, interruptions and lost positions. Verify committed state survives. |
| [Six journeys](../testing/rehearsal.md#participant-tasks) | Record each first-time and guided attempt separately using the [observer checks](../testing/rehearsal.md#observer-checks), including real Finder and Safari drops, cold offline reading, revision choices and recovery. |
| Input and appearance | Full Keyboard Access, Increase Contrast, Reduce Motion, launch, loading, unlocking and theme transitions. Check focus, restored position, legibility, flash-free first frames and unchanged Original colors. Inspect minimum and expanded windows. |
| VoiceOver | Opening, reading, finding, updating and error recovery. Check focus and status announcements without recording speech. Include the separate Library trials below. |
| [Performance](../../TESTING.md#initial-performance-budgets) | Apple silicon, 16 GB, release builds. Use 20 trials per case and sample 19 in sorted order for p95. Local 300-page text ≤2 s, eligible cached reopen ≤1 s. Account separately for network and authentication. Check the 100 MB illustrated stress case for combined peak below 1 GB and no sustained growth over 20 cycles. Inspect scrolling in Instruments and progressive position stability. |
| Installed candidate | Developer ID, hardened runtime, notarization, stapling, Gatekeeper, clean install, upgrade, [catalog preservation](../testing/storage.md#catalog-upgrades), offline operation and relaunch. Inspect the icon in Finder, Dock, Spotlight and app switcher in each supported appearance. No distribution. |

### Library and bookmarks with VoiceOver

Use the [Library rehearsal](../testing/library-rehearsal.md) for controlled partial failures and check the installed candidate separately. If a state is reachable only in the rehearsal host, identify it explicitly and leave the corresponding candidate result pending.

| Trial | Required observation |
| --- | --- |
| Partial sources | In Light and Dark, fail local files only and saved links only, each in Continue Reading and Library. Verify the spoken source, available documents and actions, no stale rows and the appropriate Retry. |
| Retry | For every preceding combination, restore the source and activate Retry with VoiceOver. Require one copy of each result, no obsolete error, retained selection and focus on the intended PDF or search when nothing matches. |
| Removal | On disposable copies, cancel and confirm Forget PDF, Forget Link and Remove Download in separate trials. Check target and spoken consequences, affected windows, Finder bytes, retained or deleted bookmarks and reconnection. |
| Bookmarks | Two positions on one page and one from an earlier revision. Distinguish page, position, version and saved time without quoting text. On the second row, require initial Cancel focus, Return and Escape restoring that row in separate trials, and explicit removal of that bookmark alone. |
| Private confirmation | Lock during confirmation on the provisioned account. Check that the details and removal action are unreachable and that no removal occurred. Record the outcome only. |

Prepared against `cb45159` on Mac14,9, macOS 27.3 (26C62), Xcode 27.3 (27C47). `scripts/rehearse-library --check` passed eight offscreen recovery trials and six isolation checks. [Automated evidence](issue-56.md) is supplemental. Checked the guide with `python3 scripts/check-markdown.py`, `python3 Tests/Checks/markdown.py` and `git diff --cached --check`. The owner trials await an identified candidate and the environments above.

## 30 December 2026 · Scope change for manual verification

On `00f10c9` the owner retired reader-created bookmarks. The earlier bookmark-only row and the bookmark clauses of the removal row no longer describe the reader. Use the [current VoiceOver checks](../testing/library-rehearsal.md#check-the-candidate-separately) for automatic passage resume, Library failure, removal, cancellation and lock. Check the original file, saved position and other open windows after each relevant operation. These checks and the remaining hardware, interaction and signing requirements are pending. No human result is inferred from offscreen controls.

## 30 December 2026 · Live VoiceOver deferral

The owner deferred the live VoiceOver rows to [#56](https://github.com/holmgr/unbound/issues/56). Keep this issue open for the remaining hardware, signing, protected behavior, Full Keyboard Access, appearance and participant checks. Verify Library resume, recovery, removal and private lock with the applicable keyboard, native and capture-free checks.
