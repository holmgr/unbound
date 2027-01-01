# A library-first Unbound for Mac

Proposal · 1 January 2027 · reviewed against main `e5d4720` and the [UX review](ux-review.md). Decisions below are recommendations for planning. Current [instructions](../AGENTS.md), [plan](../PLAN.md), accepted decisions and GitHub blockers govern until explicitly revised.

**Recommendation.** Simplify the choices first. Demonstrate two views using disposable data, prove a single imported PDF can survive losing its original, then add versions, sources and Private to that same path. Switch every way into the app together. Delete the old reading paths last, once existing readers have a way forward.

Aim for a one-minute first demo. Find a manual in Library, enter Reader, inspect a diagram in Original, return to the same row, then choose Private and unlock in place. A second demo imports ten papers without disrupting the manual in Continue Reading. Both can reveal navigation problems before storage changes become expensive.

## What readers should experience

**Library → Reader → Library** in the same window. Add a PDF once and resume it offline. A document can have one optional **Update Source**. Choosing an update changes the default edition. Other open windows stay on their own edition. Reading state belongs to the document, edition and window. Private is a locked collection in the sidebar with the same reading tools. “Where I keep it” and “where I check for updates” are separate choices. An Update Source never creates a second list of PDFs.

| Where | Interaction |
| --- | --- |
| Library | Empty collection offers Import PDFs and Add from URL. Otherwise show Continue Reading over the full searchable list. Hide the resume section during filtering and search. Show unread imports in the list. Retain selection by ID, scroll, sort, filter and query per window within a live scope. |
| Add | A single deliberate import opens after verification. Multiple files land unread with individual outcomes and retry. Offer Open Existing or Keep Separate only for a verified independent copy in this collection. A changed file can be imported separately or explicitly chosen as a replacement. A filename or URL alone never establishes identity. |
| Reader | Library returns to the list. Keep native Close Window, new windows, Reader/Original, Contents, Go, Find, selection, text appearance, PDF zoom and dimming. Keep passage Back separate from returning to Library. |
| Details | One inspector from either view for position, size, availability, versions, replacement, update source and applicable actions. Settings holds global defaults, storage and privacy. Use sheets for entry, uncertain matches, consent and destructive decisions. |
| Private | Unlock in place. Add to Private goes directly into that scope. Returning from Reader retains the unlocked collection. Leaving Private locks that window. Other ordinary windows remain usable. Restore protected windows behind a neutral gate. |

**Example.** Import a manual from Finder. Unbound keeps its own copy and stops needing the Finder file. If you have the publisher’s PDF address, add it in Details. Adding the same manual directly from an eligible URL starts with that address already attached. Either way, choose Check for Updates or opt into automatic checks. When a new edition appears, choose Later or Review Update. Disconnecting leaves the saved manual and your progress in place.

The main cost is extra disk use and a permanent library entry for every PDF people try. Show the destination before import, keep Undo close at hand and explain when an original can safely be removed. Include a one-off PDF in the research to see whether this tradeoff fits the way people use Unbound.

## First decision and current reality

