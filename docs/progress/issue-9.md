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
