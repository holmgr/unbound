# Development driver

This inventory covers implemented commands. Add [library-first scenarios](../decisions/004-headless-testing.md#library-first-coverage) with each feature. Earlier opening and cache scenarios cannot establish the new release journeys.

Run commands from the repository root after [bootstrap](../../TESTING.md#bootstrap). Follow the [rules for sensitive runs](../../TESTING.md#sensitive-test-runs-and-https).

## Scenario commands

`scripts/test` runs the full Debug contract using `python3 Tests/Driver/contract.py .build/debug/unbound-driver --complete`. Every discovered case must finish successfully without skips. Only the count or a fixed failure message reaches CI. The required discovery case matches the declared scenarios to the JSON fixtures, runs each once and checks the locked trace. Use the commands below for exploration. Full Debug and optimized driver contracts run during [full verification](../../TESTING.md#ci-lanes).

The contract checks each generated profile after the driver exits, including a scenario that fails an assertion. Foundation can choose a different temporary directory on macOS. A separate inherited pipe reports only the generated basename and the parent device and inode. The contract checks that one entry under a recognized temporary parent without listing the system directory. Missing evidence, an unexpected observation for invalid input or a surviving entry fails the check. The observation never changes the profile location, cleanup target or JSON output.

```sh
swift run unbound-driver list --json
swift run unbound-driver schema --json
swift run unbound-driver run reader-smoke --json
swift run unbound-driver run private-lock --json
swift run unbound-driver run passage-history --json
swift run unbound-driver run passage-resume --json
swift run unbound-driver run local-restart --json
swift run unbound-driver run cold-restart --json
swift run unbound-driver run private-removal --json
swift run unbound-driver run lease-restart --json
swift run unbound-driver run policy-restart --json
swift run unbound-driver run offline-version --json
swift run unbound-driver run linked-refresh --json
swift run unbound-driver run linked-online --json
swift run unbound-driver run linked-storage --json
swift run unbound-driver run linked-schedule --json
swift run unbound-driver run - --seed 1 --json < Sources/UnboundDriver/Scenarios/private-lock.json
swift build && python3 Tests/Driver/contract.py .build/debug/unbound-driver
```

[Version 1](../decisions/004-headless-testing.md) accepts an allowlisted scenario or JSON from standard input. Commands complete in order. The [reader-smoke scenario](../../Sources/UnboundDriver/Scenarios/reader-smoke.json) verifies an actual [synthetic PDF](../fixtures.md) passage through Dark, type size and Original round trips. The `findPassage` and `findAbsent` commands search only for fixed test phrases. The first visits the exact match, the second checks the clean-miss Find status without changing position. No query text enters the trace, schema or replay. Optional `expect` fields check error, mode, appearance, pointSize, atPassage and offlineReady without logging document content. The private-lock scenario uses a driver-only scripted authenticator for cancellation, retry and revocation. Real device authentication needs hardware. Waits inspect the current window state and advance virtual time to the deadline on a miss. See `schema` for the supported fields and limits. Results use one-based step numbers. Exit 0 means success, 1 means an assertion or wait failed and 2 means invocation, profile or validation failure before a useful run. Replays contain only validated scenario values. No input paths, user content or public network access.

## Private sessions

The [private-lock scenario](../../Sources/UnboundDriver/Scenarios/private-lock.json) also exercises `{"command":"advance","milliseconds":299999}` (1 through 86,400,000), `activity`, `deactivate` and `activate`. Advance moves the fixture’s monotonic clock. Activity extends only a still-valid grant. A wait checks immediately and again at its virtual deadline. Deactivation revokes private access. Reactivation never unlocks. `python3 Tests/Driver/contract.py .build/debug/unbound-driver -k private_idle` checks the last millisecond, invalid intervals, replay and the unaffected ordinary window.

Run `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'privateLifecycle|DeviceAuthenticatorTests|LibraryCredentialsTests|MacOwnerChallengeTests'` for independent idle deadlines, interrupted setup, cancellation, stale replies, grant checks while the timer is delayed, cover before surface cleanup and disposal. All prompts here are injected. Verify the signed app separately without any screenshot or recording.

## Reading and automatic resume

`visitChapter` resolves the second observation in the reference manual through the same window-bound table of contents used by the app. It requires the exact source line and omits titles from the trace. Exercise it in reader-smoke and verify locked denial in private-lock. Run `scripts/test-swift -Xswiftc -warnings-as-errors --filter documentContents` for direct and nested PDF destinations, rejection of external actions, a bounded 2,049-entry fixture, cancellation, stale destinations and heading detection when there is no usable outline.

`prepareReader` in reader-smoke and private-lock checks the visible page, monotonically expanding adjacent ranges, a maximum of seven pages and the unchanged source anchor. A locked replay must return `locked` without the text or a page range in the trace.

The [passage-resume scenario](../../Sources/UnboundDriver/Scenarios/passage-resume.json) starts with `recoverPassage`. A child selects a passage within a page, flushes automatic progress and stops by SIGKILL. A second process checks the remembered permission, exact location and original bytes. Test inserted, duplicated and missing passages, require a choice for ambiguous text and recover the original edition in the parent. The linked steps defer an update, accept it and roll back. After each decision, check offline restoration, revision bytes, passage, mode and type size.

The driver no longer accepts `recoverBookmarks`, `addBookmark`, `visitBookmark`, `removeBookmark` or `hasBookmark`. Keep old catalog rows readable. Run `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'WindowProgressTests|LinkRemovalTests|PolicyRevocationTests|CatalogMigrationTests|PersonalBookmarkTests'` to check progress and compatibility. Exercise private lock, publisher restrictions, download removal and forgetting separately.

## Restart and interruption recovery

The [local-restart scenario](../../Sources/UnboundDriver/Scenarios/local-restart.json) runs `recoverLocal` in an isolated ordinary profile. A child generates the manual, explicitly remembers its security bookmark, sets page two, size and mode as focused input, passively records page three for this window, and exits by SIGKILL. A fresh process and the parent independently look up an opaque window ID and require the third page. Each also resolves the bookmark in a new window, checks the original passage on page two and verifies the source bytes. Switch to Reader and require the same passage in the first prepared region. The command accepts no path. A file on disk does not count as a pinned offline copy. A real sandboxed launch remains a separate check.

A second ordinary catalog in the same profile exercises Locate after a replacement. The saved window can recover its exact older PDF, reading mode, appearance and passage from a separate copy. A fresh window must still open the newer Library edition from the remembered location. The first restart rejects the wrong window, opening intent and bytes, then saves another page in the older edition. The next restart verifies both positions and both original files. The expected pair of revision identifiers lives only in the disposable fixture.

The [cold-restart scenario](../../Sources/UnboundDriver/Scenarios/cold-restart.json) runs recoverCommit, recoverStage and recoverRename. Each operation starts a writer in the disposable ordinary profile. It dies by SIGKILL after the pinned pointer and position have committed, after sealing another body, or after exclusive rename. A separate child with no transport checks the expected recovery counts, exact PDF bytes, offline eligibility, pin, revision, Original mode and exact passage. The scenario then opens the recovered reading in the parent and checks state. Each child has an eight-second wall limit separate from virtual time. A child failure reports restartFailed. Protected authentication is never involved. Signed installed app restart remains a separate check.

The [private-removal scenario](../../Sources/UnboundDriver/Scenarios/private-removal.json) runs `recoverPrivateRename`, `recoverPrivateKeyDeletion` and `recoverPrivateCleanup`. An ordinary driver session starts a protected fixture in a disposable child. It must die by SIGKILL after the rename, after key deletion or after the first file deletion respectively. Each fresh process verifies the pending state, completes removal without the old key, enrolls again and reopens an empty library. The injected credential leaves only an existence marker across launches. No command accepts a destination or uses the Mac Keychain.

The [lease-restart scenario](../../Sources/UnboundDriver/Scenarios/lease-restart.json) runs `recoverLease`. Keep a pinned manual open during a second process’s recovery. Both Remove Download and Forget Link must report an active view. The child opens the same bytes at the saved passage and dies by SIGKILL. Close the parent reader normally. A third process must be able to remove the download, verify the detached manual-only link, then forget it. The original process verifies an empty inventory. No transport, custom paths or protected profiles are accepted.

The [offline-version scenario](../../Sources/UnboundDriver/Scenarios/offline-version.json) runs `recoverOfflineVersion`. An ordinary writer accepts two versions in each of two isolated catalogs. The third response is online only (`no-store`) in one and requires validation (`no-cache`) in the other. The writer defers the second update and dies by SIGKILL. After expiry, a second process refuses the default, checks the saved Later choice with the same window ID and explicitly chooses the previous offline version in both catalogs. The parent opens each new default, compares the original bytes and confirms the publisher update is still pending under the correct policy. It restores the deferring window after rollback and checks that Later still applies only there. Only the writer has a fixture publisher.

The [policy-restart scenario](../../Sources/UnboundDriver/Scenarios/policy-restart.json) starts ordinary writers with a pinned manual, a saved passage and a positive check for its quote in the catalog. The recoverCheck command confirms a live reservation and stops the writer before its conditional request. A fresh process with no transport must see an interrupted check, reopen the exact pinned PDF at the saved passage and find the next check due at 300 seconds but not at 299.

For the remaining three commands a local fixture withdraws storage permission. The recoverJournal command kills the writer after the withdrawal reaches the separate policy record and before SQLite commits. The recoverWithdrawal command kills the writer at SQLite commit on a 304. Both must block a new view even before cleanup. The inspector counts the policy files and bodies before opening SQLite. Child writers cannot advance past a self-sent signal while waiting for the kernel to deliver it. The recoverPurge command kills it after unlink on an identical 200 response. Separate offline children check the expected orphan counts, confirm the absence of the quote and PDF in regular files and verify that an attempted open is denied. These commands exercise independent profiles and leave the parent window unchanged.

## Linked documents and updates

Use `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'FirstLinkViewTests|OnlineOpeningTests|ValidatedViewTests'` to exercise a new link before first publication. Try the downloaded request under a different grant, replay after a page change, lock, reauthenticate and repeat. Check public, no-cache and no-store responses. Between installation and first paint have the fixture return a 304 with no-store. Preserve the previous view and reject the late result.

Run `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LinkDraftTests|PublisherURLTests|ApprovedLinkTests|ReaderLinkTests'`. Exercise invalid syntax, private addresses, embedded credentials and very long input. A draft can show the host before consent using local parsing alone. Lock and reauthenticate with retained controls. Their text and host must be gone and the original approval must be unusable. Stop a transfer after its first byte by cancellation and by locking. Check progress, retained reading on failure, retry, an online-only response and passive window restoration without another request.

Run `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PublisherIdentityTests|LinkedDestinationTests|WindowDestinationTests|WindowProgressTests|RecoveryNoticeTests'`. Check that a repeated address ignores only its fragment and scheme or host case, preserves query identity and never matches a redirect target by itself. Race two stores adding the same source. Only one document and its original consent may survive. Register two scenes without moving, navigate in a third, then restart. The two scenes must keep their own initial locations while a fresh window follows the deliberate navigation. A connection-required destination must still validate on every reuse. A raw session inspection does not opt a window into restoration.

The [linked-refresh scenario](../../Sources/UnboundDriver/Scenarios/linked-refresh.json) uses the application’s URLSession path with scripted loopback HTTP responses and an injected outage. It opens, pins, saves the passage, validates with a 304, reopens offline, observes Checking during a held transfer, cancels it, defers and accepts an insertion, rechecks and rolls back. While the reservation is live, an authorized observer sees `checking`. Cancellation leaves `interrupted`. Assert edition, check, pinned and update fields only while authorized. A locked step can report denial without emitting these fields. The linkManual command submits the same approved entry as the reader. A repeated linkManual must reuse the eligible copy with no request and keep its existing update preference, pin and deferred choice. The reopenLink command uses a new store with the same window and no transport. Use cold-restart for separate processes.

The [linked-online scenario](../../Sources/UnboundDriver/Scenarios/linked-online.json) uses `checkOnline` to receive a changed no-store response. After Later and a cold store reopen, `openOnline` requests a different, marked PDF unconditionally. Verify the fresh bytes in the temporary view and scan the isolated profile for the marker. Pin and save must both fail there. Reopen the old offline copy at its pinned passage. Check both commands after lock and reject arbitrary URL arguments.

When `checkOnline` returns the bytes already accepted through `viewUpdate`, the publisher withdraws offline access to that edition. Expect `offlineReady: false`, `update: none` and an `empty` error from `later`. An explicit `openOnline` remains possible. Rolling back to an eligible copy restores offline access without inventing an update. The driver contract exercises both ordinary and protected libraries.

The [linked-storage scenario](../../Sources/UnboundDriver/Scenarios/linked-storage.json) applies `limitToUsage` in the disposable library and tries a changed response with `checkOverLimit`. Expect `check: downloadLimit` with the old pin, passage and download intact. Reopen offline. Use `standardLimit` to restore the default before explicitly retrying and viewing the update. The trace and assertions expose only a count (`downloads`, 0–256) and `atLimit` for space usage while showing a linked copy. Lock and online-only reading omit both fields.

The [linked-schedule scenario](../../Sources/UnboundDriver/Scenarios/linked-schedule.json) shares the virtual clock used for window deadlines. Use `manualUpdates` or `automaticUpdates` to change consent for the displayed link. Use `advance` to move time and `runSchedule` to ask the app whether to send a conditional request to the loopback publisher. Check `automaticUpdates` and `checkDue` under the same authorization as other link observations. This journey covers an opt-out across reopen, a full day, a failed check, both sides of the five-minute retry threshold and a deferred update.

## Fresh library setup

The [library-setup scenario](../../Sources/UnboundDriver/Scenarios/library-setup.json)
runs `recoverLibrarySetup`. Kill a disposable worker after preparing the ordinary
catalog but before publishing its directory. Two new processes must recover and
reopen the same store identity while preserving a synthetic earlier library.
No import, real Keychain, custom path or transport is available in this scenario.

The same scenario runs `recoverImportedCommit` and `recoverImportedReceipt`.
Terminate the disposable worker after the independent removal decision or
after removing the last receipt. In each case two new processes must preserve
the same ordinary library and finish only the committed Private cleanup.
The injected item store retains a synthetic control record and key account
name outside the library. Key bytes exist only in the initial worker. This
tests process death and restart without live Keychain or hardware prompts.

## Isolated file import

Run `swift run unbound-driver run file-import --json` on a disposable profile.
The [scenario](../../Sources/UnboundDriver/Scenarios/file-import.json) accepts
no paths or URLs. It uses the same ordinary import and Reader commands as the
isolated core. The parent stays empty. Each worker verifies the generated
PDF against the bytes read from the saved revision.

- `importInterrupted` kills the writer after installation, before ownership
  commits. A new process verifies no committed outcome and retries the same
  request against the original snapshot.
- `importCommitted` kills it after commit but before the reply. Recover the
  saved outcome without a second import.
- `importOffline` opens a successful import and removes the disposable
  original before killing the worker.

Each case launches two inspection processes. Both must end with the
original absent and the same document readable offline. Protected sessions
cannot invoke these commands. This does not switch the app’s file handlers.
