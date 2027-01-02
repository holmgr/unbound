# A library-first Unbound for Mac

**Adopted 1 January 2027.** This is the implementation order for [PLAN](../PLAN.md) and [roadmap #62](https://github.com/holmgr/unbound/issues/62). Follow [AGENTS](../AGENTS.md) for execution. The existing app still needs these changes.

**Import a PDF effortlessly. Enjoy reading it. Come back to the same passage.**

A useful test for every new feature is whether it improves one of those promises or protects a reader’s data. Start with the smallest native Mac interaction that works. Spend the time saved on typography, speed, keyboard navigation, accessibility and recovery.

## Frozen Mac design

**Owner approved on 1 January 2027.** Use the final #72 walkthrough (local revision `d08d35b`) as the interaction reference. This supersedes earlier layout variants and direct Private imports. Implement the following behavior in the app. Keep the study’s simulated inputs, simplified position mapping and Study menu out of production. Reopen a decision for a demonstrated usability, accessibility, safety or implementation problem and record the evidence in #62. The freeze does not clear #72, #79 or #63.

### Library and navigation

- **Library → Reader → Library** in one window. Settings and short sheets handle secondary tasks. No Welcome screen, separate reader launch, temporary reading or permanent inspector.
- **Library** starts with a clear import action. Use one searchable list per collection, ordered by most recent reading. A batch never displaces the current book. Unread additions remain easy to find. Show a first-page thumbnail, title, author when available and page count or saved page. Omit a separate Continue Reading section, redundant status labels and a Search Results heading. Show a clear empty result and let people edit or clear the query.
- **Navigation** uses a native, collapsible sidebar with Library, Private and Recently Deleted. Put its toggle beside the window controls, followed by the title. Keep Import and Search at the trailing edge. Preserve row identity, filter, scroll and keyboard focus across sidebar changes and reader return. Use the same selection treatment and keyboard behavior for Contents. Indicate selection beyond color.
- **Reader** uses continuous vertical scrolling in reflowed text and Original PDF. Put Back and Contents first, Reader / Original in the center, Find and Appearance at the trailing edge. Back returns to the originating collection. Keep passage history distinct. A figure opens its location in Original. Preserve the passage through mode, layout and window changes and offline restart. A small progress indicator fades after scrolling. Respect Reduce Motion and omit a permanent page footer.
- **Appearance** opens a popover with smaller, larger, reset and System, Light or Dark. Preserve figure colors. Use native menus with stable positions and disable unavailable commands. File holds imports and document actions, Edit holds Find, View holds display commands and Go holds navigation. Use ⌃⌘S for the current sidebar, ⌘[ for return, ⌘F for search or Find, ⌘G / ⇧⌘G for matches and ⌘+ / ⌘− / ⌘0 for text size.
- **Document actions** are available from the list and Reader. Let readers manage the source, review updates, restore the previous PDF and move items to Recently Deleted. Use contextual actions for Make Private and Remove from Private. Offer Restore and confirmed permanent deletion in Recently Deleted.

### Import and privacy

Use the primary + action for the native file chooser (⌘O) and its menu for Import from URL (⇧⌘O). The URL sheet needs an address, Cancel and Import. User-initiated file selection and drops need no second confirmation. Show progress and Cancel inline while completed items remain visible. Keep failures named and dismissible. Retry only unfinished work and preserve batch behavior even for one remaining item.

Every new PDF enters ordinary Library. No destination picker or direct Private intake. Make Private moves an existing local document after authentication. Explain that it was visible before the move and that external originals and prior disclosures remain outside protection. Remove from Private explicitly returns it to ordinary visibility. See [decision 002](decisions/002-private-storage.md) for the transfer boundary.

Unlock Private in place, use the same list and reader, and return to it unlocked. Reselecting Private leaves it open. Lock explicitly or on leaving, deactivation and other required events. Keep recovery protected. Never require moving a private item into ordinary Library to delete it. Confirm the protected deletion interaction with #79 and #87 before implementation.

## One import, two ways to start

Choose a file and Unbound copies it. Enter a public HTTPS URL and Unbound downloads it, then imports it the same way. The result is a PDF in ordinary Library, its reading position and an optional source URL. A file starts without a source. A URL import retains the address shown at confirmation. Allow removing it without losing the PDF or progress.

**Keep a separate copy.** The first release offers no PDF export from Library or Private. Preserve every owned edition byte for byte. Tell readers to keep original files and independently save downloads they may need elsewhere. A URL may change or disappear. Remove from Private changes visibility inside Unbound only. Never suggest it as a way to retrieve a file.

**A successful import means the copy works offline.** The original can move, the server can disappear and the source can be removed. Opening, searching and reading never contact the publisher. A failed transfer leaves the library and any open PDF unchanged. No pins, freshness labels, storage budgets or online-only reader.

Use a fresh user-requested download. Validate public HTTPS at each redirect, limit transfers, support cancellation and verify the PDF. Reject embedded credentials, flag potentially sensitive URLs before saving and keep addresses out of logs. Keep HTTP caching inside the transport. Follow [decision 003](decisions/003-offline-caching.md) for new imports. Never use a previous build’s cache as input.

### Checking for an update

Start with **Check for Updates** on demand. Download and compare the PDF with the saved copy. Keep reading throughout.

- **Unchanged** ends the check and clears any older offer. Failure or cancellation leaves the saved copy and any earlier offer intact.
- **Changed** offers **Update** or **Later**. Later keeps one verified candidate for offline use. Show **Review Update** in the document menu until resolved. A newer successful check supersedes the offer.
- **Update** changes what opens next. Other windows keep their displayed copies and positions. Use [passage recovery](../Sources/UnboundCore/Storage/RevisionActivation.swift) when matching is uncertain. Offer **Restore Previous PDF** in the same menu while a previous copy exists.

Changing or removing the source cancels outstanding checks and offers. Recheck the authorized collection, source, current revision and candidate together at acceptance. Defer scheduled polling, manual file replacement and a version browser.

## Build in this order

Simplify the interaction first. Use a fresh library for the new reader. Skip compatibility work for the pre-release format. Use disposable profiles throughout development.

**2 January 2027.** The approved design, automated walkthrough and offline storage checks permit isolated #81 using disposable profiles. Keep app entry points unchanged. Require signed #80 isolation and recovery before production activation in #135 and human #72 validation on the working reader before release in #63.

### 1 · Test the two views

Use the approved standalone #72 walkthrough with synthetic documents. Repeat the study with the working reader before release. Test empty, populated, filtered, failed and locked states at narrow and wide sizes.

Watch a first-time reader import a manual, inspect a diagram in Original, return to the same row, then make the document private and unlock Private. Check whether readers understand offline access and why they should keep the original. Include a one-off PDF to test the cost of always importing. Revise any confusing step before building more UI.

### 2 · Prove one safe local import

Capture current storage, restoration and removal behavior in tests. Complete the independent review before adopting the new store. Prove the recovery and upgrade protections below before switching production entry points. Reuse the app and driver commands, [file installation](../Sources/UnboundCore/Storage/ManagedFiles.swift) and reading engine. Feed local files and downloaded PDFs into one import operation.

Stream a bounded snapshot under temporary access. Validate, install and commit the PDF with its identity before confirming success. Release access on every exit. Handle mutation, low disk, cancellation and a crash on either side of commit. A retry reconciles any completed import.

Remove the disposable original, quit and reopen offline. Compare the stored bytes with the fixture and resume in Reader and Original. Check that closing a second window last cannot move the first reader’s passage.

On return to Library, save the visible position. If saving fails, keep the passage visible until the reader retries successfully or chooses to return with the last saved position. Then release the reader and restore Library on relaunch. A private lock always takes precedence.

### 3 · Complete the local Library and Private

Add Recently Deleted, Undo and Restore. Before permanent removal, confirm that the same deletion and authorization still apply. Reject a stale confirmation after a restore in another window. Stop outstanding updates and writes before cleanup.

Verify the retained bytes of the displayed and previous editions in isolated tests. Keep export unavailable and avoid writable destination grants. Check recovery after interruption and low disk space.

Use the same views with the existing [private session protections](decisions/002-private-storage.md). Authorize before protected lookup or transfer and protect the first destination write. Cover immediately on lock, clear native controls and accessibility values, reject late results and restore behind a neutral gate. Test two windows, real authentication, lock during a move or update, offline unlock and removal with a missing key. Keep private checks capture-free.

### 4 · Add URL download and updating

Feed the existing bounded downloader into the proven import operation. Use controlled servers. Compare a file import and URL import of the same PDF in separate profiles. Both must survive restart offline and retain identical bytes.

Download A, offer B, choose Later and restart offline. Use Review Update in one of two windows, accept B and resume the passage. Restore A and verify its position. Separately, defer B and let the next check return A. The old offer must be gone. Exercise login pages, broken redirects, corrupt downloads and lock or source removal during a check. Repeat in Private.

### 5 · Switch every entry point and retire the old paths

Use one import flow for ⌘O, ⇧⌘O, Finder, Safari, drops and paste. Identify ordinary Library before saving. For unsolicited external requests obtain intent before persistence. Never infer consent from the foreground window or redirect a protected operation to ordinary storage.

A single successful import opens the document. Multiple files form one cancellable batch. Open an existing copy only after verifying identical, independently owned bytes in ordinary Library. Never compare across collections.

Import ten files including a duplicate and a broken PDF. Cancel midway, then retry unfinished items. Check that retries create no duplicates, successful additions stay unread and the current book stays first. Test lock during a concurrent private operation.

Complete the upgrade checks below, then switch the default views and commands together. Remove temporary opens, Remember and ⌘S, original-file monitoring for new documents, separate private-window commands and cache management UI. Delete unused code and tests only after equivalent journeys pass. Remove obsolete decoders and monitoring.

## Start with a fresh library

The owner accepts a one-time breaking change before release. Avoid conversion, dual readers and migration rollback. Start empty. Readers can import originals or download fresh copies. Explain before switching builds that saved positions, previous links, per-document settings and Private setup will not carry over.

Use separate locations, restoration identifiers and protected key identities. Never load, migrate or erase the old catalogs, grants, cached PDFs or keys. Scope removal to the new library. Verify isolation in both directions with disposable fixtures, including an older build’s locked removal. Test clean installation and signed app upgrade.

Protect all new imported, open, pending, previous and deleted copies during [recovery](../Sources/UnboundCore/Storage/Recovery.swift). Verify backup and restore, interruption and two cold restarts. Stop on unknown or damaged storage. The fresh start applies only to this transition.

## Mac release dependencies

[The latest Mac rehearsal](https://github.com/holmgr/unbound/blob/d830d37faf07201c562fe374d1ac30b665ac6365/docs/progress/issue-63.md#1-january-2027--m4--open-url-keyboard-validation) passed 37 native cases and four audits on follow-up. M4 remains on hold. Memory, signing, hardware, human assessment and integrated verification are still open.

The owner’s approval starts Mac library work now. [#63](https://github.com/holmgr/unbound/issues/63) remains the release decision. Preserve earlier evidence, the #38 baseline and #22 hardware and human requirements.

| Keep on the Mac path | Required order |
| --- | --- |
| First-use research #72 | Test import, destination and recovery. Confirm readers understand offline use and the need for a separate original before #63. |
| Identity #75 and independent review #79 | #75 is complete. The [revised decision](progress/issue-79.md) permits isolated #80 work. Verify signed isolation and recovery before #135. Defer cloud-specific review and replica simulation #76. |
| Characterization #78, fresh store #80 and import #81–82 | #78 is complete. Require #78 and #79 before #80. Run #81 in isolation after the automated walkthrough and offline store checks, then prove reopening in #82. |
| Private #83, recovery #87, list #89 and sources #92 | Start #83 after #81. The other paths follow #82. After #87 and #92, implement manual checks in #95 and rollback in #96. |
| Ordinary rehearsal #94 and a smaller Mac release decision | Keep #94 after #87 and #89. Require local moves #105 after #83, #89, #92 and #96. Require #105, #94, #83, #92 and #96 for [#135](https://github.com/holmgr/unbound/issues/135). Verify batch intake, upgrades and protected parity there before #63. Bring the corresponding accessibility and reliability tests from #106. Leave full #106 parity with Favorites and tags for later. |

**Outside this release** — PDF export research [#74](progress/issue-74.md) and implementation #90, Favorites, tags, collections, sync simulations, cloud sync, mobile, moves involving previously synced items, share extensions, OCR, annotations and EPUB. Keep their existing dependencies separate. Revisit only when a concrete use case warrants the work.

**Release proof** — Rehearse the [six journeys](testing/rehearsal.md) for file import and offline recovery, URL import offline, explicit update, failure recovery, Private and terminal replay. Change the [Standard scenes](../scripts/standard.py), driver scenarios and [audit groups](../scripts/ui_groups.py) alongside the views. Keep four audits covering empty Library, Import hover, URL entry and populated Library. Run focused checks throughout. On the release revision require Standard, all six Full lanes, signed install and upgrade, real authentication, performance, fidelity, Full Keyboard Access, both appearances and independent candidate review. Keep the M4 VoiceOver deferral scoped to M4 and preserve later VoiceOver trials. Distribution stays separate.

## Independent review of this revision

Three reviewers separately assessed the draft. Their findings led to these changes.

- **Reading experience** — Make deferred updates and rollback reachable from the document menu. Keep the passage visible on a failed save. Test a mixed batch with cancellation.
- **Data safety** — Reject stale update and deletion decisions. The original review also flagged legacy conversion. The subsequent fresh-start decision removes that path.
- **Delivery** — Move local privacy requirements ahead of storage review. Verify retained fixture bytes and replay deferred updates offline.

These were static reviews of the plan. Storage and release reviews remain separate.
