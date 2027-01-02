# Storage and authentication

Catalog upgrade checks below exercise the current implementation. The [fresh library](../library-first-plan.md#start-with-a-fresh-library) requires isolation from pre-transition stores and keys. No migration. Keep the authentication, interruption and removal trials for the new store.

Run commands from the repository root after [bootstrap](../../TESTING.md#bootstrap). Follow the [rules for sensitive runs](../../TESTING.md#sensitive-test-runs-and-https).

## Fresh library recovery

Run the [isolated store checks](../progress/issue-80.md) before the signed trial.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ImportedLibraryTests|ImportedBodyTests|ImportedPrivateTests|ImportedRetirementTests|ImportedKeychainTests|importedAndEarlierStoresRecoverRemovalIndependently'
swift run unbound-driver run library-setup --json
```

The tests use temporary directories and injected credentials. The driver
kills workers during setup and Private removal. The fresh store has no
production import or restore interface. A backup can be validated independently
but writable recovery requires its original support directory, an absent live
library and, for a paired backup, the matching active enrollment and key.
Preserve incomplete attempts. Never remove a library to run a restore check.

### Offline trial builds for #80

Build the two [research hosts](../../Research/Storage/Trial.swift) from the
repository root with `python3 Research/Storage/check.py`. This compiles both
configurations and runs the isolated profile, cleanup and catalog replacement checks.
Only the checks run. The owner chose unsigned builds and offline checks on
2 January 2027. The builder suppresses automatic linker signing and checks
both host executables for the absence of a code signature. Leave both apps
unsigned and unlaunched. This does not clear the signed upgrade gate.

### Deferred signed isolation trial

Use the following procedure only if the owner resumes the signed trial.
Never launch either app on a personal login.

The owner handles signing and installation. Use a disposable Standard login
named `unboundtrial`. Provision both apps with the same dedicated development
identity for `com.holmgr.Unbound.StorageTrial`. Include the authorized profile
at `Contents/embedded.provisionprofile` before signing. Require App Sandbox,
the exact prefixed application identifier and that identifier alone in
`keychain-access-groups`. Omit both network entitlements. Verify signatures,
entitlements and profile independently before installation. The
[preflight](../../Research/Storage/TrialProfile.swift) refuses other accounts,
unsigned identities and unexpected groups. Do not broaden an existing
reader profile or use its container.

Use the Earlier and Fresh variants of Unbound Storage Trial in turn.
Install only one at a time under the same name and location. Quit between
runs. Use Set Up once on each clean generation and Verify Unlock on subsequent
launches. Earlier matches a disposable ordinary token with a protected record.
Fresh checks its ordinary identity and protected enrollment proof. Only
opaque window handles enter scene storage. Test cancellation, closing the
window and deactivation during prompts before removing any fixture.

Choose Interrupt Removal and confirm only for the trial generation under
test. Expect exit 80 after key deletion in Earlier or after the retirement
decision in Fresh. Verify the peer first, then return to the interrupted
variant and run Resume Cleanup on each of two launches. Require the directory
to be absent and the silent query to return definitive absence for the
earlier key or the fresh control item. A successful no-op with a live store
must fail this check. The fresh store verifies key absence before clearing
its control item. The host does not enumerate Keychain items or request key
data during this check. Use Remove Private for an uninterrupted control.

These hosts exercise storage and authorization only. They cannot establish
the installed reader's document behavior, actual PDF restoration, missing-key
or stale-receipt handling on hardware. Track those independently against the
following acceptance checks. Use only disposable profiles. Keep captures
and network access disabled.

1. On a clean installation exercise each generation in its own disposable
   profile. Confirm the [expected identifiers](../imported-documents.md#isolate-both-builds).
   Test password fallback, cancellation and offline relaunch.
2. On another clean profile populate the earlier store, including a protected
   fixture and restoration handle. Upgrade in place. Require an empty new
   Library, no previous window restored, no grant or URL resolution and no
   earlier key access. Set up Private and confirm it survives two cold launches.
3. Interrupt confirmed Private removal after commitment in one generation.
   Launch the other first. Check that its Private fixture still unlocks and
   its ordinary bytes match. Return to the removing build twice. Require
   cleanup of only its own enrollment without a second prompt. Repeat in
   the opposite direction with a fresh pair. Include missing-key recovery
   and a stale receipt for an active enrollment.
4. Capture both collections with committed WAL data. In the disposable
   profile only, preserve the original root separately. Reject a mixed
   capture, a different parent and a missing key. Interrupt before
   publication and retry. After two cold launches verify the restored
   bytes, writable ownership and continued refusal of writes by the backup.

Record only build revisions, OS version, verified capability outcomes, prompt
counts and pass or fail by step. Stop on uncertainty. Do not retain paths,
identifiers, document content, credentials, screenshots or raw logs.

## Catalog upgrades

Run `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'CatalogMigrationTests|CatalogDatabaseTests|RecoveryTests|LibraryCredentialsTests|SealedWarningTests|WindowProgressTests|OfflineLibraryTests|CatalogPressureTests'`. Seed pre-bookmark rows in both scopes and set the scratch catalog version to one. The schema and sealed record formats are shared. Require the exact prior payloads, local access, independent recovery warning and offline passage after opening on version two. Interrupt before commit, check version one and retry. A wrong key, malformed row, mismatched protection scope or future catalog must fail closed. Keep installed upgrades between actual signed builds as a separate check.

## Sandboxed storage interruption

Run `scripts/render-lab storage` locally. A parent generates a fresh opaque directory ID, marker and ephemeral 256-bit key for each case. Children receive them through pipes. They use the development-only injected key, the same library store as the app and generated input chunks. No server, personal profile, credentials on disk, screenshots or result bundle. The command checks mid-write revocation, SIGKILL after the completed stage, after rename and after the pinned pointer commit, followed by isolated process recovery. It also writes and reopens the 100 MiB illustrated atlas. After each trial a final child removes only its disposable UUID directory under the lab container. Keep real network interruption and device authentication as separate gates.

## Device authentication

Run `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'MacOwnerChallengeTests|DeviceAuthenticatorTests|LibraryCredentialsTests'`. These tests use injected outcomes, temporary directories and in-memory Security attributes. Calls that reach the native adapter must fail before any prompt or item operation. Use a different, noncapturing lane for real authentication.

Run `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'privateOpening|privateReader|privateGate|privateWindows|privateLifecycle|privateFind'` for [private scenes](../storage-trial.md#private-window-lifecycle). Use only in-memory assertions. Check the synthetic marker while unlocked, then absence from both the window and view hierarchies. Exercise the native editor, undo, minimum-size disclosures, cancellation, focus, repeated lock, independent windows, unauthorized selection, and a fresh host restoring the saved Original page. These tests use injected authorization and notification centers. They cannot establish real VoiceOver output, physical screen coverage or system prompt behavior.

In the Ordinary plan, `LinkEntryTests/testAddressCommandsAreAvailableFromWelcome` checks File menu availability and opens the ordinary panel. Never automate a private scene using a capturing runner. On the test Mac, use ⇧⌘N, File → Open in Private Window… and File → Open URL in Private Window…. Require a successful unlock before the file panel or blank address field appears. Try each with an ordinary window active. Confirm no address or clipboard contents pass through the command. Lock during entry, unlock and check for an empty field on a fresh request. Keep a second private window beside it. Test ⇧⌘L, minimization, five minutes of inactivity in just one window, opening and cancelling a sheet, switching spaces, closing a window and quitting with a save in flight. Inspect the menu, title, first visible frame, search, undo and VoiceOver focus on Unlock after each return. No capture, recording or exported accessibility tree.

On a dedicated Mac test account, use a provisioned, sandboxed development app with an isolated bundle identifier. Verify its app identifier and Keychain group before use. Enroll through the private window only after reading the explanation. Try Touch ID, Use Password, Cancel, simultaneous windows, a change of active app during the prompt, screen lock and sleep. Verify a new prompt and the same synthetic marker after an offline restart. Fail if cancellation exposes an item, setup requires a second prompt, a missing key replaces existing material, or deactivation leaves a private session usable. Inspect app-owned files as in the protected renderer trial. Keep only a sanitized outcome and prompt count. Repeat on the signed release candidate in a clean test account. Never change device credentials to run a test.

## Protected library removal

Run the following checks on temporary profiles with injected key operations. Keep private windows out of recording runners.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryCredentialsTests|DeviceAuthenticatorTests|MacOwnerChallengeTests|RecoveryNoticeTests|ScheduledChecksTests|DirectoryLeaseTests|RevisionLeaseTests|WindowProtectionTests'
```

[Decision 002](../decisions/002-private-storage.md) applies to the whole protected library. Require a separate confirmation and fresh owner challenge, including from a locked window that has lost its key. Exercise two windows, an active transfer, a held scheduled check and a pending warning. Cancel during authentication and during the bounded drain. Competing registration or a changed library during the prompt must never lead to deletion of a replacement key. Require unchanged ordinary data and source PDFs. A linked or ambiguous removal directory must fail closed.

After the rename, verify missing-key recovery, a failed key deletion, a failed final parent sync and a new setup on relaunch. Check `privateRemovalStatus()` from a locked window without a prompt. Incomplete cleanup must prevent enrollment. Confirm that a subsequent recovery cannot delete a newly enrolled key. The checks inspect logical removal only. They cannot establish physical erasure, deletion of backups or prompt behavior on real hardware.

The production adapter must be checked separately in a provisioned, isolated development account with a disposable bundle identity. Verify the noninteractive deletion behavior, password fallback and no additional prompts on cold recovery. Never exercise removal in a personal profile or against a production Keychain identity.
