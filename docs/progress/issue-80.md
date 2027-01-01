# #80 · Isolated library storage

## 1 January 2027 · Mac library · Ordinary setup and recovery

At `7b3cc30` on main base `6ef6e8e`, the [ordinary store](../../Sources/UnboundCore/Storage/ImportedLibrary.swift)
is available to isolated tests and the development driver only. No app entry
point, legacy data, migration, import or live Keychain operation is involved.
The [design review](issue-79.md) permits this work while adoption remains blocked.

- Separate explicit setup from reopening. Bind the catalog to an opaque instance
  marker, coordinate directory writers, and publish by exclusive rename. A
  substituted database with a valid schema initially passed. The identity
  comparison now rejects it. A synthetic legacy sibling survived both restarts.
- Independent review found that a writable open could checkpoint a rejected
  database. The red test observed changed main and WAL bytes. Read-only validation
  now preserves both and rejects schema drift even at the expected version.
  macOS SQLite can retain both WAL sidecars. Account for those exact names and
  reject unknown files, links and ambiguous identity.
- An interruption before schema commit originally stranded setup. Retry empty
  steps or a verified one-page, unpublished WAL database without committed
  schema. The precommit unit case uses rollback on close. The driver kills a
  worker after catalog commit and before directory publication, then verifies
  recovery and a subsequent ordinary reopen in two separate processes.
- The SQLite backup test made the main file alone incompatible and committed
  the correct version only in WAL. Snapshot and restore preserved the original
  identity and source bytes. Reject existing destinations and suspend setup
  after interrupted snapshot installation. This covers the empty ordinary
  catalog only. Never copy a partial library with additional collections.
- Independent recheck at `7b3cc30` found no remaining blockers for this scope.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift --filter ImportedLibraryTests
swift build --product unbound-driver
.build/debug/unbound-driver run library-setup --json
python3 Tests/Driver/contract.py .build/debug/unbound-driver DriverContract.test_imported_setup_survives_two_cold_restarts
scripts/verify app
scripts/test
```

All 11 focused tests and the driver replay passed. The app lane started with
the archive guard change at `83aea41` during development. Build, isolated
launch, ad hoc archive inspection and all ten archive checks passed. This is
packaging evidence only. See ignored `.build/80-app.log`. It does not prove a
signed upgrade or signed Keychain isolation.

Pending work includes protected storage, independent retirement authority,
receipt loss and interruption, signed isolation across builds, recovery of
owned bodies, coordinated backups and pressure testing. Low space was injected
before publication. Keep import disabled pending #72 and #80.

Standard passed at `7b3cc30` including 676 core tests and 27 driver contracts
(ignored `.build/80-standard.log`). Strict Swift formatting passed on changed
files. Rechecked 781 local links, four Markdown checker tests and the cumulative
diff against main. No new release or installation evidence is claimed.

## 2 January 2027 · Mac library · Isolated Private enrollment and removal

At `0d0326a`, [Private setup](../../Sources/UnboundCore/Storage/ImportedPrivate.swift)
binds the encrypted catalog proof to the ordinary instance and enrollment. It reuses
the existing protected record implementation. The [Keychain adapter](../../Sources/UnboundCore/Authorization/ImportedKeychain.swift)
uses distinct, non-synchronizing, generation-specific key accounts and a separate
control item. The system path requires the signed application profile. Tests use
injected item operations and a disposable root. No live credential access, signed
application launch, user data or screenshots.

[Removal](../../Sources/UnboundCore/Storage/ImportedRetirement.swift) pins the
reviewed directory or verified absence. A rename alone permits a fresh authenticated
Keep decision. Only a matching retirement decision permits cold deletion. Fail
closed on ambiguity, unknown contents, outstanding moves or unavailable authority.
The app has no entry point into these operations yet. Active-window revocation
and confirmation UI are still pending.

Independent review found and the focused tests reproduced these problems.

- A different empty library sharing the same item backend could ask to delete the
  first library's key. The local control record now binds the ordinary instance as
  well as the setup ID and phase. A signed profile check alone would miss replacement
  inside the authorized root. No document information is included.
- A removed catalog or replaced receipt during preparation could leave a committed
  decision without the matching files. Revalidate the actual catalog and receipt
  before activation, and recheck the retired contents before commitment.
- Interrupted preparation had no path to retain the library. A fresh authenticated
  Keep now reverses it. A second outstanding review could outlive that decision.
  Reserve one review per instance across the prompt and consume it on use.

Independent recheck at `0d0326a` confirmed the fixes. Focused verification passed
28 tests across four suites, including five enrollment boundaries, six retirement
boundaries, missing and wrong keys, stale control, injected root rejection, a
replaced directory and simultaneous review attempts. Reopens in these tests are
new objects in the same process. They do not prove signed Keychain behavior,
cross-process contention or crash durability.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift --filter 'ImportedRetirementTests|ImportedPrivateTests|ImportedKeychainTests|ImportedLibraryTests'
xcrun swift-format lint --strict $(git diff --name-only c100c7b..0d0326a | grep '\.swift$')
scripts/test
```

