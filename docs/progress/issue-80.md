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

## 2 January 2027 · Isolated upgrade hosts

The [offline builder](../../Research/Storage/check.py) at `6b3e799` produced
Earlier and Fresh trial apps with the same dedicated identity and distinct
versions. Both compile the current core. Earlier calls its pre-transition
storage implementation. Neither host belongs to the project or package.
These are unprovisioned trial artifacts. No host was launched or installed.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
python3 Research/Storage/check.py
xcrun swift-format lint --strict Research/Storage/*.swift
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ImportedKeychainTests|ImportedRetirementTests'
scripts/verify app
scripts/test
```

- The [profile gate](../../Research/Storage/TrialProfile.swift) at `54e882f`
  requires the disposable trial login and dedicated Apple-signed sandbox
  identity. Synthetic policy tests rejected unexpected accounts, identifiers,
  groups, network access and absent sandbox or signing. The local unprovisioned
  checker failed closed. This does not verify a provisioned process.
- At `ccf3678` an optional observer runs only after the independent removal
  decision. The trial uses it to interrupt Fresh. Earlier interrupts after
  key deletion. Twelve focused tests and Standard passed at that step
  (701 tests and 27 driver contracts).
- Independent review found that an earlier unlock could initialize a blank
  replacement and that asynchronous authentication could outlive the trial
  window. The [hosts](../../Research/Storage/Trial.swift) at `5ae73dd`
  cancel work on disappearance or deactivation and invalidate the outstanding
  Fresh challenge. Earlier checks a matching synthetic record in ordinary
  and protected storage. A replacement catalog with the same key failed the
  continuity check. At `23eba94` actual task cancellation at preparation
  left the control item active and deleted no key. All eight retirement
  tests passed. Independent recheck cleared both findings in source.
- At `b2f7d89` both injected trial resource names passed the previous
  archive filter unexpectedly. The revised check rejected both and accepted
  the clean archive. At `6b3e799` the trial also checks directory and exact
  credential absence after removal. The offline checks rejected a successful
  no-op with a live directory, an existing credential and uncertain access.
  Profile, continuity, cleanup, both host builds and strict formatting passed.

The [signed isolation procedure](../testing/storage.md#fresh-library-recovery)
requires owner provisioning and installation on a disposable login. Real
prompt behavior, interruption, cross-build isolation, signed recovery and
PDF continuity on hardware remain pending. The hosts exercise catalog and
enrollment behavior. The full reader and backup journeys still require
separate verification. No change to import or the #72 and #80 gates.

**Owner decision on 2 January 2027.** Keep both hosts unsigned and finish
offline checks. At `3b305e2` the build now disables the automatic linker
signature. The Mach-O check first rejected the earlier ad hoc output. Both
new builds passed and `codesign -dv` independently reported no signature.
Removed only automatic linker signatures from six scratch host executables
created during these checks and verified their absence. No credentials,
installation, account changes or signed trials were involved.

The app lane at `b2f7d89` passed the isolated UITest launch, raster build,
ad hoc reader archive inspection and all ten archive checks. Standard at
`6b3e799` passed 702 tests and 27 driver contracts. Local logs are ignored
at `.build/80-trial-app.log` and `.build/80-trial-standard.log`. After the
builder-only change, all three trial checkers, both unsigned builds, 44
focused tests including LibraryPositionTests, all three driver replay steps
and strict trial formatting passed. Recompiled the local disk-pressure,
competing-review and interrupted restore probes against the latest core.
All repeated their earlier outcomes, including the two cold reopens.

## 2 January 2027 · Final restore validation

At `afba2ba`, the destination checks the bytes of both collections after
the restore interruption point. Previously, truncating a staged PDF there
allowed a corrupt library to occupy the live name. Both ordinary and
protected cases failed at the expected corruption and vacant-home
assertions before the change. The copy step still checks catalog ownership.
Moving the destination byte read to final validation avoids an extra full
read of every PDF.

The 37 focused checks in the fresh library recovery guide passed with
warnings as errors. In `recoverOnlyToVacantOriginalHome` each damaged
attempt now fails with corruption, leaves the live library absent and
allows a retry from the intact backup. Both subsequent opens verified
the original bytes. The local process probe described above was relinked
against the changed Debug core. Setup, two interrupted workers and two
cold opens again returned 0, −9, −9, 0 and 0.

`python3 Research/Storage/check.py` passed the three offline checks and
verified both hosts were unsigned. Neither host was launched. The signed
upgrade and human study remain outstanding. Import stays disabled.

The first `scripts/test` reported issues in `ForgetWindowTests.swift`
at the cancellation assertion on line 136 and test declaration on line 81.
The existing local-file removal path does not use ImportedLibrary.
`scripts/test-swift -Xswiftc -warnings-as-errors --filter forgetWindowBlocksEditsOnlyForTheReviewedFileUntilCancellationRollsBack`
passed in isolation. Repeating Standard without concurrent trial builds
passed 702 tests and 27 driver contracts on unchanged code. Cause unknown.
The ignored logs are `.build/80-stage-standard.log` and
`.build/80-stage-retry.log`. Strict formatting of both changed Swift files,
Markdown verification and cumulative whitespace checks passed.

## 2 January 2027 · Cancellation timing follow-up

In the existing window test, the writer resumes after at most four seconds.
A temporary 4.2 second suspension after the independent page load and before
cancellation reproduced both reported failures in isolation. The transaction
can pass its final cancellation check and commit during that delay. The
first Standard run did not measure timing, so this is a demonstrated failure
mode only.

At `208df83` the test requests cancellation as soon as the writer reports
the precommit checkpoint and keeps the writer paused through the window
assertions. Early exits also request cancellation before signaling the writer.
The same delayed probe passed after moving cancellation. Removed the probe
delay. No production changes or longer deadlines. The test still checks
blocked owner and peer edits, independent navigation, rollback, observation
and a successful subsequent edit.

`scripts/test-swift -Xswiftc -warnings-as-errors --filter 'forgetWindow|forgetLocal'`
passed eight tests. Strict Swift formatting passed.
Local `scripts/test` passed 702 tests and 27 driver contracts at this
revision. The ignored log is `.build/80-cancel-standard.log`.
