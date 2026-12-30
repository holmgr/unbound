import CryptoKit
import Foundation
import os

/// A catalog entry grants no direct access to either a source URL or bookmark bytes.
public struct RememberedFile: Identifiable, Sendable {
    public let id: UUID
    public let revision: UUID
    fileprivate let readDate: Date
    public var lastRead: Date {
        (try? permit.check()) != nil && lifetime.isCurrent ? readDate : .distantPast
    }
    public var name: String { (try? permit.check()) == nil ? "" : filename }
    public var position: SavedPosition? { (try? permit.check()) != nil && lifetime.isCurrent ? saved : nil }
    let permit: SessionPermit
    package let lifetime: ListingLifetime
    package let accessGeneration: UUID
    fileprivate let filename: String
    fileprivate let saved: SavedPosition?

    /// Two windows can share a listing lifetime without sharing authorization.
    package func isAuthorized(by grant: SessionPermit) -> Bool {
        permit === grant && (try? permit.check()) != nil
    }

    fileprivate init(_ stored: StoredFile, permit: SessionPermit, lifetime: ListingLifetime) {
        id = stored.id
        revision = stored.current
        accessGeneration = stored.access
        readDate = stored.lastRead
        self.permit = permit
        self.lifetime = lifetime
        filename = stored.name
        saved = stored.history.position(for: stored.current)
    }
}

struct LocalAccess: Sendable {
    let store: LibraryStore
    let generation: UUID
    var renewedBookmark: Data?
    // A selected older copy restores just this window. It cannot replace
    // the bookmark for the edition the Library now opens.
    var historicalWindow: (id: UUID, order: InputOrder)?
}

/// Local revisions own reading state and a digest, never a body. A replacement at
/// the same path must not silently acquire the previous file's reading position.
struct StoredFile: Codable, Sendable {
    let id: UUID
    var access = UUID()
    var name: String
    var pathKey: Data
    var bookmark: Data
    var current: UUID
    var revisions: [UUID: Data]
    var history = ReadingHistory()
    var lastRead: Date

    static func key(for url: URL) -> Data {
        Data(SHA256.hash(data: Data(url.standardizedFileURL.path.utf8)))
    }

    func validate() throws {
        guard !name.isEmpty, name.utf8.count <= 1024, !name.contains("/"),
            !bookmark.isEmpty, bookmark.count <= LocalFiles.maximumBookmarkBytes,
            pathKey.count == 32, revisions[current] != nil,
            revisions.values.allSatisfy({ $0.count == 32 }),
            history.focused.allSatisfy({ $0.key == $0.value.revision && revisions[$0.key] != nil }),
            history.windows.values.allSatisfy({ revisions[$0.revision] != nil })
        else { throw StorageFailure.corrupt }
    }

    func opening(_ snapshot: LocalSnapshot, in store: LibraryStore, restoring window: UUID?) throws -> OpenPDF
    {
        let saved = window.flatMap { history.windows[$0] } ?? history.focused[current]
        let revision = saved?.revision ?? current
        guard revisions[revision] == snapshot.source.digest else { throw LocalFailure.changed }
        if let saved, !saved.style.isValid { throw StorageFailure.corrupt }
        var request = OpenPDF(
            data: snapshot.bytes, document: id, revision: revision,
            position: saved?.passage.position, mode: saved?.mode)
        request.local = snapshot.source
        request.style = saved?.style
        request.remembered = LocalAccess(store: store, generation: access)
        if revision != current {
            guard let window, let saved = history.windows[window], saved.revision == revision else {
                throw ReadingError.stale
            }
            request.remembered?.historicalWindow = (window, saved.order)
        }
        return request
    }
}

extension CatalogDatabase {
    func local(_ id: UUID) throws -> StoredFile {
        guard let payload = try read(id, kind: .local) else { throw StorageFailure.notFound }
        guard let file = try? JSONDecoder().decode(StoredFile.self, from: payload), file.id == id
        else { throw StorageFailure.corrupt }
        try file.validate()
        return file
    }

    func save(_ file: StoredFile) throws {
        try file.validate()
        guard let payload = try? JSONEncoder().encode(file) else { throw StorageFailure.corrupt }
        try put(payload, id: file.id, kind: .local)
    }
}

extension LibraryStore {
    public func localItems(permit: SessionPermit) throws -> [RememberedFile] {
        try CatalogDatabase.transaction(files, .read, permit: permit) { db in
            try db.ids(.local).map { id in
                try Task.checkCancellation()
                return RememberedFile(try db.local(id), permit: permit, lifetime: changes.lifetime(for: id))
            }.sorted {
                $0.readDate == $1.readDate ? $0.id.uuidString < $1.id.uuidString : $0.readDate > $1.readDate
            }
        }
    }

    package func updatingPosition(of entry: RememberedFile) throws -> RememberedFile {
        let current = try localFile(entry.id, permit: entry.permit)
        guard current.current == entry.revision else { throw ReadingError.stale }
        guard entry.lifetime.isCurrent else { throw ReadingError.stale }
        return RememberedFile(current, permit: entry.permit, lifetime: entry.lifetime)
    }

