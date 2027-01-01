# Unbound · engineering map

[PLAN.md](PLAN.md) owns scope and experience. [AGENTS.md](AGENTS.md) governs execution. [TESTING.md](TESTING.md) defines evidence. [GitHub issues](https://github.com/holmgr/unbound/issues) track work. [PROGRESS.md](PROGRESS.md) summarizes milestones and links to [verification records](docs/progress/). These accepted decisions define behavior from M0 onward. Their implementations still require validation. Supersede a decision explicitly if evidence changes it.

| Decision | Responsibility |
| --- | --- |
| [001 · Document lifecycle](docs/decisions/001-document-lifecycle.md) | Managed copies, progress, acceptance, rollback and deletion |
| [002 · Private storage](docs/decisions/002-private-storage.md) | Session authority, encryption, durability and locking |
| [003 · Download and update](docs/decisions/003-offline-caching.md) | Explicit downloads, offline imports and manual checks |
| [004 · Headless testing](docs/decisions/004-headless-testing.md) | Commands, isolation and real process restarts |

## Implementation boundaries

Use Swift 6 strict concurrency, SwiftUI, Observation where supported and targeted AppKit integration. Keep UI state on the main actor. Isolate refresh coordination and storage, bound parallel work and confine PDFKit objects to their processing context. Pass immutable Sendable values. Cancel work cooperatively between pages and transfers.

Keep source acquisition, revision storage, extraction, rendering and reading state independently testable. Inject a clock, transport and file store. Use the same window-bound revision for Reader, Original and search. Never persist scroll percentage as the sole reading position.

Start with one Swift package and separate app and development executable targets. SwiftUI and the driver submit typed commands to the same application layer. Check session authority before reading state or dispatching work. Return typed errors and explicit observable outcomes. A renderer receives only authorized blocks or original bytes for its window. Never make a global current document the source of truth.

## Library-first storage

Use SQLite for transactional metadata and immutable managed files for imported PDFs. Keep one stable document identity within an authorized collection. The file picker and a user-requested download both supply verified bytes to the same ordinary Library import command. Use separate authenticated commands for local moves in both directions under [decision 002](docs/decisions/002-private-storage.md). Store one optional source separately from the copy. Track the default revision, one pending offer and each window’s displayed revision. Reader and Original follow the displayed revision. Preserve its exact bytes. Neither collection exposes an export operation. Never use a path, URL or digest as identity or infer ownership from a match.

The [adopted order](docs/library-first-plan.md#mac-release-dependencies) requires characterization and independent review before adopting the new store. Protect imported copies, previous editions, in-use files, pending updates and Recently Deleted from cache eviction. Separate rebuildable indexes by collection, revision and extraction version. Require consistent restore including committed WAL data, exclusive writer authority, isolation from old builds and recovery after interruption. Never assume a body absent from the legacy catalog is disposable.

**Conflict order** — Lock takes precedence. Check authorization and the reviewed record again at commit. A stale operation cannot reopen, replace or erase a restored document. A failed source check cannot remove an imported copy. Cloud, mobile and extension contracts are deferred.

## One-time pre-release break

Follow the [fresh-start decision](docs/library-first-plan.md#start-with-a-fresh-library). Use separate storage roots, private Keychain identity, preferences for document state and window restoration identifiers. Do not open or delete pre-transition data. Never replay old file grants, restore old windows or scan old downloads. Remove temporary reading, remembered-file, legacy bookmark and cache-specific paths at cutover. Importing an original again creates a new document.

## Saved PDFs

Keep one store per collection across windows. Bind destructive consent to the reviewed record and authorizing session. Reject changes since confirmation, including on retry. Recheck authorization and deletion generation at commit. Prevent pending writes, stale confirmations and delayed results from resurrecting a removed item. Pause on corrupt or unknown data. Require backup and restore and protected removal tests for the new store.

## Library presentation

Preserve query, sorting, selected row, scroll and focus in the authorized window. Use the focused reader’s intentional navigation to order the single list by last read. Browsing and imports create no reading activity. Keep authorized previews in memory, discard late results and clear editors, accessibility values and selection on lock.

## Review follow-through

Require independent review #79 before adopting storage or authorization and a separate review before the release decision. Verify real relaunch, controlled HTTPS, private handling, revision fidelity and accessibility under [TESTING.md](TESTING.md).
