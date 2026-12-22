import Foundation

extension WindowSession {
    @discardableResult
    public func relinkLocal(
        _ document: UUID, to file: URL, in store: LibraryStore, using files: LocalFiles,
        restoring: Bool = false
    ) async throws -> ReadingSnapshot {
        let grant = try permit()
        try grant.require(store.scope)
        let ticket = try beginOpen()
        let window = restoring ? id : nil
        let request = try await duringOpen(ticket) {
            let record = try await store.localFile(document, permit: grant)
            let snapshot = try await files.read(file, permit: grant)
            var request = try record.opening(snapshot, in: store, restoring: window)
            guard request.revision == record.current else { throw LocalFailure.changed }
            request.remembered?.renewedBookmark = try await files.makeBookmark(
                for: snapshot.source, permit: grant)
            return request
        }
        try validate(grant)
        return try await open(request, ticket: ticket)
    }
}

extension LibraryStore {
    /// Never change a grant until the source, saved page and access generation
    /// have been verified. Re-read inside the write to preserve concurrent edits.
    func relink(_ request: OpenPDF, bookmark: Data, permit: SessionPermit) throws {
        guard let source = request.local, let access = request.remembered, access.store === self else {
            throw ReadingError.stale
        }
        try CatalogDatabase.transaction(files, .write, permit: permit) { db in
            var latest = try db.local(request.document)
            guard latest.access == access.generation, latest.current == request.revision,
                latest.revisions[request.revision] == source.digest
            else { throw ReadingError.stale }
            let key = StoredFile.key(for: source.url)
            for other in try db.ids(.local) where other != latest.id {
                guard try db.local(other).pathKey != key else { throw StorageFailure.conflict }
            }
            latest.pathKey = key
            latest.name = source.url.lastPathComponent
            latest.bookmark = bookmark
            latest.access = UUID()
            latest.lastRead = now()
            try db.save(latest)
        }
    }
}