    func remember(
        _ source: LocalSource, bookmark: Data, edit: ProgressEdit, allowText: Bool,
        receipt: RegistrationReceipt
    ) throws -> UUID {
        let committed = {
            self.checkpoint(.willConfirmFileRegistration)
            receipt.confirm()
            self.checkpoint(.committedFileRegistration)
        }
        return try CatalogDatabase.transaction(files, .write, permit: edit.permit, didCommit: committed) {
            db in
            let key = StoredFile.key(for: source.url)
            for id in try db.ids(.local) {
                guard id != edit.document, try db.local(id).pathKey != key else {
                    throw StorageFailure.conflict
                }
            }
            var record = StoredFile(
                id: edit.document, name: source.url.lastPathComponent, pathKey: key, bookmark: bookmark,
                current: edit.record.revision, revisions: [edit.record.revision: source.digest],
                lastRead: now())
            record.history.record(edit, allowText: allowText)
            try db.follow(edit)
            try db.save(record)
            // From here until SQLite returns, a lock cannot tell whether
            // the transaction will pass its final grant check and commit.
            receipt.prepareToCommit()
            checkpoint(.willCommitFileRegistration)
            return record.access
        }
    }

    func localFile(at url: URL, permit: SessionPermit) throws -> StoredFile? {
        let path = StoredFile.key(for: url)
        return try CatalogDatabase.transaction(files, .read, permit: permit) { db in
            for id in try db.ids(.local) {
                let item = try db.local(id)
                if item.pathKey == path { return item }
            }
            return nil
        }
    }

    func localFile(_ id: UUID, permit: SessionPermit) throws -> StoredFile {
        try CatalogDatabase.transaction(files, .read, permit: permit) { try $0.local(id) }
    }

}

/// Capture the passage at consent, before the bookmark worker can yield to another selection.
package struct LocalRegistration {
    let opening: UUID
    let store: LibraryStore
    let edit: ProgressEdit
    let allowText: Bool
    let receipt = RegistrationReceipt()
}

/// A lock can race SQLite's final commit. A rolled-back registration has
/// no progress to recover. Only an already sealed notice may cross the lock.
final class RegistrationReceipt: Sendable {
    private enum State { case preparing, committing, committed }
    private let state = OSAllocatedUnfairLock(initialState: State.preparing)

    func prepareToCommit() { state.withLock { $0 = .committing } }
    func confirm() { state.withLock { $0 = .committed } }
    var committed: Bool { state.withLock { $0 == .committed } }

    @MainActor func interrupt(_ warning: CatalogDatabase.SealedWarning, in store: LibraryStore) {
        // Revocation before the last validation guarantees rollback. Otherwise
        // quit must see the pending notice even before the window task resumes.
        guard state.withLock({ $0 != .preparing }) else { return }
        store.changes.warnings.enqueue(warning, in: store, registration: self)
    }
}

extension WindowSession {
    func prepareRegistration(in store: LibraryStore) throws -> LocalRegistration {
        let grant = try permit()
        try grant.require(store.scope)
        let opening = try localOpening()
        guard opening.library == nil else { throw StorageFailure.conflict }
        return LocalRegistration(
            opening: opening.id, store: store, edit: try captureProgress(.focusedNavigation),
            allowText: try perform(.inspect).summary.allowsCopy)
    }

    @discardableResult
    public func rememberLocal(in store: LibraryStore, using files: LocalFiles) async throws -> UUID {
        try await rememberLocal(prepareRegistration(in: store), using: files)
    }

    @discardableResult
    func rememberLocal(
        _ request: LocalRegistration, using files: LocalFiles, tracking progress: WindowProgress? = nil
    ) async throws -> UUID {
        try validate(request.edit.permit)
        try requireOpening(request.opening)
        let file = try localOpening().file
        let bookmark = try await files.makeBookmark(for: file, permit: request.edit.permit)
        try await registerLocal(request, bookmark: bookmark, tracking: progress)
        return request.edit.document
    }

    @discardableResult
    public func reopenLocal(
        _ document: UUID, from store: LibraryStore, using files: LocalFiles, restoring: Bool = false
    ) async throws -> ReadingSnapshot {
        try await reopenLocal(document, from: store, using: files, restoring: restoring, expecting: nil)
    }

    @discardableResult
    package func reopenLocal(
        _ document: UUID, from store: LibraryStore, using files: LocalFiles, restoring: Bool,
        expecting access: UUID?, identified: @MainActor (UUID) -> Void = { _ in }
    ) async throws -> ReadingSnapshot {
        let grant = try permit()
        try grant.require(store.scope)
        let ticket = try beginOpen()
        let window = restoring ? id : nil
        let saved = try await duringOpen(ticket) { try await store.localFile(document, permit: grant) }
        try validate(grant)
        try requirePending(ticket)
        try Task.checkCancellation()
        if let access, saved.access != access { throw ReadingError.stale }
        // A missing file still identifies the grant the reader may want to replace.
        identified(saved.access)
        let request = try await duringOpen(ticket) {
            let snapshot = try await files.read(bookmark: saved.bookmark, permit: grant)
            return try saved.opening(snapshot, in: store, restoring: window)
        }
        try validate(grant)
        return try await open(request, ticket: ticket)
    }
}
