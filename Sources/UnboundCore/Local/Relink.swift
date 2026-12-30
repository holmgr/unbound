import Foundation
import os

/// A displayed PDF can still scroll while a remembered file waits for
/// storage. A change before commit lets the transaction yield to that save.
struct FileResumeAttempt: Sendable {
    struct Superseded: Error {}

    @MainActor init() { outgoing = InputOrder(.restoreWindow) }

    let outgoing: InputOrder
    private(set) var retryCancelled = false
    private let superseded = OSAllocatedUnfairLock(initialState: false)

    func invalidate() { superseded.withLock { $0 = true } }

    // The writer shares the invalidation flag. Only the window decides
    // whether an uncommitted attempt can retry after saving its position.
    mutating func cancel() {
        invalidate()
        retryCancelled = true
    }

    func requireCurrent() throws {
        if superseded.withLock({ $0 }) { throw Superseded() }
    }
}

extension WindowSession {
    @discardableResult
    public func relinkLocal(
        _ document: UUID, to file: URL, in store: LibraryStore, using files: LocalFiles,
        restoring: Bool = false
    ) async throws -> ReadingSnapshot {
        try await relinkLocal(
            document, to: file, in: store, using: files, restoring: restoring, expecting: nil,
            identified: { _ in })
    }

    @discardableResult
    package func relinkLocal(
        _ document: UUID, to file: URL, in store: LibraryStore, using files: LocalFiles,
        restoring: Bool, expecting access: UUID?, identified: @MainActor (UUID) -> Void
    ) async throws -> ReadingSnapshot {
        let grant = try permit()
        try grant.require(store.scope)
        let ticket = try beginOpen()
        let window = restoring ? id : nil
        let record = try await duringOpen(ticket) { try await store.localFile(document, permit: grant) }
        try validate(grant)
        try requirePending(ticket)
        try Task.checkCancellation()
        if let access, record.access != access { throw ReadingError.stale }
        // A failed save can send this selection back through Try Again.
        // Preserve the grant the reader chose to replace before reading.
        identified(record.access)
        let request = try await duringOpen(ticket) {
            let snapshot = try await files.read(file, permit: grant)
            var request = try record.opening(snapshot, in: store, restoring: window)
            if request.revision == record.current {
                request.remembered?.renewedBookmark = try await files.makeBookmark(
                    for: snapshot.source, permit: grant)
            }
            return request
        }
        try validate(grant)
        return try await open(request, ticket: ticket)
    }
}

extension LibraryStore {
    /// Never change a grant until the source, saved page and access generation
    /// have been verified. Re-read inside the write to preserve concurrent edits.
    func resumeFile(_ request: OpenPDF, edit: ProgressEdit, attempt: FileResumeAttempt) throws -> UUID? {
        guard let source = request.local, let access = request.remembered, access.store === self,
            let file = edit.file, edit.document == request.document, edit.record.revision == request.revision,
            file.digest == source.digest, edit.intent == .restoreWindow
        else { throw ReadingError.stale }
        let committed = { [self] in
            if access.renewedBookmark != nil {
                changes.replacedLocal(edit.document, in: self, from: edit.permit)
            }
        }
        let renewed: UUID? = try CatalogDatabase.transaction(
            files, .write, permit: edit.permit, didCommit: committed
        ) { db in
            var latest = try file.document(for: edit, in: db)
            guard latest.access == access.generation else { throw ReadingError.stale }
            if let previous = access.historicalWindow {
                guard access.renewedBookmark == nil, latest.current != request.revision,
                    previous.id == edit.window, let saved = latest.history.windows[edit.window],
                    saved.revision == request.revision, saved.order == previous.order
                else { throw ReadingError.stale }
            } else {
                guard latest.current == request.revision else { throw ReadingError.stale }
            }
            if access.renewedBookmark != nil || access.historicalWindow != nil {
                let key = StoredFile.key(for: source.url)
                for other in try db.ids(.local) where other != latest.id {
                    guard try db.local(other).pathKey != key else { throw StorageFailure.conflict }
                }
                if let bookmark = access.renewedBookmark {
                    latest.pathKey = key
                    latest.name = source.url.lastPathComponent
                    latest.bookmark = bookmark
                    latest.access = UUID()
                    latest.lastRead = now()
                }
            }
            latest.history.record(edit, allowText: file.allowsCopy)
            try db.save(latest)
            try db.follow(edit)
            try attempt.requireCurrent()
            return access.renewedBookmark == nil ? nil : latest.access
        }
        checkpoint(.committedFileResume)
        return renewed
    }
}
