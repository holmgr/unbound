# Unbound · macOS implementation handoff

**PDFs, made for reading.** Open a local PDF or paste a link, start reading, and return to the same passage tomorrow, even on a train without Wi-Fi. Let the reader decide when to switch revisions. EPUB export is a secondary convenience.

Read [AGENTS.md](AGENTS.md) for the development and review rules. This plan supersedes the converter roadmap.

## What the first release must demonstrate

1. Open a local manual without importing it. Adjust typography, find a passage, inspect a diagram in the original PDF and return to that passage.
2. Open a public HTTPS PDF, pin it and wait for confirmation that it is available offline. Quit, disconnect, relaunch and resume in either view.
3. Reconnect after the publisher inserts a chapter. Keep reading the current revision while the app checks and downloads. Choose Later, then View Update. Resume at the same paragraph or get an honest recovery choice.
4. Repeat with a broken link, an interrupted download and a login page. None may silently replace a good copy. Show which revision is open, when it was last verified and how to retry.
5. Start in macOS Dark Mode. Open a private window, read a cached manual, switch apps and return. Confirm that no title or passage appears before device authentication. Unlock offline and resume at the same line.
6. Replay the reading, refresh and lock transitions from a terminal on a clean macOS CI worker without opening a window. A failed assertion must identify the failing step and provide a safe reproduction command.

Prioritize text-based, single-column books and reference manuals. Preserve figures, code, lists, headings and meaningful emphasis. For scans, equations, tables and ambiguous layouts, link directly to the affected original page. Never present incomplete extraction as complete. No required account, library import, cloud processing or background helper.

## Delivery sequence

Each milestone comprises several small commits. Demonstrate its exit criteria on a Mac before calling it complete. Review visual quality and accessibility throughout.

### 0 · Validate the architecture before building the library

