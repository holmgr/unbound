import Darwin
import Foundation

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

    private func linkedRecord(for source: PublisherURL, permit: SessionPermit) throws -> StoredDocument? {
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
    /// Resolve only the host for the progress indicator. The full source
    /// stays inside the library and the authorized transfer.
    package func publisherHost(_ document: UUID, permit: SessionPermit) throws -> String {
        try CatalogDatabase.transaction(files, .read, permit: permit) {
            try $0.document(document).source.host
        }
    }
}

extension LibraryStore {
    enum FirstTarget: Sendable {
        case saved(UUID, generation: UUID)
        case new(FirstOpen)
    }

    func downloadGeneration(_ document: UUID, permit: SessionPermit) throws -> UUID {
        try CatalogDatabase.transaction(files, .read, permit: permit) {
            try $0.document(document).downloadGeneration
        }
    }

    /// Take a place in the registration group before yielding to the window.
    /// Keep known links available even when a different process owns the first-open lock.
    func firstTarget(_ source: PublisherURL, permit: SessionPermit) throws -> FirstTarget {
        if let record = try linkedRecord(for: source, permit: permit) {
            return .saved(record.id, generation: record.downloadGeneration)
        }
        let first = try FirstOpen(files: files, source: source, permit: permit)
        // Another process may have registered between the first read and the lock.
        if let record = try linkedRecord(for: source, permit: permit) {
            return .saved(record.id, generation: record.downloadGeneration)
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
