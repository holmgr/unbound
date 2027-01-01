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
