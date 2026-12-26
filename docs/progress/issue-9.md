# M4 · Confirmed removal of protected library data

26 December 2026 · [Issue 9](https://github.com/holmgr/unbound-pages/issues/9) · Started at `0661ed3`. The owner approved removal of the entire protected library and its Keychain item after a fresh owner challenge, even from a locked window when the original key is missing. This checkpoint covers the application command and recovery. No UI was added.

## Implementation and evidence

- `7a36e6e` gates protected transactions, transfers, sealed warning writes and view leases. The pending-marker test initially reported six failures. Locking the profile root then conflicted with first-open registration in five tests. A stable empty coordination directory resolved that conflict. The 31 focused tests passed.
- `1bd5cc8` scopes the fresh removal prompt and noninteractive Keychain deletion query to the private account. Only success or an absent item counts as deletion. The suite passed 32 tests using synthetic outcomes and in-memory Security attributes.
- `8dad293` resumes cleanup before setup or unlock and at startup. A shared lease spans the credential operation and authorized session so another process cannot reuse an old grant after removal. The 35 tests passed, including a malformed marker, a symbolic link, an active and retired folder coexisting, failed deletion and successful setup with a new key.
- `9e451a6` locks registered private windows, revokes borrowed permits and drains transfers before an exclusive rename. The retired directory is the restart marker. Parent synchronization precedes key deletion and follows removal of that directory. The operation unlinks entries by descriptor and never traverses a symbolic link. The suite passed 39 tests. `0a0b82b` added held scheduled work and failed sealed warnings, bringing the passing total to 41.

## Independent review and retests

- A locked window could approve removal of a replacement library. Initially all three variants failed, with a live directory, a prior removal or neither. `245900e` retains the directory identity across the prompt and rechecks under exclusive access. All 42 tests passed.
- Failed final parent synchronization admitted setup in both the current and relaunched store. `73c4589` requires durable absence of the marker before new credentials and exposes a locked-window status query. All 43 tests passed.
- A stalled serial executor delayed the drain beyond its deadline. A separate regression interrupted a retry halfway through committed cleanup. `e57c2af` bounds the wait independently of the executor, rejects queued stale work and keeps committed cleanup independent of later locks. Both failures were reproduced before the fix. All 45 tests passed afterward.
- An empty directory can be enrolled without changing its inode. Both absent and existing empty directory controls admitted a competing enrollment. `3469005` holds a separate enrollment lock across confirmation and removal. All 46 tests passed. The stable empty `.LibraryCoordination` and `.LibraryEnrollment` directories have no library payloads and keep cooperating processes on the same lock inodes.

## Local verification

Used the full Xcode toolchain, isolated profiles, injected keys and loopback publishers. Run the [protected library removal checks](../../TESTING.md#protected-library-removal) with the following filter. Totals above count Swift tests across the two reporting targets. Private checks made no captures.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryCredentialsTests|DeviceAuthenticatorTests|MacOwnerChallengeTests|RecoveryNoticeTests|ScheduledChecksTests|DirectoryLeaseTests|RevisionLeaseTests|WindowProtectionTests'
python3 scripts/check-markdown.py
git diff --check 0661ed3..3469005
xcrun swift-format lint --strict $(git diff --name-only 0661ed3..3469005 -- '*.swift')
```

The documentation check passed 238 local links. Through `3469005` the focused suite and cumulative whitespace checks passed. Strict lint identified one trailing closure in `DeviceAuthenticatorTests.swift` at line 217. Its correction and retest are assigned to integration. The independent re-review reported all identified review findings addressed. Integrated driver, core, app, sanitizer and sandbox storage results are tracked separately. Live device authentication, provisioned Keychain prompt behavior and actual power loss remain pending. Logical removal does not erase backups or guarantee physical erasure. Unexpected subdirectories currently leave cleanup incomplete, preserving the block on new setup.

## Process interruption and release isolation

26 December 2026 · M4 · Initial driver `cb6c43a`, status assertions `0a623d0`. The [removal protocol](../decisions/002-private-storage.md#removing-the-private-library) covers the protected library and its scoped key, including recovery when that key is already unavailable. The [driver](../../Sources/UnboundDriver/PrivateRemovalRestart.swift) supplies a random in-memory key and persists only a credential-existence marker. It uses no real Keychain item.

- The new driver check first failed because the old command list omitted `private-removal`. With Xcode 27.3 (27C47), `swift build --product unbound-driver -Xswiftc -warnings-as-errors` and `python3 Tests/Driver/contract.py .build/debug/unbound-driver DriverContract.test_private_removal_resumes_after_each_committed_interruption` passed. The focused check passed again after adding status assertions. `swift run unbound-driver run private-removal --json` passed all three steps and `python3 Tests/Driver/contract.py .build/debug/unbound-driver` passed all 24 cases.
- Each writer must terminate by SIGKILL after the rename, after key deletion or after the first unlink with additional entries remaining. Each fresh process checks the pending directory, expected credential state and incomplete status, resumes without the old key, verifies cleanup, then enrolls and unlocks a new empty library. The command accepts no path. Protected caller rejection, deterministic replay and cleanup are checked by the Python contract.
- With disposable copies of the previous ad hoc build, `python3 Tests/Checks/archive.py .build/Unbound.xcarchive/Products/Applications/Unbound.app .build/DerivedData/Build/Products/UITest/Unbound.app ArchiveChecks.test_rejects_resigned_fixture_resources` first accepted all three new fixture names. After `c8f010e` it rejected them all. The initial focused check used the primary checkout's build paths in the driver worktree. See `.build/removal-archive.log`.
- At `ac58d90`, `scripts/render-lab storage` passed lock, staging, renamed, committed and large. These sandboxed trials cover existing transfer interruption and recovery. The three removal-specific process deaths are separate driver checks.

## Integrated verification

26 December 2026 · M4 · Apple M2 Pro, macOS 27.3 (26C62), Xcode 27.3 (27C47). Combined with [Open URL contrast](issue-6.md), the [README](issue-14.md) and [reading position checks](issue-23.md). The reviewer examined the command through `3469005` and the driver through `0a623d0`. After the follow-up fixes the reviewer reported no remaining significant defect in the reviewed cases. The final message failed after that assessment was delivered. The review was read-only. Automated checks were run separately.

- `scripts/verify core` at `1e94f1c` stopped at the trailing closure lint finding in the new test. `8be7bd6` names the factory argument. The full command passed at that revision with 668 Swift tests, 24 driver tests and 27 supporting checks. The output included all ten expected resize measurements. See `.build/batch3-core.log` and `.build/batch3-core-final.log`. At `3959aae`, which also includes verification notes and replay instructions, `python3 scripts/check-markdown.py` passed 254 local links.
- `scripts/verify app` passed the Debug and test builds, three launch checks, 15-second isolated launch, raster build, ad hoc Release archive and nine archive checks. `scripts/render-lab storage` passed all five sandbox trials again. See `.build/batch3-app.log` and `.build/batch3-storage.log`.
- The first `scripts/verify thread` run failed five assertions in [the local file review test](../../Tests/UnboundRenderingTests/LocalReviewTests.swift) at lines 169–174, after deleting and recreating a synthetic file. There was no race diagnostic. `scripts/test-swift --scratch-path .build/sanitizer-thread --sanitize thread --filter LocalReviewTests` passed all seven tests. A second full `scripts/verify thread` on identical code passed all 668 tests. See `.build/batch3-thread.log`, `.build/batch3-local-review.log` and `.build/batch3-thread-control.log`. The first failure remains unexplained. No local review logic, assertion or timeout was changed. If it recurs, distinguish an overlapping presenter check from an unchanged file stamp before changing behavior.
- `scripts/verify ui` on `3959aae` did not complete. The bookmark keyboard test did not find the reader, and the next test exceeded its one-minute allowance on app activation. Core Graphics then reported a locked console session with the display awake. Stopped the blocked run before the full audits. The lock state at the very first failure was not independently observed. No settings or timeouts changed. See `.build/batch3-ui.log`. Repeat the full command with the Mac unlocked and available.
