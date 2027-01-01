# #79 · Independent storage review

## 1 January 2027 · G1 · Revise

**Keep #80 blocked.** An independent reviewer examined the [proposal](../imported-documents.md),
#75 at `c2e36e9`, #78 at `d11d0b4`, the existing removal and recovery code and the
local #74 research branch at `993c911`. The review was read-only. The integration
owner ran the checks below. This is a review decision while #74 remains open.
No production format, key implementation or authorization change is approved.

### Objections and responses

1. **Removal can bypass the catalog.** Startup [cleanup](../../Sources/UnboundCore/Storage/PrivateLibraryRemoval.swift)
   can delete a key before opening SQLite. A new schema alone leaves that path intact.
   A new directory alone still shares the key. Retain the sibling root and distinct
   Keychain service together. Also require proof of the setup generation for cold
   cleanup. A retired directory recovered from backup must never delete a replacement
   key. Stop on ambiguity. Preserve locked removal with explicit unknown-loss warning,
   fresh owner authentication and exact targeting for unavailable-key and key-only cases.
2. **An authorized lookup can become stale.** Keep independent imports, operation-scoped
   retries, revision-specific rollback and deletion generations. The #75 tests cover these
   in synthetic examples. #78 corrected delayed navigation order in `5c047ab`.
   [Restoration](../../Sources/UnboundCore/Storage/LibraryRestoration.swift) checks an
   authorized result. Production must pin the verified revision and recheck the store
   instance and ownership generation through display and save. Test a move, removal,
   restore and store replacement while a peer prepares a PDF. No stale publication.
3. **Two independent snapshots can miss the only copy.** Exclude backup and whole-Private
   removal while a move is unresolved. Reconcile ownership first. Keep the prior
   ordinary exposure explanation, protection from the first destination write, one-use
   consent before ordinary disclosure and authenticated private trash. Neither the old
   cache sweep nor an automatic trash purge is safe for owned copies. Prove both #105
   directions with previous and deferred editions, anchors, stale peers, cleanup and
   interrupted ownership changes. Inspect synthetic staging, journals and restored
   backups. Preserve the source until the destination is verifiable.
4. **Exact bytes do not prove destination identity.** Direct publication left partial
   files. A directory substitution received an exact copy. A reader of an unlinked
   stage could still see plaintext. Reject both direct and staged approaches for now.
   Retain the owned PDF and explain uncertain disclosure. The ad hoc host verifies
   entitlement contents and uses a synthetic always-current callback. It cannot
   establish runtime grants or private authorization.

### Evidence and remaining gates

