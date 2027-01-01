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
