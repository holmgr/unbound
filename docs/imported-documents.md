# Imported documents and local identity · #75

[Characterization #78](https://github.com/holmgr/unbound/issues/78) is complete.
[Independent review #79](https://github.com/holmgr/unbound/issues/79) permits
[isolated work](progress/issue-79.md) in [#80](https://github.com/holmgr/unbound/issues/80)
and isolated file import in #81 follows the [Mac plan](library-first-plan.md).
Production activation requires signed isolation and recovery.

## What survives a restart

| Value | Meaning |
| --- | --- |
| Collection | Ordinary or Private, each with its own local store instance ID, catalog, files, operation records and writer lease shared by its windows. Resolve the authorized instance before any lookup. |
| Document | Opaque ID in that instance, stable through rename, source edits, update, rollback, trash and restore. Has one default revision and optionally a previous revision, a pending offer and a source. |
| Revision | Immutable owned PDF and verified receipt with an opaque ID under that document. Digest and length verify bytes. Equal bytes, names and URLs confer no identity or ownership. |
| Display | One window opening leases one document revision for Reader, Original and Find. Persist restoration separately from the default. Recreate leases only after validation. |
| Position | Document and revision plus the [passage](decisions/001-document-lifecycle.md) with offset, text context where permitted, section and PDF coordinates. Keep window snapshots separate from focused navigation order. |
| Source | One optional confirmed public HTTPS address with a change generation. Never retain a file grant, redirect target as authority, or a cache dependency. |

An import starts unread. Only intentional focused navigation changes last-read order in the single list.
Order it at input, so a late background save or closing A last cannot displace B.
Save on return before releasing the display, clear transient state and restore Library focus.
Keep a failed save visible for retry or explicit return with the last saved position.
Lock takes priority. A fresh open uses the default and its preferred position.
Restoring another window can still select its own A. Never silently relocate an unresolved passage.

## One operation per requested copy

1. Identify ordinary Library before saving. There is no destination picker or Private intake.
   Get explicit intent for unsolicited requests, regardless of the visible collection.
   A file supplies a stable bounded snapshot under temporary access. Release on every exit.
   An explicit download supplies fresh bytes under [003](decisions/003-offline-caching.md).
   Enforce public HTTPS through every redirect. No background fetches or previous cache input.
2. Both feed one ordinary import with an operation ID, bounded stream and optional source.
   Allocate the operation once per batch item. Bind it to the request and verified bytes.
   Use a new staging object per attempt. Validate the complete PDF before publication.
   An explicit independent import gets a fresh document and body even for identical bytes.
   Offer Open Existing only for verified identical bytes in ordinary Library. Never query Private.
   Open one successful import. A batch leaves the current book in place.
3. Under exclusive coordination install and sync immutable bytes without replacement, then
   commit ownership, default, source and retry result together in SQLite. Recheck authority
   and operation before commit. Verify the committed result before acknowledging offline use.
   On interruption reconcile before acquiring bytes again. Return an intact committed result
   once, reject conflicting reuse, and retry unfinished work only. Never revive deleted work.
   A lost reply after commit differs from an aborted staging write.
4. Adding, editing or disconnecting a source does no I/O with the publisher. Invalidate checks
   and offers on change. Keep the owned PDF and position. Only an explicit check compares
   verified bytes with the default. Failure or cancellation preserves the prior offer.
   Unchanged clears it. Changed supersedes it. Later keeps one candidate offline across launch.
5. Only the reviewing reader can accept. Recheck store, grant, opening, reviewed passage,
   source generation, check, default, candidate and deletion state together. Reject stale
   answers even after returning to the same passage. Switch the default and consenting display
   together, retaining the previous PDF. Apply the same rule to Restore Previous PDF.
   Preserve peer leases and their anchors. Ask on ambiguous or incomplete matches.

## Isolate both builds

Proposed names are stable across compatible upgrades. Use the existing sandbox per build profile.

| Boundary | Pre-transition identifiers to ignore | Proposed fresh identifiers |
| --- | --- | --- |
| Application Support child | `Unbound` | sibling `UnboundLibrary.noindex` with its own `Ordinary.noindex`, `Protected.noindex` and reserved `RemovingProtected.noindex` |
| Data protection Keychain | service `<bundle>.PrivateLibrary`, account `library-key-v1` | service `<bundle>.ImportedLibrary`, account `protected-key-v1.<setup UUID>`, exact signed application access group, non-synchronizing, user presence |
| Scene and document state | groups `reader`, `private` and keys `reader.window`, `private.window` | one group `library-v1`, key `library-v1.window`, document preferences under the new store only |

[Old launch](../App/UnboundApp.swift) resumes removal before catalog inspection.
[Directory capture](../Sources/UnboundCore/Storage/PrivateRemovalTarget.swift) and
[key deletion](../Sources/UnboundCore/Authorization/MacOwnerChallenge.swift) can work without
opening the catalog. A new schema under the old root or a changed directory with the old
key would still expose the new library to cleanup. Scope every lease, marker, setup, recovery
and deletion query to the new identities. Update the profile guard with them. Never probe,
decode, migrate, reset or clean the old identities. Test both directions on disposable profiles.

### Enrollment and retirement

Use a fresh random setup UUID for every enrollment. Under the exclusive writer lease,
persist and sync the intent before adding a key. Bind the catalog and its protected
validation record to that same setup. On restart, an intent alone permits resuming
uncommitted setup only after proving no prior library exists. An existing key requires
authenticated validation before continuing. Never overwrite it or adopt an orphan.
Treat unavailable Keychain access as unknown. Only a definitive absence counts as missing.

For the new store only, propose one separate device-local Keychain control item
under the new service and exact access group. Bind the setup UUID and phase (enrolling, active
or retiring) to the opaque ordinary store instance ID. This prevents a different
empty library from treating a surviving key as its own key-only removal target. Never include a document identifier, title
or key. Create the enrolling record before the key and activate it only after
durable catalog validation. This record survives a library-directory restore.
Require the corresponding record even for key-only recovery. Do not select an
account by enumeration. Missing or contradictory authority blocks automatic action.

Follow [002](decisions/002-private-storage.md) for the fresh store. After fresh owner authentication, under both writer leases,
recheck the confirmed setup, directory identity or absence and move state. Sync the
setup receipt in the retired directory and its parent. For key-only removal prepare
the same marker with that receipt. The rename alone is reversible preparation.
A crash here requires fresh review, never automatic deletion. Commit by changing
the matching control item to retiring. Never reactivate a retiring enrollment.
Only that phase and the matching receipt authorize cold deletion of the exact
generation-specific key, even if a restored receipt names the same active setup.

After confirmed deletion or definitive absence, sync cleanup of contents before
removing the receipt last. If interrupted after receipt removal, finish only an
empty marker or absent directory with independent retiring state, no live directory
and verified key absence. Sync the parent before clearing the control item.
Stop on any other mismatch. Require fresh owner confirmation with an explicit
unknown-loss warning for recovery without the key. Never delete by service alone.

The [replay](../Tests/UnboundCoreTests/SiblingRemovalTests.swift) injects the independent
enrollment and checks a copied receipt. It cannot establish that the signed app can
obtain that identity without the key or that interrupted removal is durable. Before
adoption, prove those properties, including a stale snapshot of the same enrollment,
a missing receipt and an interruption after key deletion. Block setup on uncertainty.

Restore only a versioned opaque window handle in neutral system state. Reject legacy,
unknown and mismatched payloads before resolving any document, grant or URL. Keep Private
behind a generic locked gate with no title, count, preview or accessible document values.
Resolve protected routes only inside the matching store after fresh offline authorization.
A restored handle never grants access. Reserve the owned revision in its store instance
before returning bytes. Maintain that lease through PDF preparation and display. Recheck
ownership and generation at publication and save, including after deletion and restore.
A restore creates a new ownership generation even for identical bytes. A pending
update alone does not revoke a lease on the displayed revision. Serialize validation
and publication with revocation. Never carry prepared work into a renewed session.

## Moving between Library and Private

Use [decision 002](decisions/002-private-storage.md) for both local moves. Authenticate before
protected lookup. Bind consent to both store instances, direction, current document generation
and presenting session. Reject changes to a revision, passage, source, deletion or grant.
Make Private explains prior ordinary visibility, external originals and earlier disclosures.
Remove from Private explains ordinary visibility and requires renewed consent before the
first plaintext write. Starting an attempt consumes its consent. After cancellation obtain
a fresh decision before retrying. Neither move depends on the original file or a publisher.

1. Coordinate both writers. Freeze conflicting work and retain one recoverable source.
   Exclude backups and whole-Private removal until ownership is settled. Reconcile any
   interrupted move before either operation. A backup spanning both collections needs
   one consistent ownership decision. Acquire both leases in ordinary then Private
   order and hold through capture of both manifests and reservation of their bodies.
   Never combine a pre-move destination snapshot with a post-move source snapshot.
   If a lost key prevents reconciliation, preserve both sides and block destructive
   recovery until the surviving owner is proven. Keep a non-sensitive indication
   of outstanding work checkable before key deletion without exposing its contents.
   Persist and sync this indication under both leases before any staging. Check it
   under both leases before backup or whole-Private removal, including cold cleanup.
   Clear it last, after the ownership decision and cleanup are durable. Bind both
   backup manifests to one capture ID and reject mixed captures before restoration.
   Allocate fresh destination document and revision IDs. Verify every body, including previous
   and deferred editions. Remap the default, optional source, saved passages and reading order.
   Never reuse a grant, compare across stores or carry a pending review into another scope.
2. Stage privately from the first destination write for Make Private. In either direction
   recheck authorization before emission and cutover. Keep staging invisible. Before cutover,
   cancellation leaves the source authoritative. Clean up only proven staging. After plaintext
   disclosure report that fact even if the operation could not finish.
3. Record one durable ownership decision before retiring the source. Invalidate its operation
   IDs, windows, search, thumbnails and restoration handles. Never put it in ordinary trash.
   Reconcile interruptions before exposing either result or starting another attempt. After
   cutover finish cleanup and return only the verified destination. If ownership is uncertain,
   fence the affected item for authorized recovery. Keep protected recovery details sealed.

[The fixture](../Tests/UnboundCoreTests/ImportedManual.swift) models one logical cutover in
memory with a default, deferred edition and saved passage. It uses synthetic intake metadata.
[#105](https://github.com/holmgr/unbound/issues/105) must prove actual interruption recovery
on both sides of that decision, including late lock and two cold restarts, before #135.

## Private and removal

Follow [002](decisions/002-private-storage.md). Bind work to window, opening and authorization
generation. Check deadlines before reads, dispatch, publication and commit. Cover immediately
on revocation, discard unsealed work and late results, clear keys, text, history, controls and
accessibility values. Another authorized window keeps only its own access. Reconcile sealed
work after unlocking. Do not retry under an expired grant.

Protect the first persistent byte written to Private. Stream directly into
authenticated frames. Seal sensitive metadata, operation receipts, deletion records, sources,
anchors and derived data before they can reach SQLite, WAL, journals or temporary files.
Use opaque names and ephemeral transport and rendering. No plaintext download staging,
shared caches, recents, logs or previews. Filesystem sizes and timing may remain observable.
External originals and backups remain outside removal. Keep export out of both collections.
Retain exact owned bytes and advise readers to keep independent originals.

- Move the entire document to Recently Deleted. Fence pending work. Undo or Restore keeps
  identity and invalidates the deletion generation. Confirm permanent removal against the
  exact store, document, generation and presenting grant under the writer lease. Drain leases,
  retire operation IDs and commit scoped cleanup intent before unlinking owned files.
  Reject stale callbacks after restore, re-delete, reauthorization and restart.
- Whole-Private removal is separate. Even with a missing key, warn that the extent of loss
  may be unknown and require explicit consent and fresh device-owner authentication. Bind
  consent to the captured directory or verified absence and setup generation. Block enrollment,
  revoke sessions and recheck under exclusive access. Follow [enrollment and retirement](#enrollment-and-retirement),
  including independent commitment and no-follow cleanup for key-only removal. Finish committed
  cleanup before setup. Stop on ambiguous ownership. Never remove ordinary or external copies.

## Recovery and review handoff

Keep setup intent durable before creating a key or catalog. Distinguish a genuinely empty
instance from interrupted setup, key loss and partial restore. Resume only proven steps.
Stop on unknown schema, missing or corrupt catalog, wrong key, unverified ownership or missing
committed bodies. Preserve evidence and offer recovery. Never silently replace a key or reset.

Protect staging, committed, pending, previous, displayed, restored and deleted bodies.
No cache eviction or automatic trash purge. Reclaim only positively identified abandoned
staging or committed cleanup work under exclusive access. Rebuild indexes by collection,
revision and extractor version. For backup, hold the writer lease and pair a consistent
SQLite snapshot including committed WAL changes with every owned immutable body and
recovery record. Keep Private sealed. Restore into isolation, validate identities, receipts
and key availability before activation, and preserve local work on failure. A backup alone
cannot recover a lost protected key.

- **#78** Reuse [the paired fixture](../Tests/UnboundCoreTests/ImportedManualWindowTests.swift),
  [progress ordering](../Sources/UnboundCore/Storage/WindowProgress.swift) and
  [activation](../Sources/UnboundCore/Storage/RevisionActivation.swift). Characterize failed
  saves, interrupted return, stale grants and neutral restoration. Existing Later presentation
  is window-specific. Preserve the document's offline offer independent of that presentation.
- **#79** Replay [import, moves and removal](../Tests/UnboundCoreTests/ImportedManualTests.swift).
  Review [streaming](../Sources/UnboundCore/Storage/BodyStream.swift),
  [installation](../Sources/UnboundCore/Storage/ManagedFiles.swift) and
  [recovery](../Sources/UnboundCore/Storage/Recovery.swift) without inheriting cache expiry,
  legacy ownership assumptions or scheduling. Challenge setup interruption, stale consent,
  missing keys, late lock, interrupted moves and both builds' cleanup. Record objections and
  a proceed or revise decision.
- **#80** Prove exclusive writing, low disk, interrupted setup and removal, WAL restore,
  signed upgrade isolation and two fresh processes after each interruption before enabling
  import. No cloud service participates.