Review the [milestone status](PROGRESS.md) and follow the [GitHub issue queue](https://github.com/holmgr/unbound/issues). Build disposable experiments using synthetic data. Follow the decisions indexed in [ARCHITECTURE.md](ARCHITECTURE.md) and measure against [TESTING.md](TESTING.md). Do not freeze a production schema or renderer until the relevant experiment passes.

1. Bootstrap the shared application layer and driver. Pin stable Xcode, use macOS 14 as the initial deployment floor, configure sandboxed app and package targets, shared schemes, test plans and macOS CI. Verify runner support for the floor or use a dedicated Mac. Record reproducible commands.
2. Build a paired reference manual fixture. Demonstrate one passage surviving typography changes, live dark appearance and a Reader → Original → Reader round trip. Run the same command sequence without a window where applicable.
3. Prototype TextKit 2 and WKWebView against the same hard cases. Compare typography, large-document scrolling, selection, VoiceOver, memory, search and restoration. Record the choice and tradeoffs. If using WebKit, render sanitized local content with scripts and external resource loads disabled. Test both candidates with protected input before choosing. Eliminate any that fail privacy, accessibility or fidelity. Among passing candidates prefer TextKit 2 unless measured reading quality or performance favors WebKit. Record the evidence in a new decision 005. If neither passes, fix the failing path before committing to one.
4. In a sandboxed prototype, stream a private manual, lock mid-transfer, force termination and inspect storage and restoration. Exercise real device authentication and two private sessions. Prove the large-document case before committing to the persistence path.
5. Exercise two-window acceptance, offline expiry, interrupted installation, true cold restart and network policy using temporary stores. Measure representative performance. Record findings, remaining risks and independent review in the [issue or pull request evidence file](docs/progress/).

**Exit** All M0 rows in the tracker have evidence. Production work can proceed on independently validated paths while unrelated checks are pending. A mock unlock cannot clear the hardware gate.

### 1 · Deliver progressive reading

- Assemble 20–30 licensed or synthetic fixtures with provenance, expected passages, reading order, page anchors and warnings. Include long books, mixed scans, recurring headers, ligatures, columns, diagrams and paired revisions with inserted, duplicated or deleted paragraphs. Reserve unseen samples.
- Extract positioned content with PDFKit and Core Graphics into semantic blocks with page, bounds and text ranges. Preserve genuine hyphens and hard breaks. Process the visible region first and refine later pages without moving the viewport.

**Exit** A fresh checkout builds and tests. One real manual opens progressively, maps a selected passage to its PDF page and flags a page it cannot reconstruct. Record quality and timing baselines. CI replays the first fixture without a GUI, verifies denied reads when locked and renders a separate light/dark UI smoke test.

### 2 · Make local and private reading excellent

- Deliver the appearance contract and [private window policy](docs/decisions/002-private-storage.md), including real device authentication, protected storage, locking and safe restoration. Test an ordinary window alongside a private one.

- Support Finder, drag and drop and File → Open (⌘O). Show Reader by default where supported. Provide Original via PDFKit from day one. Preserve the visible passage through mode changes, resizing and typography edits.
- Offer New York or another system serif, sans serif, adjustable type size, measure and line spacing, light, paper, sepia and dark appearances, native fullscreen and quiet controls. Provide chapter navigation, ⌘F search, native selection and copy.
- Save position per revision and window and restore on relaunch. Monitor user-selected files for moves and external replacement through coordinated file access. Recover stale file-access bookmarks with a relink action. Never modify originals.

**Exit** A keyboard-only reader can open, customize, search, inspect the original and resume the same passage after quitting. Local reading makes no network requests. Cold launch and live theme changes are flash-free. A locked private window reveals no content or metadata, including through accessibility.

### 3 · Link a PDF and make it dependable offline

- Route File → Open URL… (⇧⌘O), welcome-window paste, Safari drops and .webloc files through one validation flow. Show the source host and offer cancellation, retry and actionable errors.
- Implement the [offline contract](docs/decisions/003-offline-caching.md). Add manual refresh (⌘R), automatic checks on open and roughly daily while running, subject to policy and user preferences. Distinguish checking, offline ready, offline with an unverified copy, update ready and action required.
- Provide minimal recent and pinned lists, last successful check, offline status, storage usage, per-document update preferences and removal. Keep direct opening independent of the library.

**Exit** The linked journeys pass against a controlled server, including cold offline relaunch and locking during refresh. Private sources make no new requests while locked. If offline storage is unavailable, the UI explains why before the reader relies on it.

### 4 · Protect reading state and prepare the reader release

- Feature the latest saved PDF in Continue Reading and keep three more actions visible during compact recovery. Use a searchable Library list with source filters, last-read and title sorting, and per-window return to the same document. Show saved positions and on-demand previews only for authorized content. Keep previews in memory. See [issue 42](https://github.com/holmgr/unbound/issues/42).
- Resume saved PDFs automatically and refine position recovery after revision changes. Keep personal bookmarks out of scope. Show a previous revision when available. Make rollback explicit. Preserve unresolved anchors and avoid silently attaching them to similar text.
- Observe first-time readers opening a URL, going offline, accepting an update and recovering from failure. Repair friction, retest and complete the release checks in [TESTING.md](TESTING.md).
- Integrate the supplied [Unbound icon](Branding/README.md) from M0. Verify the layered build and raster fallback separately at small Dock sizes and across supported appearances.

**Exit** Produce a release candidate independently of export. Publication requires explicit authorization. Verify automatic resume, accessibility, offline status and recovery on the signed build. Defer live VoiceOver trials to [#56](https://github.com/holmgr/unbound/issues/56). Full Keyboard Access, protected accessibility-state checks and all four automated audits remain release requirements.

### Personal use during development

Keep the installed reader independent of branch builds. The [shared scheme](docs/testing/app.md#build-and-launch) uses the development sandbox for both Run and optimized Profile, and a disposable library for Test. Keep Archive on the personal identity. Prepare [personal builds](docs/testing/app.md#prepare-a-personal-copy) from a checked main revision and leave installation explicit. A local archive does not clear the signed upgrade or authentication gates.

## Follow-on work after the reader release candidate

Use [roadmap #62](https://github.com/holmgr/unbound/issues/62) and its GitHub dependencies to choose work. The [Mac release decision](https://github.com/holmgr/unbound/issues/63) requires the six journeys, hardware and human evidence, the verification lanes and an independent review on the integrated candidate. Keep it open if any required proof is missing. During M4, allow only the [portability assessment](https://github.com/holmgr/unbound/issues/46) and [isolated research](https://github.com/holmgr/unbound/issues/64) alongside Mac release work.

After #63 passes, start three workstreams in parallel.

- Define [saved PDF identity](https://github.com/holmgr/unbound/issues/75) and characterize the existing stores. Preserve direct opening and references. Save an independent, lossless copy only when requested. Preserve reader control over revisions.
- Begin [native mobile preparation](https://github.com/holmgr/unbound/issues/47) once #46 also passes. Keep reading offline on Mac, iPhone and iPad independent of iCloud.
- Exercise [replica recovery](https://github.com/holmgr/unbound/issues/76) and [private sync](https://github.com/holmgr/unbound/issues/77) locally. Keep iCloud optional. Give Private the same reading and organizational features behind local authentication. Require explicit consent, device enrollment and end-to-end protection for private sync.

Keep the following extensions deferred unless requested separately.

### 5 · Extend reference reading

Add synchronized split view using source anchors, then highlights, notes and navigable revision history. Test ambiguous passages and retain access to unresolved notes. Evaluate revision comparison and local Vision OCR separately. Gate OCR by language, accuracy, latency and memory. Avoid duplicating an existing text layer.

**Exit** Selected extensions pass relevant reading, recovery, privacy and accessibility checks. Verify note durability through lock and revision changes when notes ship.

### 6 · Offer EPUB export

Export the selected revision on explicit request. Reuse semantic blocks to produce reflowable EPUB 3 with navigation, metadata, images and reader-controlled styles. Warn about unsupported content before export. Write to a user-approved destination, validate staging and publish without overwriting existing files. Export errors must leave reading state intact.

**Exit** EPUBCheck passes, required passages and images survive, and Apple Books and a second reader display the result correctly. Consider batch folder export later. Never require EPUB generation to open, cache or read a PDF.

## Appearance contract

Follow macOS by default. Offer System, Light and Dark for the whole app. Reader paper and sepia palettes are independent, explicit reading preferences. Show their effect in a preview. Persist the choice and apply it before drawing the first frame, including restored and locked windows.

- Define semantic surfaces, text, links, highlights, selection, separators and focus colors. Apply them to the reader, sidebar, library, sheets, search, update banners, lock screen and future comments. Check ordinary text at 4.5:1 contrast and large text and meaningful controls at 3:1 or better.
- In Dark Reader, use a dark canvas with soft light text. Keep illustrations color-accurate. Give transparent diagrams a legible backing. Original preserves PDF colors with dark surroundings. Offer an optional display-only page dimmer for bright PDFs. Never alter source bytes or exported colors.
- Test cold launch, live system switches, explicit overrides, Increase Contrast, selection, loading and failures. Avoid a white flash during initial rendering or unlock. Preserve position and focus. Review paired screenshots and a transition recording on a real display.

Follow the [Apple Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines/). Prefer system menus, standard shortcuts, semantic colors and native window behavior. Review focus, VoiceOver reading order, keyboard navigation, contrast, reduced motion, narrow windows, long names and right-to-left layouts. Keep status indicators quiet and legible without color. Readers should always know whether they can close the app and reopen the document offline.

## Verification during M4

Run the [standard suite](TESTING.md#ci-lanes) locally and as the sole required PR suite. Agents run [local PR verification](TESTING.md#maintainer-run-pr-verification) for trusted Unbound branches on an awake Mac, even when locked. Forks use hosted macOS. Select [local native and app checks](TESTING.md#requested-native-coverage) for affected changes. The [hosted cutover](TESTING.md#hosted-cutover) requires owner acceptance that startup, profile isolation, icon and archive failures can reach main. Before release, manually dispatch Full verification on main and match the logged SHA to the exact candidate. Require all six lanes, including every native case, all four audits, optimized tests and sanitizers. Keep hardware, signing, privacy and manual release evidence separate.

## Definition of done

Meet the milestone exit and the [verification gates](TESTING.md), including UI polish, maintainability, privacy and documented exceptions. Append evidence and the next action to the [issue or pull request file](docs/progress/) using the [tracker rules](PROGRESS.md#append-only-evidence-log). Update the tracker when milestone status or a release gate changes.
