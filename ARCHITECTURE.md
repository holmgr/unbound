# Unbound · engineering map

[PLAN.md](PLAN.md) owns scope and experience. [AGENTS.md](AGENTS.md) governs execution. [TESTING.md](TESTING.md) defines evidence. [GitHub issues](https://github.com/holmgr/unbound/issues) track work. [PROGRESS.md](PROGRESS.md) summarizes milestones and links to [verification records](docs/progress/). These accepted decisions define behavior from M0 onward. Their implementations still require validation. Supersede a decision explicitly if evidence changes it.

| Decision | Responsibility |
| --- | --- |
| [001 · Document lifecycle](docs/decisions/001-document-lifecycle.md) | Identity, progress, local replacement, acceptance and rollback |
| [002 · Private storage](docs/decisions/002-private-storage.md) | Session authority, encryption, durability and locking |
| [003 · Offline caching](docs/decisions/003-offline-caching.md) | Network permissions, eligibility, expiry, failure and eviction |
| [004 · Headless testing](docs/decisions/004-headless-testing.md) | Commands, isolation and real process restarts |

## Implementation boundaries

Use Swift 6 strict concurrency, SwiftUI, Observation where supported and targeted AppKit integration. Keep UI state on the main actor. Isolate refresh coordination and storage, bound parallel work and confine PDFKit objects to their processing context. Pass immutable Sendable values. Cancel work cooperatively between pages and transfers.

Keep source acquisition, revision storage, extraction, rendering, reading state and optional export independently testable. Inject a clock, transport and file store. Use the same window-bound revision for Reader, Original, search and export. Never persist scroll percentage as the sole reading position.

Start with one Swift package and separate app and development executable targets. SwiftUI and the driver submit typed commands to the same application layer. Check session authority before reading state or dispatching work. Return typed errors and explicit observable outcomes. A renderer receives only authorized blocks or original bytes for its window. Never make a global current document the source of truth.

Use SQLite for transactional metadata and immutable managed files for eligible linked bodies. Keep private records protected per 002. Use temporary schemas in M0. Before production, document migration, low-disk handling and crash recovery. Persist the minimum source provenance needed for a reliable link back to Original. Separate disposable text and indexes by scope, revision and extraction version.

**Conflict order** Locked sessions deny access first. Storage and reuse restrictions outrank pinning, history and refresh preferences. Within permitted content, preserve the displayed revision until explicit acceptance. Keep the ordinary session independent of private activity.

The [follow-on roadmap](PLAN.md#follow-on-work-after-the-reader-release-candidate) keeps direct access independent of managed import and local reading independent of sync. The current Mac store distinguishes file grants from cached linked bodies. Neither proves ownership of a saved copy. Characterize those records before changing identity, migration or retention. Keep mobile adapters, replica simulations and protected sync experiments outside the M4 app. Require independent review before adopting new persistence or authorization contracts.

## Saved PDFs

The reader automatically restores saved progress. It has no personal bookmark controls. A security-scoped bookmark grants read-only access to the original PDF and remains necessary for reopening. Keep historical catalog kind 6 readable in both scopes. Preserve its authenticated record context, recovery checks, publisher restrictions and removal semantics. No destructive migration accompanies feature retirement.

`WindowLibrary` keeps a query, source, ordering and selected document within one authorized window. Continue Reading uses the four most recently read documents across sources. Both surfaces use the focused saved position for the default revision. Browsing never changes that revision. Incomplete listings offer recovery without claiming a count for an unavailable source. A failed catalog recovery blocks both listings.

`LibraryDownload` queues visible covers within each window. A single renderer admits one request before it takes PDF bytes. Lock or cancellation withdraws waiting requests. Rows without eligible bytes can report their verified catalog status without waiting for artwork. A local cover comes only from the matching open snapshot. A linked cover uses the same eligible, verified bytes as the offline check.

Browsing never resolves a file grant, contacts a publisher or writes a thumbnail. The store invalidates a document's listing on removal or policy and body changes. A reused cell, expired grant or changed revision must discard late results. Lock also clears the search editor and per-window choices.

Forget PDF and Forget Link bind confirmation to the reviewing window’s authorization and a snapshot of the saved record and any legacy personal bookmarks. Compare the authenticated payloads again inside the deletion transaction, including on retry. A change requires a new review. Forget PDF also finishes queued warnings and compares the interrupted-save markers for that document. It reads the saved filename without resolving the grant or touching the source file.

All windows for one library share a store. Before forgetting a PDF, check those windows for unfinished progress or legacy edits to that document. Leave the owning window’s recovery controls intact. Reserve the document against new edits on the main actor through commit and notification, releasing it on every exit. Other files stay editable.

## Review follow-through

Both preimplementation reviews are incorporated in these rules. Multi-window closure and external replacement are covered by 001. Both renderer prototypes, private file staging and password fallback are gated by 002. Expiry and restricted revisions are covered by 003. Real relaunch tests are in 004. Extraction scores, controlled HTTPS, private evidence restrictions, conditional export checks and reference-work usability trials are in TESTING.md.
