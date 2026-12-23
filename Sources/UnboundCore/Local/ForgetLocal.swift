import Foundation

extension CatalogDatabase {
    /// These rows are shared by local and linked documents. Authenticate each
    /// value before removing only the destinations and save markers for this ID.
    func removeReferences(to destination: WindowDestination) throws {
        for windowID in try ids(.window) {
            guard let saved = try window(windowID) else { throw StorageFailure.corrupt }
            if saved.destination == destination { try remove(windowID, kind: .window) }
        }
        let document: UUID
        switch destination {
        case .local(let id), .linked(let id): document = id
        }
        if let bookmarks = try storedBookmarks(document) {
            guard bookmarks.source == destination else { throw StorageFailure.corrupt }
            try remove(document, kind: .bookmarks)
        }
        for marker in try ids(.recovery) where try recoveryDocument(marker) == document {
            try remove(marker, kind: .recovery)
        }
    }

    func recoveryDocument(_ marker: UUID) throws -> UUID {
        guard let data = try read(marker, kind: .recovery), data.count == 36,
            let id = UUID(uuidString: String(decoding: data, as: UTF8.self))
        else { throw StorageFailure.corrupt }
        return id
    }
}

extension LibraryStore {
    /// Never resolve a bookmark or touch a user file to forget it. Unavailable
    /// files must be just as removable as files the reader can still open.
    func eraseLocal(_ document: UUID, permit: SessionPermit) async throws {
        var committed = false
        do {
            let didCommit = { [checkpoint] in
                committed = true
                checkpoint(.committedRemoval)
            }
            try CatalogDatabase.transaction(files, .write, permit: permit, didCommit: didCommit) { db in
                _ = try db.local(document)
                try db.removeReferences(to: .local(document))
                try db.remove(document, kind: .local)
                checkpoint(.willCommitRemoval)
            }
        } catch {
            // A revocation after COMMIT denies the initiator without leaving
            // other authorized windows on a forgotten document.
            if committed { await changes.forgotLocal(document, in: self) }
            throw error
        }
        await changes.forgotLocal(document, in: self)
    }
}

extension WindowSession {
    public func forgetLocal(_ document: UUID, in store: LibraryStore) async throws {
        let grant = try permit()
        try await store.eraseLocal(document, permit: grant)
        try validate(grant)
    }
}
