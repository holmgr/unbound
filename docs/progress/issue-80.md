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
