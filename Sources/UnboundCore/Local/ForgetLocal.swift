import CryptoKit
import Foundation

package struct PendingLocalEdits: Error {}

/// One window's review of the saved file, bookmarks and interrupted saves it would lose.
public struct LocalRemoval: Sendable {
    public let document: UUID
    public var name: String? { (try? permit.check()) == nil ? nil : filename }
    fileprivate let filename: String
    fileprivate let store: LibraryStore
    fileprivate let permit: SessionPermit
    fileprivate let version: LocalVersion
}

private struct LocalVersion: Equatable, Sendable {
    let records: Data
    let interruptions: Set<UUID>
}

extension CatalogDatabase {
    // Hash the authenticated payloads as stored. Re-encoding the revision
    // history could change dictionary order even without a new edit.
    fileprivate func localVersion(_ id: UUID) throws -> LocalVersion {
        guard let data = try read(id, kind: .local) else { throw StorageFailure.notFound }
        var version = Data(SHA256.hash(data: data))
        if let marks = try read(id, kind: .bookmarks) {
            version.append(contentsOf: SHA256.hash(data: marks))
        }
        return LocalVersion(records: version, interruptions: try recoveryMarkers(for: id))
    }

    private func recoveryMarkers(for document: UUID) throws -> Set<UUID> {
        try Set(ids(.recovery).filter { try recoveryDocument($0) == document })
    }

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
        for marker in try recoveryMarkers(for: document) {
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
    fileprivate func reviewLocalRemoval(_ document: UUID, permit: SessionPermit) throws -> LocalRemoval {
        try CatalogDatabase.transaction(files, .read, permit: permit) { db in
            let file = try db.local(document)
            return LocalRemoval(
                document: document, filename: file.name, store: self, permit: permit,
                version: try db.localVersion(document))
        }
    }

    /// Never resolve a bookmark or touch a user file to forget it. Unavailable
    /// files must be just as removable as files the reader can still open.
    fileprivate func eraseLocal(_ removal: LocalRemoval) async throws {
        let document = removal.document
        let permit = removal.permit
        var committed = false
        do {
            let didCommit = { [checkpoint] in
                committed = true
                checkpoint(.committedRemoval)
            }
            try CatalogDatabase.transaction(files, .write, permit: permit, didCommit: didCommit) { db in
                guard try db.localVersion(document) == removal.version else { throw ReadingError.stale }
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
    public func reviewLocalRemoval(_ document: UUID, in store: LibraryStore) async throws -> LocalRemoval {
        let grant = try permit()
        try grant.require(store.scope)
        guard await store.finishWarnings() else { throw StorageFailure.unavailable }
        try validate(grant)
        let removal = try await store.reviewLocalRemoval(document, permit: grant)
        try validate(grant)
        return removal
    }

    public func confirmRemoval(_ removal: LocalRemoval) async throws {
        try validate(removal.permit)
        let changes = removal.store.changes
        try changes.beginLocalRemoval(removal.document, in: removal.store)
        defer { changes.endLocalRemoval(removal.document) }
        // A peer may have locked with an unfinished edit since the review.
        guard await removal.store.finishWarnings() else { throw StorageFailure.unavailable }
        try validate(removal.permit)
        try await removal.store.eraseLocal(removal)
        try validate(removal.permit)
    }
}
