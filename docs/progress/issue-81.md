# Issue 81 · Isolated ordinary file import

## 2 January 2027 · Local proof

The owner moved participant validation to #63 and signed storage isolation
and recovery to #135. GitHub issue bodies #62–65, #72, #80, #81 and #135
reflect the split where applicable. Native blocker readback showed #81
clear, #72 blocking #63 and #80 blocking #135. The [decision](issue-62.md)
allows development with disposable profiles. It does not activate the new
store in the installed reader.

- `768e182` updates the project gates. This branch builds on the unmerged
  isolated #80 implementation at `a0faa78`.
- `767c324` adds [file import](../../Sources/UnboundCore/Storage/FileImport.swift).
  Reuse the coordinated bounded source read, release its grant, validate
  the PDF and retain only an immutable selection and a retry token. A new
  intent gets its own document. Open Existing requires a verified ordinary
  copy with matching bytes. The app can present the guidance to keep
  separate originals alongside intake when #135 switches handlers.
- Under the existing writer lease a durable staged row reserves an opaque
  object before writing. It can survive a missing file, partial write or
  completed rename. Only the matching retry can replace this attempt.
  A single SQLite update commits ownership, initial revision and outcome.
  Reopen and verify the bytes before acknowledging. Unfinished attempts
  retain their evidence until retry. No automatic eviction or sweeping.
- `9ddf6ba` adds the [restart scenario](../testing/driver.md#isolated-file-import).
  Three disposable workers die after installation, after commit or after
  acknowledgment and original removal. Two fresh processes per case verify
  the same saved document and exact PDF bytes without a publisher.
- `2b96e8d` fixes a retry after original removal. A regression failed when
  reselecting the absent file before checking the saved result. It passed
  after reconciling first and showed no new grant acquisition. Concurrent
  calls on the same actor returned one revision. Conflicting tokens and
  another library instance were rejected.

### Verification

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'FileImportTests|ImportedBodyTests|ImportedLibraryTests|ImportedPrivateTests|ImportedRetirementTests|ImportedKeychainTests|importedAndEarlierStoresRecoverRemovalIndependently'
swift run unbound-driver run file-import --json
python3 Tests/Driver/contract.py .build/debug/unbound-driver DriverContract.test_isolated_file_import
scripts/test
```

41 focused tests, all three replay steps and the focused driver contract
passed. The [tests](../../Tests/UnboundCoreTests/FileImportTests.swift)
cover source replacement after selection, malformed input, cancellation,
a simulated out-of-space write after a frame, revocation after install,
a lost reply and damage to an owned copy. An early assertion incorrectly
expected duplicate lookup to fail with a second intact copy present.
The corrected test verifies the surviving revision independently and
checks lookup failure after damaging both disposable copies.

Only the isolated core and driver use this operation. No production UI,
real user PDF, network, signing or installation was involved. Physical
disk exhaustion during import, live picker integration and signed
recovery are separate from these injected and synthetic checks.

Local Standard passed at `2b96e8d` with 706 tests and 28 driver contracts
(`.build/81-standard.log`, ignored). Markdown verification passed with 807
links and four checker tests. The cumulative diff against the local #80
base passed whitespace checks. No hosted CI or production activation.

## 2 January 2027 · Pre-merge review

Independent review of `6ef6e8e..2ac8634` found two issues. A failed
save left an open request pending and blocked restoration. Duplicate
lookup considered only one matching catalog row, so a damaged copy
could hide an intact one. Both focused regressions failed before their
respective fixes. At `1e6e8d8` only the still-current ticket is cancelled.
At `28bdbb2` lookup checks matching ordinary copies in stable order,
continues on corrupt bytes and still propagates authorization and
cancellation errors. Both damage orders and the all-damaged case passed.
All five FileImportTests passed with warnings as errors.

The archive integration test failed on injected ImportRestart and
file-import.json resources. After `e334fe1` all ten checks passed against
the existing archive. A separate independent recheck of all three fixes
found no actionable blockers.

The full `scripts/verify app` run on `28bdbb2` passed, including the freshly
built reader archive and all ten integration checks. Storage trial apps
remain unsigned. Local log at `.build/81-app.log`.
