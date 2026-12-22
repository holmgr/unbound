import Darwin
import Foundation

extension CatalogDatabase {
    /// Compare only the entered source. A shared redirect destination or
    /// identical PDF bytes do not give independent links the same identity.
    func linkedDocument(for source: PublisherURL) throws -> UUID? {
        var match: UUID?
        for id in try ids(.document) {
            try Task.checkCancellation()
            guard try document(id).source == source else { continue }
            // Never guess between ambiguous records from an older catalog.
            guard match == nil else { throw StorageFailure.conflict }
            match = id
        }
        return match
    }
}

extension LibraryStore {
    public func linkedDocument(for source: PublisherURL, permit: SessionPermit) throws -> UUID? {
        try permit.require(scope)
        try Task.checkCancellation()
        // Looking up a first, possibly no-store link must not create a profile.
        var info = stat()
        guard lstat(files.directory.path, &info) == 0 else {
            if errno == ENOENT { return nil }
            throw StorageFailure.unavailable
        }
        return try CatalogDatabase.transaction(files, .read, permit: permit) { db in
            try db.linkedDocument(for: source)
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