Local Standard at `0d0326a` passed including 693 core tests and 27 driver
contracts. See ignored `.build/80-private-standard.log`. Strict formatting,
784 local links, four Markdown checker tests and cumulative whitespace passed.
Keep import disabled. Continue with cross-process interruption trials.

## 2 January 2027 · Mac library · Private cleanup across process death

At `2a09e18` the [library-setup scenario](../testing/driver.md#fresh-library-setup)
also exercises the fresh Private retirement path. The expanded driver contract
first failed against the earlier single-step trace. It then passed on replay.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift build --product unbound-driver
.build/debug/unbound-driver run library-setup --json
python3 Tests/Driver/contract.py .build/debug/unbound-driver DriverContract.test_imported_setup_survives_two_cold_restarts
scripts/verify app
scripts/test
```

The [worker](../../Sources/UnboundDriver/ImportedRetirementRestart.swift) uses an
injected item backend. The synthetic enrollment record and account name survive
outside the library directory. No key bytes are written by the fixture. The
first worker exits by SIGKILL just after commitment or just after removing the
last receipt. The first restart checks the precise remaining key and file state,
finishes cleanup and verifies the ordinary identity. A second process checks
durable absence and repeats cleanup safely. The contract also rejects caller
paths and execution from locked or authorized Private sessions.

These checks exercise actual process boundaries with simulated credentials.
Signed upgrade and hardware Keychain isolation, cross-process confirmation
contention, owned document recovery and paired backups remain pending.

Both verification lanes passed at `2a09e18`. The app lane passed the isolated
launch and all ten archive checks including rejection of the new driver worker
and item fixture. Standard passed with 693 core tests and 27 driver contracts.
Local logs are ignored at `.build/80-private-app.log` and
`.build/80-private-final.log`. Strict formatting, 786 local links, four Markdown
checker tests and the cumulative whitespace check passed.

## 2 January 2027 · Retained files and isolated recovery copies

At `9e4e17f` the [receipt inventory](../../Sources/UnboundCore/Storage/ImportedBody.swift)
checks collection, instance, object identity and staged or installed path.
Recovery verifies the bytes. A missing, corrupt, unowned, linked or foreign
object stops recovery without deleting its peers. The
[fixtures](../../Tests/UnboundCoreTests/ImportedBodyTests.swift) seed independent
copies with identical bytes. This proves retention at the file layer only.
Import, revision selection, display leases and trash remain outside this step.
At `ca5a1a6` confirmed whole-Private removal also handles managed files after
key loss. The previous allowlist stopped on the first PDF.

At `49c24e8` one capture covered both SQLite backups and their files under
the ordinary and Private leases. A privacy assertion caught the ordinary ID
in the protected database during development. A random capture ID and sealed
Private record replaced that representation. Copied Private files stay sealed.
The WAL-only version change, staged ordinary file, encrypted installed file,
missing key authority and mixed generations are covered.

Independent review found that a second writable copy could retire the source
key. Losing both the protected folder and the control item could silently
produce an ordinary-only restore. Both failures reproduced before `2c097d0`.
The capture records required membership and rejects mutation through the
writer, enrollment and retirement paths. Independent recheck cleared both
findings. Recovery ends in a verified read-only copy. Activation as a sole
writable replacement is unimplemented.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ImportedBodyTests|ImportedLibraryTests|ImportedPrivateTests|ImportedRetirementTests'
scripts/test
```

At `2c097d0` all 27 focused tests passed. Local Standard passed with 697
tests and 27 driver contracts (ignored log `.build/80-manifest.log`).

Two additional local probes linked the Debug core with test access. These
are exploratory observations outside the automated suite.

- Create an empty setup directory on a disposable 32 MiB HFS+ image. Fill
  only that mounted image to zero available blocks. Setup returned
  `outOfSpace` without publishing. Remove the filler, retry setup and open
  twice. Both opens matched. The image was detached. This does not cover
  APFS pressure mid-backup.
- Use the driver's fixture enrollment backend in a temporary directory.
  Hold a removal review in one process. A second process got a conflict.
  After the first exited, a third acquired a fresh review. No system
  credential was accessed.

Signed upgrade, real authentication and isolation of provisioned keys across
builds remain unverified. Keep import disabled pending #72 and #80.

## 2 January 2027 · Isolated writable recovery

At `2a1278f` a new test first reproduced a copied live directory accepting a
Private removal review under an independent lock. Bind each live catalog to
the original support directory using its volume UUID, inode, birth time and
store identity. Persist only the digest. A rename of that same directory
passed. Copying its contents into another directory failed closed. This is a
same-device recovery mechanism. It requires the original parent to survive.
A replaced parent or changed filesystem identity needs separate review.
The binding does not establish protection against malicious filesystem edits.

At `1ea49a8` [restore](../../Sources/UnboundCore/Storage/ImportedLibrary.swift)
validates an ordinary or paired backup and publishes a new live generation
only at the vacant original location. Keep existing data untouched. Reject a
missing key, a different parent and a read-only snapshot targeting the live
location. The source remains read-only. Reopen, verify exact PDF bytes and
exercise enrollment or retirement on the restored store.

Independent review found a fixed staging directory blocked retries after
interruption and the final control check missed a lost or replaced key.
All four [regressions](../../Tests/UnboundCoreTests/ImportedBodyTests.swift)
failed before `bff3aa8`. Retry in a separate attempt directory under the same
destination lease. Refuse unknown entries. Keep previous attempts for review,
which can require additional space. Validate the staged protected proof and
inventory again with the current key before publication. Lost or changed keys,
simulated disk exhaustion and cancellation all stopped publication and allowed
a fresh retry after recovery. Independent recheck cleared both findings.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ImportedBodyTests|ImportedLibraryTests|ImportedPrivateTests|ImportedRetirementTests'
scripts/test
```

All 30 focused tests passed. A separate disposable Debug probe
(`.build/recover80.swift` and `.build/recover80.py`, local only) used random
fixture key material supplied to each process by pipe. It captured a synthetic
protected PDF with the SQLite writer still open, displaced the source and
killed a restore worker before publication. A second worker retried and died
by SIGKILL just after publication. Two independent processes each verified
the ordinary writer, protected enrollment and exact PDF bytes. Exit statuses
were 0, −9, −9, 0 and 0. No user profile, real credentials or captures involved.

Local Standard at `bff3aa8` passed 700 tests and 27 driver contracts.
At `02ab6d2` the [two-generation test](../../Tests/UnboundCoreTests/SiblingRemovalTests.swift)
now uses the earlier and imported implementations together. Both directions
of interrupted removal passed alongside the earlier layout rehearsal. Each
generation ran recovery twice in process. The surviving catalog or owned
PDFs remained readable and the other credential backend was unchanged.
This uses injected authentication. The [signed trial](../testing/storage.md#fresh-library-recovery)
requires an isolated provisioned host and a disposable login. Ad hoc builds
cannot verify it. Import remains disabled pending #72 and #80.

Final local Standard at `02ab6d2` passed 701 tests and 27 driver contracts
(ignored log `.build/80-isolation.log`). All 36 focused storage checks in
the guide and all three steps of the Debug `library-setup` replay passed.
Markdown verification covered 795 local links and four checker tests.
