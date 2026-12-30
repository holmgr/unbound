import CryptoKit
import Darwin
import Foundation
import os

/// A submitted address can wait for an unrelated page save before the
/// store first looks it up. Forget must also cover that interval. Keep
/// only live submissions and process-local tags, never an address log.
final class LinkApproval: Sendable {
    private struct Directory: Hashable, Sendable {
        let volume: dev_t
        let inode: ino_t
        let scope: Protection
    }

    private struct Entry: Sendable {
        let address: Data
        var removed = Set<Directory>()
    }

    private static let key = SymmetricKey(size: .bits256)
    private static let active = OSAllocatedUnfairLock(initialState: [UUID: Entry]())
    private let id = UUID()

    private static func tag(_ source: PublisherURL) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data(source.url.absoluteString.utf8), using: key))
    }

    init(_ source: PublisherURL) {
        let entry = Entry(address: Self.tag(source))
        Self.active.withLock { $0[id] = entry }
    }

    deinit { _ = Self.active.withLock { $0.removeValue(forKey: id) } }

    struct Removal: Sendable {
        private let directory: Directory
        private let address: Data

        init(_ source: PublisherURL, directory descriptor: Int32, scope: Protection) throws {
            var info = stat()
            guard fstat(descriptor, &info) == 0 else { throw StorageFailure.unavailable }
            directory = Directory(volume: info.st_dev, inode: info.st_ino, scope: scope)
            address = LinkApproval.tag(source)
        }

        func commit() {
            active.withLock { entries in
                for id in entries.keys where entries[id]?.address == address {
                    entries[id]?.removed.insert(directory)
                }
            }
        }
    }

    // Called on the shared store executor, without holding the registry
    // lock during a filesystem access. Distinct paths can name one profile.
    func isCurrent(in files: ManagedFiles) -> Bool {
        guard let removed = Self.active.withLock({ $0[id]?.removed }) else { return false }
        guard !removed.isEmpty else { return true }
        var info = stat()
        guard lstat(files.directory.path, &info) == 0 else { return errno == ENOENT }
        return !removed.contains(Directory(volume: info.st_dev, inode: info.st_ino, scope: files.scope))
    }
}

extension CatalogDatabase {
    /// Compare only the entered source. A shared redirect destination or
    /// identical PDF bytes do not give independent links the same identity.
    func linkedRecord(for source: PublisherURL) throws -> StoredDocument? {
        var match: StoredDocument?
        for id in try ids(.document) {
            try Task.checkCancellation()
            let record = try document(id)
            guard record.source == source else { continue }
            // Never guess between ambiguous records from an older catalog.
            guard match == nil else { throw StorageFailure.conflict }
            match = record
        }
        return match
    }
}

extension LibraryStore {
    public func linkedDocument(for source: PublisherURL, permit: SessionPermit) throws -> UUID? {
        try linkedRecord(for: source, permit: permit)?.id
    }

    func linkedRecord(for source: PublisherURL, permit: SessionPermit) throws -> StoredDocument? {
        try permit.require(scope)
        try Task.checkCancellation()
        // Looking up a first, possibly no-store link must not create a profile.
        var info = stat()
        guard lstat(files.directory.path, &info) == 0 else {
            if errno == ENOENT { return nil }
            throw StorageFailure.unavailable
        }
        return try CatalogDatabase.transaction(files, .read, permit: permit) { db in
            try db.linkedRecord(for: source)
        }
    }
}

extension LibraryStore {
    /// Bind the reader's decision to this download without revealing the full source.
    package func publisherTarget(_ document: UUID, permit: SessionPermit, restoring window: UUID? = nil)
        throws -> (host: String, generation: UUID, revision: UUID)
    {
        try CatalogDatabase.transaction(files, .read, permit: permit) {
            let record = try $0.document(document)
            let restored = window.flatMap { record.history?.windows[$0]?.revision }
            return (record.source.host, record.downloadGeneration, restored ?? record.defaultRevision)
        }
    }

    package func removed(_ document: UUID, since generation: UUID, permit: SessionPermit) -> Bool {
        do {
            return try downloadGeneration(document, permit: permit) != generation
        } catch StorageFailure.notFound {
            return true
        } catch {
            // Temporary storage failure cannot grant a new generation or
            // permanently withdraw the option to try the same one again.
            return false
        }
    }
}

/// Capture the chosen default in the same catalog read as its download.
/// A peer can change one without replacing the other.
package struct PublisherRegistration: Sendable, Equatable {
    package let id: UUID
    package let generation: UUID
    package let revision: UUID

    init(_ record: StoredDocument) {
        id = record.id
        generation = record.downloadGeneration
        revision = record.defaultRevision
    }

    init(newDocument id: UUID, revision: UUID) {
        self.id = id
        generation = id
        self.revision = revision
    }
}

extension LibraryStore {
    enum FirstTarget: Sendable {
        case saved(PublisherRegistration)
        case new(FirstOpen)
    }

    func downloadGeneration(_ document: UUID, permit: SessionPermit) throws -> UUID {
        try CatalogDatabase.transaction(files, .read, permit: permit) {
            try $0.document(document).downloadGeneration
        }
    }

    /// Take a place in the registration group before yielding to the window.
    /// Keep known links available even when a different process owns the first-open lock.
    func firstTarget(_ source: PublisherURL, permit: SessionPermit, approval: LinkApproval? = nil) throws
        -> FirstTarget
    {
        try permit.require(scope)
        guard approval?.isCurrent(in: files) != false else { throw ReadingError.stale }
        if let record = try linkedRecord(for: source, permit: permit) {
            return .saved(PublisherRegistration(record))
        }
        let first = try FirstOpen(files: files, source: source, permit: permit)
        // Another process may have registered between the first read and the lock.
        if let record = try linkedRecord(for: source, permit: permit) {
            return .saved(PublisherRegistration(record))
        }
        return .new(first)
    }

    func confirmFirstTarget(_ source: PublisherURL, winner: UUID?, permit: SessionPermit) throws {
        let match = try linkedRecord(for: source, permit: permit)
        guard match?.id == winner else { throw ReadingError.stale }
        if let record = match {
            // A download removed during the connecting callback is an explicit
            // decision. Permission for this older open cannot undo it.
            guard record.downloadGeneration == record.id,
                try record.revision(record.defaultRevision).body != nil
            else { throw ReadingError.stale }
        }
    }
}
