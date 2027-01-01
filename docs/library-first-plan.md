# A library-first Unbound for Mac

Revised proposal · 1 January 2027 · replaces the proposal in `43c7f88`. [PLAN](../PLAN.md), [AGENTS](../AGENTS.md) and the [roadmap](https://github.com/holmgr/unbound/issues/62) still govern production work until the changes below are adopted.

**Import a PDF effortlessly. Enjoy reading it. Come back to the same passage.**

A useful test for every new feature is whether it improves one of those promises or protects a reader’s data. Start with the smallest native Mac interaction that works. Spend the time saved on typography, speed, keyboard navigation, accessibility and recovery.

## The whole application

**Library → Reader → Library** in the same window. Keep normal Mac window controls, Settings and a few short dialogs.

- **Library** opens with Import PDFs and Import from URL when empty. Once populated, show Continue Reading above one searchable list. Importing ten papers leaves the book you were reading at the top. Hide Continue Reading during search.
- **Reader** keeps Reader and Original, Contents, passage navigation, Find and appearance controls. A visible Library button returns to the same search, row, scroll position and keyboard focus. Passage Back stays inside the document.
- **Private** is a locked sidebar destination. Unlock in place and use the same Library and Reader. Add directly to Private. Returning from a book keeps that collection open. Leaving Private locks that window.
- **Document actions** live in one menu available from either view. Offer Check for Updates when a source exists, a small Source dialog to add, change or remove the URL, Export Original PDF and Move to Recently Deleted. Settings holds global defaults. Skip a permanent inspector.

## One import, two ways to start

Choose a file and Unbound copies it. Enter a public HTTPS URL and Unbound downloads it, then imports it the same way. The result is a PDF in the chosen library, its reading position and an optional source URL. A file starts without a source. A URL import retains the address shown at confirmation. Allow removing it without losing the PDF or progress.

**A successful import means the copy works offline.** The original can move, the server can disappear and the source can be removed. Opening, searching and reading never contact the publisher. A failed transfer leaves the library and any open PDF unchanged. No pins, freshness labels, storage budgets or online-only reader.

Use a fresh user-requested download. Validate public HTTPS at each redirect, limit transfers, support cancellation and verify the PDF. Reject embedded credentials, flag potentially sensitive URLs before saving and keep addresses out of logs. Keep HTTP caching inside the transport. This proposal changes [decision 003](decisions/003-offline-caching.md) for new imports. Existing cached responses stay under their original rules until replaced through a new import.

### Checking for an update

Start with **Check for Updates** on demand. Download and compare the PDF with the saved copy. Keep reading throughout.

- **Unchanged** ends the check and clears any older offer. Failure or cancellation leaves the saved copy and any earlier offer intact.
- **Changed** offers **Update** or **Later**. Later keeps one verified candidate for offline use. Show **Review Update** in the document menu until resolved. A newer successful check supersedes the offer.
- **Update** changes what opens next. Other windows keep their displayed copies and positions. Use [passage recovery](../Sources/UnboundCore/Storage/RevisionActivation.swift) when matching is uncertain. Offer **Restore Previous PDF** in the same menu while a previous copy exists.

Changing or removing the source cancels outstanding checks and offers. Recheck the authorized collection, source, current revision and candidate together at acceptance. Defer scheduled polling, manual file replacement and a version browser.

## Build in this order

Simplify the interaction first. Keep the old implementation working until its replacement can open or recover existing libraries. Use disposable profiles throughout development.

### 1 · Test the two views before changing storage

Use [WindowLibrary](../Sources/UnboundRendering/WindowLibrary.swift) and [ReaderScene](../App/ReaderScene.swift) with synthetic documents. Remove Welcome, standalone Continue Reading and the Library overlay from this walkthrough. Test empty, populated, filtered, failed and locked states at narrow and wide sizes.

Watch a first-time reader import a manual, inspect a diagram in Original, return to the same row, then unlock Private. Ask where the copy lives and what happens if they delete the original. Include a one-off PDF to test the cost of always importing. Revise any confusing step before building more UI. In parallel, continue the signed export research in [#74](progress/issue-74.md).

### 2 · Prove one safe local import

Capture current storage, restoration and removal behavior in tests. Complete the independent storage review before migration. Prove the recovery and upgrade protections below before enabling imports. Reuse the app and driver commands, [file installation](../Sources/UnboundCore/Storage/ManagedFiles.swift) and reading engine. Feed local files and downloaded PDFs into one import operation.

Stream a bounded snapshot under temporary access. Validate, install and commit the PDF with its identity before confirming success. Release access on every exit. Handle mutation, low disk, cancellation and a crash on either side of commit. A retry reconciles any completed import.

Remove the disposable original, quit and reopen offline. Compare the stored bytes with the fixture and resume in Reader and Original. Check that closing a second window last cannot move the first reader’s passage.

On return to Library, save the visible position. If saving fails, keep the passage visible until the reader retries successfully or chooses to return with the last saved position. Then release the reader and restore Library on relaunch. A private lock always takes precedence.

### 3 · Complete the local Library and Private

Add Recently Deleted, Undo and Restore. Before permanent removal, confirm that the same deletion and authorization still apply. Reject a stale confirmation after a restore in another window. Stop outstanding updates and writes before cleanup.

Test Export Original PDF in a signed build using the native Save panel under #90 before people rely on a sole copy. Compare the output with the displayed revision. Never overwrite a file. Test collisions, interrupted writes and full disks. For Private, explain the disclosure, get consent and recheck authorization before the first plaintext write, including provider staging.

Use the same views and import command with the existing [private session protections](decisions/002-private-storage.md). Authorize before selection or lookup and protect data from the first app-owned byte. Cover immediately on lock, clear native controls and accessibility values, reject late results and restore behind a neutral gate. Test two windows, real authentication, lock during import or export, offline unlock and removal with a missing key. Keep private checks capture-free.

### 4 · Add URL download and updating

Feed the existing bounded downloader into the proven import operation. Use controlled servers. Compare a file import and URL import of the same PDF in separate profiles. Both must survive restart offline and export identical bytes.

Download A, offer B, choose Later and restart offline. Use Review Update in one of two windows, accept B and resume the passage. Restore A and verify its position. Separately, defer B and let the next check return A. The old offer must be gone. Exercise login pages, broken redirects, corrupt downloads and lock or source removal during a check. Repeat in Private.

### 5 · Switch every entry point and retire the old paths

Use one import flow for ⌘O, ⇧⌘O, Finder, Safari, drops and paste. Make the destination clear. Confirm unsolicited external opens before persisting anything. Never guess Private from the foreground window or silently redirect to ordinary storage.

A single successful import opens the document. Multiple files form one cancellable batch. Offer Open Existing only for a verified identical independent copy in the chosen collection. Never compare across collections.

Import ten files including a duplicate and a broken PDF. Cancel midway, then retry unfinished items. Check that retries create no duplicates, successful additions stay unread and the current book stays in Continue Reading. Repeat with a lock mid-batch.

Complete the upgrade checks below, then switch the default views and commands together. Remove temporary opens, Remember and ⌘S, original-file monitoring for new documents, separate private-window commands and cache management UI. Delete unused code and tests only after equivalent journeys pass. Keep old data support isolated from the everyday reading path.

## Protect existing libraries

| Existing state | Transition |
| --- | --- |
| Remembered file | Offer explicit import. Locate missing originals and review changed bytes. Preserve matching identities, positions, ordering and unresolved history. Release the old grant only after success. |
| Saved link | Offer a fresh download or file import. If the PDF changed, require explicit acceptance. Keep eligible prior copies and unresolved progress. Cancellation or failure leaves the old record intact. Honor expiry, validation and withdrawal for any retained legacy downloads. Never silently promote cached bytes. |
| Private | Upgrade only after authentication. Account for all retained directories and keys in removal. Require fresh owner authentication, warn of unknown loss with missing keys and finish interrupted removal before new setup. |

[Startup recovery](../Sources/UnboundCore/Storage/Recovery.swift) currently removes unreferenced bodies. Protect imported, open, pending, previous and deleted copies before enabling writes. Prove older builds cannot delete new data or keys. Keep one authoritative writer per collection, verify a consistent backup and restore, and test two cold restarts after interruptions. Before switching keep the old store authoritative. After switching repair forward with a compatible reader. Never discard an unexplained copy.

## Fit the smaller release into the roadmap

[The latest Mac rehearsal](https://github.com/holmgr/unbound/blob/d830d37faf07201c562fe374d1ac30b665ac6365/docs/progress/issue-63.md#1-january-2027--m4--open-url-keyboard-validation) passed 37 native cases and four audits on follow-up. M4 remains on hold. Memory, signing, hardware, human assessment and integrated verification are still open.

**On adoption**, revise the governing documents, decisions 001–004, #62, affected issues and native blockers together. Use a separate kickoff decision to start Mac work. Retain #63 as the release decision with revised journeys, its existing evidence and the #22 obligations. Until then the current sequencing and scope remain in force.

| Keep on the Mac path | Change on adoption |
| --- | --- |
| First-use research #72 and signed export proof [#74](progress/issue-74.md) | Test import, destination and recovery. Remove the temporary-open comparison. Resolve private disclosure and file-only grant gaps before storage adoption. |
| Identity #75 and independent review #79 | Let #75 start after kickoff instead of waiting for #63. Put local privacy requirements from #77 into #75 and #79. Defer cloud-specific review and replica simulation #76. Require #74 and #75 for the local review. |
| Characterization #78, migration #80 and import #81–82 | After #75, run #78 alongside preparation for #79. Require both before #80. Require #72 and #80 before #81, then prove reopening in #82. |
| Private #83, recovery #87, list #89, export #90, conversion #91 and sources #92 | Start #83 after #81. The other paths follow #82. Follow #87 with the parts of #95–96 needed for acceptance and recovery. Revise #67 and #92 to cover explicit downloads and manual checks. |
| Ordinary rehearsal #94 and a smaller Mac release decision | Keep #94 after #87, #89, #90 and #91. Require #94, #83, #92, update recovery, batch intake and the upgrade checks for #63. Bring the corresponding accessibility and reliability tests from #106. Leave full #106 parity with Favorites and tags for later. |

**Outside this release** — Favorites, tags, collections, sync simulations, cloud sync, mobile, moves between libraries, share extensions, OCR, annotations and EPUB. Keep their existing dependencies separate. Revisit only when a concrete use case warrants the work.

**Release proof** — Update the [six journeys](testing/rehearsal.md) for file import and export, URL import offline, explicit update, failure recovery, Private and terminal replay. Change the [Standard scenes](../scripts/standard.py), driver scenarios and [audit groups](../scripts/ui_groups.py) alongside the views. Keep four audits covering empty Library, Import hover, URL entry and populated Library. Run focused checks throughout. On the release revision require Standard, all six Full lanes, signed install and upgrade, real authentication, performance, fidelity, Full Keyboard Access, both appearances and independent candidate review. Keep the M4 VoiceOver deferral scoped to M4 and preserve later VoiceOver trials. Distribution stays separate.

## Independent review of this revision

Three reviewers separately assessed the draft. Their findings led to these changes.

- **Reading experience** — Make deferred updates and rollback reachable from the document menu. Keep the passage visible on a failed save. Test a mixed batch with cancellation.
- **Data safety** — Reject stale update and deletion decisions. Require consent before replacing a changed legacy download.
- **Delivery** — Move local privacy requirements ahead of storage review. Separate fixture byte checks from signed export trials and verify deferred updates offline.

These were static reviews of the proposal. Storage and release reviews remain separate.
