import Darwin
import Foundation

/// Installed PDF files, including their framing and encryption. Excludes
/// temporary transfers, unreferenced files, catalog metadata and local PDFs.
public struct DownloadUsage: Sendable {
    let store: LibraryStore
    let permit: SessionPermit
    let inventory: DownloadInventory
    let allowance: DownloadLimit
    public var limit: DownloadLimit? { (try? permit.check()) == nil ? nil : allowance }
    public var bytes: Int? { (try? permit.check()) == nil ? nil : inventory.total }
    public var count: Int? { (try? permit.check()) == nil ? nil : inventory.sizes.count }
    public func bytes(for document: UUID) -> Int? {
        (try? permit.check()) == nil ? nil : inventory.documents[document]
    }
}

struct DownloadInventory: Sendable {
    private(set) var total = 0
    private(set) var sizes = [UUID: Int]()
    private(set) var documents = [UUID: Int]()

    mutating func add(_ document: StoredDocument, in files: ManagedFiles) throws {
        var subtotal = 0
        var seen = Set<UUID>()
        for (id, revision) in document.revisions {
            guard id == revision.id else { throw StorageFailure.corrupt }
            guard let body = revision.body else { continue }
            guard body.scope == files.scope, revision.response.policy.allowsStorage else {
                throw StorageFailure.corrupt
            }
            guard seen.insert(body.id).inserted else { continue }
            guard sizes[body.id] == nil else { throw StorageFailure.corrupt }
            guard let bytes = try files.downloadSize(body.id) else { continue }
            guard bytes <= Int.max - total else { throw StorageFailure.tooLarge }
            total += bytes
            subtotal += bytes
            sizes[body.id] = bytes
        }
        documents[document.id] = subtotal
    }
}

extension ManagedFiles {
    func downloadSize(_ id: UUID) throws -> Int? {
        var attributes = stat()
        guard lstat(path(id, staged: false).path, &attributes) == 0 else {
            if errno == ENOENT { return nil }
            throw StorageFailure.unavailable
        }
        guard attributes.st_mode & S_IFMT == S_IFREG, attributes.st_nlink == 1,
            let size = Int(exactly: attributes.st_size), size >= 0
        else { throw StorageFailure.corrupt }
        return size
    }
}

extension CatalogDatabase {
    func downloads(in files: ManagedFiles) throws -> DownloadInventory {
        var inventory = DownloadInventory()
        for id in try ids(.document) {
            try Task.checkCancellation()
            try inventory.add(document(id), in: files)
        }
        return inventory
    }
}

extension LibraryStore {
    public func downloadUsage(permit: SessionPermit) throws -> DownloadUsage {
        try CatalogDatabase.transaction(files, .read, permit: permit) { db in
            DownloadUsage(
                store: self, permit: permit, inventory: try db.downloads(in: files),
                allowance: try db.downloadLimit())
        }
    }
}