[Roadmap #62](https://github.com/holmgr/unbound/issues/62) and [#63](https://github.com/holmgr/unbound/issues/63) require direct opening, optional saving and a separate private window. The [latest candidate record](https://github.com/holmgr/unbound/blob/e5d47205da7097bf20031e2cec2c811001e74673/docs/progress/issue-63.md#1-january-2027--m4--integrated-decision-after-the-research-merges) records HOLD at `cdd228d`. The integrated UI run passed 36/37 ordinary cases and four audits. Dark URL entry failed then passed alone. Illustrated TextKit memory growth failed its gate. Trusted TLS, signing, hardware, human fidelity and first-use proof remain open. Those results belong to the tested candidate.

**Recommend changing course before shipping.** Completing the original M4 first could give us a tested release sooner, at the cost of polishing and supporting several workflows we intend to retire. The pivot delays release until the only copy of a PDF is safe in Unbound. That makes recovery and exact PDF export part of the core product.

- **Today** keep #63 on HOLD. Continue its independent quality work, #46 and isolated research under #64. If the pivot is declined, finish #63 as written. The current rules still prohibit requiring import.
- **On approval** record a separate product kickoff decision covering the journeys, scope and release obligations. It must be possible before storage review. Replace the #63 prerequisite on #75, #76 and #77 with that decision. Keep #47 behind #46 and the successor Mac release decision. Preserve #63’s evidence and #22 obligations, and revise the rehearsal from #38.
- **Reconcile the written contracts** in #62, #65–68, the affected child issues, native blockers, AGENTS, PLAN, ARCHITECTURE, TESTING and decisions 001–004. Replace direct opening, ⌘S and new references in #75/#81/#82, separate private entry in #83 and obsolete M4 journeys in #106. Resolve #67’s deferral of combined manual and automatic editions and #92’s acquisition limits before implementing sources. Preserve all relevant safety and verification criteria.

### What to reuse

- [ReaderScene](../App/ReaderScene.swift) currently displays Welcome or a document and covers it with Library and other panels. [WindowLibrary](../Sources/UnboundRendering/WindowLibrary.swift) already combines two lists, preserves browsing state and limits previews. Use that work to build the Library root. Keep the reading engine, passage mapping, rendering and Find independent of acquisition.
- [CatalogDatabase](../Sources/UnboundCore/Storage/CatalogDatabase.swift), [WindowDestination](../Sources/UnboundCore/Storage/WindowDestination.swift) and [ReadingOrigin](../Sources/UnboundCore/Reading.swift) distinguish file references, publisher records and temporary presentation. Keep existing decoders. [ManagedFiles](../Sources/UnboundCore/Storage/ManagedFiles.swift) and [Recovery](../Sources/UnboundCore/Storage/Recovery.swift) supply installation and recovery primitives. Audit every cleanup path before storing unique copies.
- [Revision activation](../Sources/UnboundCore/Storage/RevisionActivation.swift) already resolves passage choices. Reuse that behavior across file and remote candidates. Keep the publisher transport, revalidation, policy journal and cancellation controls. [PrivateReader](../App/PrivateReader.swift) and [WindowProtection](../Sources/UnboundCore/Authorization/WindowProtection.swift) already enforce per-window access. Move presentation into the common window only after proving revocation there.

## One document, independent rights per edition

Use the existing application layer as the shared interface for the app and driver. Library operations take a live scope and stable document ID. Commands that change a document also bind the expected edition, generation and operation ID. Readers receive an authorized snapshot and available actions. Keep transport, file grants and cleanup decisions inside the store and acquisition code.

- **Document** carries library, scope, ID, default edition, optional source and deletion state. **Edition** carries an immutable ID, verified body reference, provenance, applicable retention and reuse rules. Track the displayed edition per window and retain unresolved history. Separate the last-read position from import time.
- **Update Source** carries the approved HTTPS address, generation and schedule. Bind validators and policy to the actual representation. Add, change, pause and disconnect are explicit. Editing and browsing issue no requests. Start manual-only unless the reader opts in. Invalidate in-flight work and old review buttons on edits. Keep required policy evidence even when polling stops.
- **Duplicates** compare only inside an authorized scope. A matching remembered path or publisher download still needs explicit conversion or an independent import. Remove the original and withdraw identical publisher bytes in tests. The imported PDF must still reopen offline.

### Decide what Add from URL promises before building it

The main feasibility risk is long-term retention. [Decision 003](decisions/003-offline-caching.md) and [#92](https://github.com/holmgr/unbound/issues/92) keep publisher responses separate from independent imports. A cacheable response or a matching digest alone cannot establish that an independent copy may be kept.

**Preferred design.** Evaluate a deliberate new download for import. Define the supported sources, evidence needed to retain a copy independently, and what happens when the source changes its terms. Review that rule against a controlled eligible and restricted pair before committing to the design. Never copy from the old cache to bypass a restriction. Apply the same decision to each candidate. Disconnecting stops future checks and leaves independently acquired editions intact.

**Fallback for discussion.** If broad URL compatibility matters more than guaranteed offline reopening, keep one document model and allow publisher-governed editions with a visible offline deadline or validation requirement. This preserves more URLs but brings back availability states and recovery UI. It requires a separate product decision. Until resolved, a local-only milestone is useful internally. It cannot pass the full release. Decline unsupported acquisitions with a reason and a way to import a separately supplied file. No temporary reader.

## Delivery order

These are checkpoints for small, independently verified changes. Overlap work where prerequisites allow. Give one integrator ownership of shared storage, app commands, window state, project files and CI. Coordinate one native desktop at a time.

### 0 · Remove decisions from the design

1. Freeze additions to temporary reading, Remember, pin management and separate Private commands. Drop those choices from the proposed journey. Keep existing readers and data working during development.
2. Adapt [#72](progress/issue-72.md) with disposable mockups. Ask what Import does, where the copy goes, when the original can safely disappear and what Cancel or failure leaves behind. Test long-form and reference readers, keyboard and VoiceOver, both scopes and accidental external opening. Revise any wording that leads to unsafe predictions. The study has no participant results yet.
3. Resolve the URL decision above and run [#74](progress/issue-74.md) signed export trials early. File-only grants, destination substitution and private plaintext disclosure during provider staging remain unresolved. Stop storage adoption if no safe export path exists. #73 informs a later share inbox.

### 1 · Prove navigation without migrating data

After kickoff, use #75 → #78 to characterize local, linked, private and historical records. Trace opening, restoration, progress, refresh, removal and cleanup. Capture current behavior before extracting a single read-only list and details interface. Make ownership explicit in destinations and progress while preserving old decoding.

Build a fixture-driven Library root using those rows. Remove Welcome and the Library overlay **from the prototype**. Include empty, filtered-empty, still loading, partial failure, Retry and locked Private. Exercise the first demo at minimum and wide sizes. Leave editing and version actions until their commands exist.

**Returning to Library ends that opening.** Capture the last visible passage, commit progress, release the display and revision lease, restore row focus and record Library as this window’s destination. On failed save offer Retry or explicit return with the last saved position. Lock always covers immediately. Test a page turn in Original followed by return, removal, quit and relaunch with a second window reading. Escape dismisses transient controls and cannot reveal a hidden reader.

### 2 · Make storage safe for the first irreplaceable PDF

Run #76 replica simulation and #77 privacy preparation beside #75. Feed early privacy constraints into the independent [#79 review](https://github.com/holmgr/unbound/issues/79) once #74, #75 and #76 are complete. Agree on identity, authorization, transactional changes, deletion markers, recovery and signed export. A favorable review of this proposal cannot clear #79.

After **#78 + #79 → #80**, introduce the store with imports disabled. [Recovery](../Sources/UnboundCore/Storage/Recovery.swift) currently removes unreferenced bodies and stages and can trim older downloads. Inventory committed, staged, deferred, open, deleted and unknown bodies before any cleanup. Audit download retention and link removal too. Quarantine ambiguous personal data. Implement the generation and removal rules below.

Prove empty, v1, v2, corrupt, future and locked catalogs, wrong keys, interruption, low disk, backup and restore including committed WAL data. Race a waiting writer and locked removal from a provisioned older build. Require the recovered inventory to match expected bytes and metadata.

### 3 · Complete one local document end to end

**#80 + #72 → #81 → #82.** Import one file with temporary read access. Verify a stable bounded snapshot, stage it, install it and commit ownership, metadata and the operation result. Release access on every exit. Verify before acknowledging success. Reconcile an unknown outcome before Retry. Inject cancellation, source mutation, invalid data, permission loss, disk full and termination around commit.

Remove only the disposable original. Reopen exact bytes in a fresh offline process. Read, switch Reader/Original, return, resume automatically and repair a missing copy from matching bytes. Test two windows, a failed position write and Return to Passage. Require zero publisher traffic. This is the first working demonstration of the product promise.

### 4 · Finish the ordinary Library and protect existing readers

After #82 split the following work, sequencing writes to shared records. Wire Details and the menus to each command as it lands.

| Work | Evidence before ordinary acceptance |
| --- | --- |
| #87 retention | Accurate sizes, Recently Deleted, Undo, Restore, deliberate permanent removal and rejection of stale writes. Never automatically purge owned history or trash. |
| #89 Library | All PDFs, Unread and Continue Reading. Import ten papers and resume the book. Previews and imports create no reading activity. Preserve unknown legacy status and positions across manual status changes. |
| #90 export after #74 | Export the exact displayed edition to a fresh destination. Handle collisions, cancellation, provider loss and uncertain completion. Never alter the original. |
| #91 conversion | Explicitly convert remembered files. Exercise moved, missing, changed and busy originals. Preserve positions across upgrade and restart using the rules below. |

Require all four before **#94** signed ordinary rehearsal. Keep intake on isolated profiles until recovery and export pass for the relevant scope. Schedule #93 Favorites and tags after #89 for full #106 parity, outside the initial navigation and import proof.

### 5 · Use one edition workflow for files and remote updates

- **#87 → #95 → #96.** Start with Replace PDF. Verify and stage B beside A, defer across restart, accept in one window and leave another on A. Close the older window last. A fresh open should use B. Restore A with its own position and retain B. Offer choices for missing or duplicate matches. Export the displayed edition.
- **#82 → #92.** Develop source controls independently. Review sensitive addresses, validate public HTTPS at each redirect and require explicit consent to contact a publisher. Keep validators tied to their response. Manual checks and optional scheduled checks share one operation. Suspend private checks while locked.
- **New integration work after both paths.** Import eligible A from URL, reopen offline, receive B, choose Later, restart and accept. Repeat from a file with an attached source. Use one review flow. A manual replacement leaves the source attached and invalidates earlier offers. A subsequent unchanged remote check must never undo a manual choice. Skip identical editions, preserve independent permissions and ask before switching even when a publisher returns an older version.
- Exercise 304, missing body, changed policy, restricted redirects, bad PDFs, cancellation and full disk. Report a failed check separately from availability. Apply withdrawal to affected publisher data even after disconnect. Race source edits, detach, replacement, deletion and lock against delayed responses. No stale result may reattach or activate anything.

### 6 · Integrate Private as a Library destination

Begin #83 after #81 in parallel with ordinary work. Put the existing session protections behind the common window. Cover and revoke before swapping scopes. Clear views, history, editors, search, inspector, previews, menus, restoration payloads and accessibility values. Reject late callbacks. Authorize before selection or lookup and protect from the first app-owned byte. Keep neutral titles, Lock Now, independent idle locks and immediate protection on deactivation, sleep, screen lock and user switch.

Repeat import, conversion, update, export, recovery and deletion with two authorized windows and an ordinary window. Verify cancellation, late lock during each write or disclosure, offline restoration, real Touch ID and password fallback. Use capture-free private checks. Moving between scopes stays with #105 and #109.

### 7 · Consolidate intake, then switch the application

[FileOpening](../App/FileOpening.swift) currently supports a single file selection and opens a scene per Finder URL. Build one batch operation after single-file proof. Give each item a stable result and retry only unfinished items. Test mixed valid, malformed and duplicate PDFs, grants expiring before use, cancellation, retry and lock mid-batch. Keep successes unread and the current reader intact. Report where the items went.

Route Import PDFs (⌘O), Add from URL (⇧⌘O), Finder, Safari, drops, paste, file panels and restoration through the same decisions. Confirm the destination for unsolicited external events and allow cancellation before persistence. Never infer Private from the foreground window or downgrade a private request to ordinary. Unlock before accepting private content. Remove Remember’s ⌘S once saving is automatic.

Switch the default interface only when the replacement journeys and upgrade matrix pass in both scopes. Retire obsolete commands and presentation in small changes, then remove unreachable implementations. Preserve compatibility readers and recovery paths for every supported record.

### 8 · Prove the whole release on one revision

Require **#94 + #83 + #96 + #92 + #93 → #106**, plus the positive URL journey, batch and cutover checks above. Revise the [six journeys](testing/rehearsal.md) to cover local import and exact export, URL import and cold offline resume, update and rollback, failure recovery, in-place Private and terminal replay.

The successor release decision also requires #22, the unresolved M4 quality work and an independent integrated review. Repeat Standard, all six Full lanes, every native case and four audits on the identified candidate. Carry over real drops, signed install and upgrade, oldest and current OS, trusted TLS, performance, memory, hardware and human fidelity. Publication stays separate.

**Verify each transition as it lands.** Add deterministic driver scenarios, cancellation and two cold restarts for persistence changes. Run focused scenes, affected native cases and Standard. Migrate selectors, fixtures, driver examples, expected markers, [Standard scenes](../scripts/standard.py) and [audit groups](../scripts/ui_groups.py) alongside the corresponding view. Retain four audits covering empty Library, Import hover, URL entry and populated Library. Exercise Full Keyboard Access, protected state, narrow and wide layouts, both appearances, Increase Contrast, Reduce Motion and RTL. The #56 live VoiceOver deferral applies to M4. Keep VoiceOver work in #72, #82, #94 and #106.

## Removal and upgrade matrix

| Existing behavior | Replace first | Retire when |
| --- | --- | --- |
| Welcome, standalone Continue Reading, Library overlay | Empty and populated Library, identity-based return | Navigation, recovery, compact layout and native keyboard tests pass |
| Direct local open, Remember and Forget | Import, offline reopen, verified export, Recently Deleted | File events and failure paths honor consent and never fall back to temporary reading |
| Live Finder monitoring and persistent grants | Explicit Replace and legacy conversion | New imports retain no grant. Keep Locate and grant decoding for unresolved legacy references |
| Pinning, download limit, offline report, Remove Download | Durable storage for eligible editions and recovery for legacy downloads | Remove from the normal managed path. Preserve legacy preferences, deadlines, accounting and cleanup until no supported data needs them |
| New Private Window and private open commands | Authenticated sidebar entry and Add to Private | Restoration, immediate cover, independent locking and stale-action tests pass |
| Separate file/link update panels | Shared edition review and inspector | Every connection, retention and passage decision has equivalent controls and coverage |

### Existing documents at upgrade

Inventory locally without fetching, resolving grants or exposing locked data. Upgrade Private only after authentication. Keep the compatibility experience inside Library and Details. These paths create no new references or ad hoc readings.

| Existing state | Reader experience and preservation rule |
| --- | --- |
| Remembered file | Explain that conversion ends monitoring. Validate grant, bytes and live windows. Offer Import or leave the reference pending. Missing originals get Locate. Changed originals get explicit revision review. Release the old grant only after success. |
| Historical or incomplete record | Retain IDs, matching editions, positions, ordering, preferences, unresolved anchors and legacy kind 6 records. Preserve history without bytes as state only. Never attach a position by filename alone. |
| Saved publisher copy | Grandfather eligible reading under [decision 003](decisions/003-offline-caching.md). Show the deadline where relevant. On expiry or mandatory validation, require successful revalidation before reopening. A successful check restores eligible access. Apply changed policy immediately. |
| Unavailable or restricted link | Keep a recovery row and only permitted personal state. Purge prohibited bytes, quotes, previews and indexes. Offer permitted revalidation or import of an independently supplied file. No online-only reader or conversion of cached bytes. |

Exercise each row through upgrade, interruption and restart in both scopes. Preserve legacy deferrals and permissions. Extend [offline](../Tests/UnboundCoreTests/OfflineLibraryTests.swift), [online opening](../Tests/UnboundCoreTests/OnlineOpeningTests.swift) and [withdrawal](../Tests/UnboundCoreTests/PublisherWithdrawalTests.swift) coverage.

### Migration, rollback and removal

- **One writer per scope.** Maintain a durable record of the authoritative store generation and any pending transfer. Isolate directories and key identities from older builds. Fence writes during copying, verify the destination and atomically switch authority. Refuse ambiguous states. Prove an older build cannot destroy or silently fork the active library before adoption.
- **Recovery.** Before switching, keep the original authoritative and discard only verified redundant staging. After switching, stop intake on failure and repair forward with a compatible build. Keep any necessary recovery copy isolated and accounted for until verified retirement. Never point an older binary at the upgraded catalog. Interrupt installation, commit, transfer and retirement, restart twice and reconcile receipts.
- **Removing Private.** Extend [locked removal](../Sources/UnboundCore/Storage/PrivateLibraryRemoval.swift) and [decision 002](decisions/002-private-storage.md) across every retained app-managed generation and key. Require fresh owner authentication, warn of unknown loss if a key is missing, fence all sessions and record one durable removal decision. Before commitment allow recovery. After commitment finish cleanup before unlock, import or setup. Interrupt after each retirement with one key missing, restart twice and create a fresh library. Verify no resurrection or loss in ordinary storage.

### What follows the Mac transition

Revisit #50 and #52 for import and sources before mobile parity, then #97 and #98. Preserve #88’s durable changes before cloud delivery. #111 follows #106, #107 and #110 and stays outside Mac acceptance. Share inbox, moves, sync, collections, OCR, annotations and EPUB remain separate. Local reading stays independent of iCloud.

## Independent review of the draft

Three reviewers separately examined the initial plan against the project. These were static reviews. The responses below are changes to the proposal and still require implementation evidence.

| Perspective | Objection | Revision |
| --- | --- | --- |
| Product and interaction | URL refusal could pass as success. The hidden reader, bulk intake and delayed navigation demo lacked clear outcomes. | Require a successful update journey. End the opening on return, prototype navigation first and give batch intake its own tests. |
| Data integrity and privacy | Duplicate detection could skip durable import. Legacy links lacked an expiry path. Private removal could leave a recoverable old generation. | Require independent duplicate evidence, define legacy access by state and cover every generation in removal and restart tests. |
| Delivery and verification | The proposed prerequisite could deadlock. Deferring #93 blocked #106. Tests still named retired views. | Split kickoff from storage review, restore the acceptance dependencies and migrate coverage with each view. |

**First work package if approved.** Revise the product contracts and issue graph, prepare the two disposable walkthroughs and run the URL retention and signed export investigations. The first implementation change should capture the current document and restoration behavior before extracting the read-only list. No migration or destructive cleanup belongs in that change.