At `d10c06b` on top of `3343a09`, the new [sibling rehearsal](../../Tests/UnboundCoreTests/SiblingRemovalTests.swift)
used temporary roots and injected challenges. Each direction simulated an unavailable
key, interrupted deletion and two fresh store objects. The target finished removal,
the peer catalog remained byte-identical and usable, and both ordinary markers survived.
The peer challenge received no deletion. These are in-process runs of existing cleanup.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift --filter 'siblingRemoval|ImportedManualTests|aLostKeyCannot|privateRemovalNeverCommits|privateRemovalRejectsAReplacement|committedPrivateRemovalFinishes|keySetupRequires|pendingPrivateRemoval'
xcrun swift-format lint --strict Tests/UnboundCoreTests/SiblingRemovalTests.swift
```

All 13 selected tests and lint passed. Coverage includes first protected frames, late
lock, stale consent, lost keys, enrollment and restart simulations. In the separate
#74 checkout at `993c911`, ran `python3 -B Research/Export/host.py` and
`python3 -B Research/Export/check.py` with the same developer directory. Both host
signature checks passed without launch. The matrix reproduced all three limits above.
No personal profiles, private captures, real credentials or installed apps were used.

Before reconsidering, repeat on disposable signed builds with distinct Keychain identities,
interrupted enrollment, restored stale markers and two fresh processes per interruption.
Verify both builds' cleanup independently. Complete #74 with real file-only grants,
Replace, directory swaps, scope expiry, provider staging, low disk, hardware lock and
recovery after disclosure. Recheck the revised proposal independently with those results.
Leave sync and replicas outside this review.

Local `scripts/test` passed at `d10c06b` with 662 core tests and 26 driver contracts.
After the proposal revision, `python3 scripts/check-markdown.py` checked 769 links
and `python3 Tests/Checks/markdown.py` passed four tests. Reviewed the cumulative
changes and ran `git diff 3343a09 --check`. Local output is in ignored
`.build/79-standard.log` and `.build/79-review.log`.

## 1 January 2027 · Independent reassessment · Proceed with isolated #80 after merge

This supersedes the earlier G1 decision. Main at `f9a70b9` defers PDF export in
both collections. #74 and #90 no longer gate local storage. The new review covers
the [revised proposal](../imported-documents.md) and [decision 002](../decisions/002-private-storage.md).
It does not approve any production persistence or authorization implementation.

- **Retirement.** Replaying a copied removal directory with the current injected
  challenge deleted the simulated replacement key. Four assertions failed across
  two fresh store objects. At `c6daa78` checking enrollment stopped that replay.
  Independent review found a same-enrollment restore could still look committed.
  The key-only test reproduced two unexpected event assertions. At `fe23951`
  a separate active or retiring decision rejects the active replay without
  calling deletion and permits retry after an interrupted committed deletion.
  Reject fixed-account deletion and rename-only commitment. Use an independent
  device-local control record and an exact per-enrollment account. The test
  injects that state and exercises existing cleanup. It does not implement the
  proposed Keychain protocol, receipt-last cleanup or concurrent recovery.
- **Reading.** Checking just the revision accepted prepared work after Trash and
  Restore. The focused test failed at the post-restore assertion. At `3a9c4b1`
  the in-memory fixture retains a revision and checks continuous ownership,
  collection and grant. A deferred update keeps the prior reading valid.
  Restore, replacement, move and reauthorization reject stale work. Real
  publication and save must still serialize with revocation.
- **Backup and moves.** Independent review requested explicit ordering. A pair
  of snapshots from opposite sides of cutover can omit the only copy. Reserve
  both writers in a fixed order, persist outstanding work before staging and
  clear it after durable cleanup. Reject mixed backup captures. Fence unresolved
  moves before backup or whole-Private removal, including with a missing key.
  The reviewer rechecked these changes, the key-only rehearsal and project
  guidance and found no remaining design blockers for isolated #80.

Replay from this checkout with disposable data and injected authorization only.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift --filter 'interruptedKeyOnlyRetirement|restoredRetirement|siblingRemoval|ImportedManualTests|aLostKeyCannot|privateRemovalNeverCommits|privateRemovalRejectsAReplacement|committedPrivateRemovalFinishes|keySetupRequires|pendingPrivateRemoval'
xcrun swift-format lint --strict Tests/UnboundCoreTests/{SiblingRemovalTests,ImportedManual,ImportedManualTests}.swift
scripts/test
```

All 16 focused tests passed. An earlier Standard run passed 664 Swift tests
but failed the driver check while another Swift invocation was queued. The
redacted result did not establish the cause. See ignored logs
`.build/79-revised-standard.log` and `.build/79-standalone.log`.

Keep import disabled until #72 and #80 pass. In #80 verify actual signed
identities and both builds' cleanup, interrupted enrollment, key loss, stale
and missing receipts, key-only recovery, exclusive writing, WAL and backup
restoration and two cold process restarts. #105 must prove actual interruption
recovery in both move directions. No personal data, live Keychain or native
signed trial was used for this reassessment.

The standalone Standard rerun at `fe23951` passed, including 665 core tests and
26 driver contracts. Strict Swift formatting passed for all three changed test
files. Rechecked 777 Markdown links, four checker tests and the cumulative diff
against `f9a70b9`. No app code or signing settings changed.
