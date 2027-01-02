# Unbound · Mac product and release plan

**Import a PDF effortlessly. Enjoy reading it. Come back to the same passage.**

The owner adopted the [library-first plan](docs/library-first-plan.md) on 1 January 2027. It defines the interaction, storage and implementation order. Use the [task guidance in AGENTS.md](AGENTS.md#choose-what-to-read) and [roadmap #62](https://github.com/holmgr/unbound/issues/62) for dependencies. The release remains on hold. Current builds still support the earlier workflows while replacements are developed.

**Library → Reader → Library** in the same window. Unlock Private in the sidebar. Follow the [frozen Mac design](docs/library-first-plan.md#frozen-mac-design) with one searchable list ordered by last read, one document menu, Settings and short dialogs. Every new PDF enters ordinary Library. Organize it later with Make Private or Remove from Private. A public HTTPS URL supplies a download and one optional update source. Reading is local. Check for Updates is explicit. Favor fewer actions, reliable offline use and polished native controls.

**One-time pre-release break.** Start with a fresh library. Do not migrate or erase the old library, cache, grants, private keys or reading state. Readers import PDFs again or download fresh copies. Use separate storage, restoration and key identities. Keep the new library durable across launches and subsequent compatible upgrades.

**Keep originals outside Unbound.** Preserve each owned PDF revision byte for byte for offline reading. Defer export from both Library and Private. Explain that readers should retain independent copies, including downloads. A URL may disappear.

## What the first release must demonstrate

1. Import a local manual, adjust typography, find a passage, inspect a diagram in Original and return. Compare the stored PDF with the fixture byte for byte. Remove the disposable original and resume offline.
2. Import from URL, quit, disconnect and resume in either view. Removing the source leaves the copy and reading position intact.
3. Check manually after the publisher inserts a chapter. Choose Later, restart offline, Review Update and accept in one window. Recover the passage, keep the other window stable and restore the previous PDF.
4. Repeat with a broken link, an interrupted download and a login page. Preserve the last good copy, explain the failure and offer retry.
5. In Dark Mode import a manual into Library, use Make Private, unlock and read, switch apps and return. Reveal nothing before authentication. Unlock offline and resume at the same line.
6. Replay reading, import, update and lock transitions from a terminal on a clean macOS worker. A failed assertion must identify the step and provide a safe reproduction command.

Prioritize text-based, single-column books and reference manuals. Preserve figures, code, lists, headings and meaningful emphasis. For scans, equations, tables and ambiguous layouts, link directly to the affected original page. Never present incomplete extraction as complete. No required account, cloud processing or background helper.

## Delivery sequence

Continue [walkthrough](docs/library-first-plan.md#build-in-this-order) validation in #72. Identity #75 and characterization #78 are complete. Independent review #79 is complete. The approved design, automated walkthrough and offline storage checks permit isolated #81 using disposable profiles. Keep app entry points unchanged. Require signed #80 isolation and recovery before production activation in #135 and human #72 validation on the working reader before release in #63. Prove import, resume, Private, recovery and local moves #105 before the [integrated switch](https://github.com/holmgr/unbound/issues/135) and release decision #63.

M0–M4 below describe the evidence required on the resulting Mac candidate. Keep prior results as baselines. Demonstrate each affected journey on the new implementation before calling it complete.

### 0 · Validate the architecture before building the library

Review the [milestone status](PROGRESS.md) and follow the [GitHub issue queue](https://github.com/holmgr/unbound/issues). Build disposable experiments using synthetic data. Follow the decisions indexed in [ARCHITECTURE.md](ARCHITECTURE.md) and measure against [TESTING.md](TESTING.md). Do not freeze a production schema or renderer until the relevant experiment passes.

1. Bootstrap the shared application layer and driver. Pin stable Xcode, use macOS 14 as the initial deployment floor, configure sandboxed app and package targets, shared schemes, test plans and macOS CI. Verify runner support for the floor or use a dedicated Mac. Record reproducible commands.
2. Build a paired reference manual fixture. Demonstrate one passage surviving typography changes, live dark appearance and a Reader → Original → Reader round trip. Run the same command sequence without a window where applicable.
3. Prototype TextKit 2 and WKWebView against the same hard cases. Compare typography, large-document scrolling, selection, VoiceOver, memory, search and restoration. Record the choice and tradeoffs. If using WebKit, render sanitized local content with scripts and external resource loads disabled. Test both candidates with protected input before choosing. Eliminate any that fail privacy, accessibility or fidelity. Among passing candidates prefer TextKit 2 unless measured reading quality or performance favors WebKit. Record the evidence in a new decision 005. If neither passes, fix the failing path before committing to one.
4. In a sandboxed prototype, stream a private manual, lock mid-transfer, force termination and inspect storage and restoration. Exercise real device authentication and two private sessions. Prove the large-document case before committing to the persistence path.
5. Exercise two-window acceptance, offline import, interrupted installation, true cold restart and network policy using temporary stores. Measure representative performance. Record findings, remaining risks and independent review in the [issue or pull request evidence file](docs/progress/).

**Exit** All M0 rows in the tracker have evidence. Production work can proceed on independently validated paths while unrelated checks are pending. A mock unlock cannot clear the hardware gate.

### 1 · Deliver progressive reading

- Assemble 20–30 licensed or synthetic fixtures with provenance, expected passages, reading order, page anchors and warnings. Include long books, mixed scans, recurring headers, ligatures, columns, diagrams and paired revisions with inserted, duplicated or deleted paragraphs. Reserve unseen samples.
- Extract positioned content with PDFKit and Core Graphics into semantic blocks with page, bounds and text ranges. Preserve genuine hyphens and hard breaks. Process the visible region first and refine later pages without moving the viewport.

**Exit** A fresh checkout builds and tests. One real manual opens progressively, maps a selected passage to its PDF page and flags a page it cannot reconstruct. Record quality and timing baselines. CI replays the first fixture without a GUI, verifies denied reads when locked and renders a separate light/dark UI smoke test.

### 2 · Make local and private reading excellent

- Apply the appearance contract and [private storage policy](docs/decisions/002-private-storage.md). Authenticate per window, protect private writes from the first byte and lock when leaving Private. Ordinary windows stay usable.
- Support File → Import PDFs (⌘O), Finder, drag and drop. Show Reader by default where supported and Original via PDFKit. Keep the visible passage through mode changes, resizing and typography edits.
- Offer adjustable text size, reset, System, Light and Dark, native fullscreen and quiet controls. Defer additional typography and palette controls. Provide chapter navigation, ⌘F search, native selection and copy.
- Save position per revision and window. Imported copies retain no access grant to the original. Never modify originals.

**Exit** A keyboard-only reader can import, customize, search, inspect the original and resume after quitting. Cold launch and theme changes are flash-free. A locked collection reveals nothing, including through accessibility.

### 3 · Download and update PDFs

Route Import from URL (⇧⌘O), paste, Safari drops and .webloc files through the [download contract](docs/decisions/003-offline-caching.md). Identify ordinary Library without a destination chooser. Check manually, stage changes separately and support Update or Later. Never require revalidation of an imported copy. Leave pre-transition data alone.

**Exit** The URL journeys pass against a controlled server, including restart offline, cancellation, rollback, stale offers and lock during a transfer. Private makes no requests while locked.

### 4 · Prepare the library-first Mac candidate

- Preserve search, focus and row identity on return to Library. Ten new papers must leave the current book first in the list. Keep authorized previews in memory.
- Verify a fresh start on app upgrade, one cancellable batch, exact revision retention, Undo, Restore, permanent removal and two-window recovery. Preserve unresolved anchors. Keep personal bookmarks out of scope.
- Observe first-time readers, repair friction, retest and complete [verification](TESTING.md). Verify the [icon](Branding/README.md) and raster fallback at small Dock sizes and across appearances.

**Exit** All six journeys and the integrated evidence pass on the signed candidate, with independent review. Defer live M4 VoiceOver release trials to [#56](https://github.com/holmgr/unbound/issues/56). Keep Full Keyboard Access, protected accessibility-state checks and all four automated audits. Publication requires explicit authorization.

### Personal use during development

Keep the installed reader independent of branch builds. The [shared scheme](docs/testing/app.md#build-and-launch) uses the development sandbox for both Run and optimized Profile, and a disposable library for Test. Keep Archive on the personal identity. Prepare [personal builds](docs/testing/app.md#prepare-a-personal-copy) from a checked main revision and leave installation explicit. A local archive does not clear the signed upgrade or authentication gates.

## Follow-on work after the reader release candidate

Revisit only when prioritized after #63. Resume PDF export research #74 before considering #90. Reassess retrieval before promoting Unbound as the sole home for PDFs. Defer automatic polling, manual replacement, a version browser, Favorites, tags, collections, moves of previously synced items, mobile, share extensions and sync. Keep the wider #106 acceptance separate. Local reading must stay independent of iCloud. Any future private sync needs explicit consent, device enrollment, end-to-end protection and independent review.

### 5 · Extend reference reading

Add synchronized split view using source anchors, then highlights, notes and navigable revision history. Test ambiguous passages and retain access to unresolved notes. Evaluate revision comparison and local Vision OCR separately. Gate OCR by language, accuracy, latency and memory. Avoid duplicating an existing text layer.

**Exit** Selected extensions pass relevant reading, recovery, privacy and accessibility checks. Verify note durability through lock and revision changes when notes ship.

### 6 · Offer EPUB export

Export the selected revision on explicit request. Reuse semantic blocks to produce reflowable EPUB 3 with navigation, metadata, images and reader-controlled styles. Warn about unsupported content before export. Write to a user-approved destination, validate staging and publish without overwriting existing files. Export errors must leave reading state intact.

**Exit** EPUBCheck passes, required passages and images survive, and Apple Books and a second reader display the result correctly. Consider batch folder export later. Never require EPUB generation to open, cache or read a PDF.

## Appearance contract

Follow macOS by default. Offer System, Light and Dark for the whole app. Reader can independently select System, Light or Dark in Appearance. Defer paper and sepia. Persist the choice and apply it before drawing the first frame, including restored and locked windows.

- Define semantic surfaces, text, links, highlights, selection, separators and focus colors. Apply them to the reader, sidebar, library, sheets, search, update banners, lock screen and future comments. Check ordinary text at 4.5:1 contrast and large text and meaningful controls at 3:1 or better.
- In Dark Reader, use a dark canvas with soft light text. Keep illustrations color-accurate. Give transparent diagrams a legible backing. Original preserves PDF colors with dark surroundings. Offer an optional display-only page dimmer for bright PDFs. Never alter source bytes.
- Test cold launch, live system switches, explicit overrides, Increase Contrast, selection, loading and failures. Avoid a white flash during initial rendering or unlock. Preserve position and focus. Review paired screenshots and a transition recording on a real display.

Follow the [Apple Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines/). Prefer system menus, standard shortcuts, semantic colors and native window behavior. Review focus, VoiceOver reading order, keyboard navigation, contrast, reduced motion, narrow windows, long names and right-to-left layouts. Keep status indicators quiet and legible without color. Readers should always know whether they can close the app and reopen the document offline.

## Verification during M4

Run the [standard suite](TESTING.md#ci-lanes) locally and as the sole required PR suite. Agents run [local PR verification](TESTING.md#maintainer-run-pr-verification) for trusted Unbound branches on an awake Mac, even when locked. Forks use hosted macOS. Select [local native and app checks](TESTING.md#requested-native-coverage) for affected changes. The [hosted cutover](TESTING.md#hosted-cutover) requires owner acceptance that startup, profile isolation, icon and archive failures can reach main. Before release, manually dispatch Full verification on main and match the logged SHA to the exact candidate. Require all six lanes, including every native case, all four audits, optimized tests and sanitizers. Keep hardware, signing, privacy and manual release evidence separate.

## Definition of done

Meet the milestone exit and the [verification gates](TESTING.md), including UI polish, maintainability, privacy and documented exceptions. Append evidence and the next action to the [issue or pull request file](docs/progress/) using the [tracker rules](PROGRESS.md#append-only-evidence-log). Update the tracker when milestone status or a release gate changes.
