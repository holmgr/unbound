import Darwin
import Foundation

/// Transfer writers share this lock. Recovery must exclude every live writer, including
/// one in another process between its exclusive rename and its catalog commit.
final class DirectoryLease {
    let descriptor: Int32

    private let access: PrivateLibraryLease?

    init(_ files: ManagedFiles, exclusive: Bool) throws {
        access = try PrivateLibraryLease.access(files)
        try files.prepare()
        let fd = Darwin.open(files.directory.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_DIRECTORY)
        guard fd >= 0 else { throw StorageFailure.unavailable }
        guard flock(fd, (exclusive ? LOCK_EX : LOCK_SH) | LOCK_NB) == 0 else {
            let code = errno
            Darwin.close(fd)
            throw code == EWOULDBLOCK ? StorageFailure.conflict : StorageFailure.unavailable
        }
        descriptor = fd
    }

    deinit {
        // A duplicate held briefly during another process launch can outlive
        // close(). End the lease explicitly before dropping our descriptor.
        while flock(descriptor, LOCK_UN) != 0 && errno == EINTR {}
        Darwin.close(descriptor)
    }
}

public struct RecoveryReport: Sendable, Equatable {
    public internal(set) var stages = 0
    public internal(set) var orphans = 0
    public internal(set) var missing = 0
    public internal(set) var interrupted = 0
}

extension ManagedFiles {
    struct Inventory {
        var stages = Set<UUID>()
        var bodies = Set<UUID>()
        var markers = Set<UUID>()
        var policies = Set<UUID>()
    }

    func inventory() throws -> Inventory {
        let manager = FileManager.default
        var result = Inventory()
        do {
            for item in try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
                guard ["partial", "body", "view", "policy", "restriction"].contains(item.pathExtension),
                    let id = UUID(uuidString: item.deletingPathExtension().lastPathComponent),
                    item.lastPathComponent == id.uuidString + "." + item.pathExtension,
                    try manager.attributesOfItem(atPath: item.path)[.type] as? FileAttributeType
                        == .typeRegular
                else { continue }
                if item.pathExtension == "partial" {
                    result.stages.insert(id)
                } else if item.pathExtension == "view" {
                    result.markers.insert(id)
                } else if item.pathExtension == "policy" || item.pathExtension == "restriction" {
                    result.policies.insert(id)
                } else {
                    result.bodies.insert(id)
                }
            }
        } catch { throw StorageFailure.unavailable }
        return result
    }
}

extension LibraryStore {
    public func recover(permit: SessionPermit) throws -> RecoveryReport {
        try permit.require(scope)
        try Task.checkCancellation()
        let lease = try DirectoryLease(files, exclusive: true)
        defer { withExtendedLifetime(lease) {} }
        let inventory = try files.inventory()
        var report = RecoveryReport()
        var references = Set<UUID>()
        var viewable = Set<UUID>()
        var policyRefs = Set<UUID>()
        var repair = Set<UUID>()
        var reviewHistory = false
        // Authenticate the entire catalog before any destructive cleanup.
        try CatalogDatabase.transaction(files, .read, permit: permit) { db in
            for kind in try db.kinds() {
                for id in try db.ids(kind) {
                    switch kind {
                    case .document:
                        let record = try db.document(id)
                        if let check = record.policyReservation {
                            guard policyRefs.insert(check).inserted else { throw StorageFailure.corrupt }
                            if record.refreshID == nil { repair.insert(id) }
                        }
                        _ = try record.revision(record.defaultRevision)
                        _ = try record.revision(record.publisher)
                        if record.revisions.values.count(where: { $0.body != nil }) > 3 {
                            reviewHistory = true
                        }
                        for (id, revision) in record.revisions {
                            guard revision.id == id else { throw StorageFailure.corrupt }
                            if let body = revision.body {
                                guard body.scope == scope else { throw StorageFailure.corrupt }
                                references.insert(body.id)
                                viewable.insert(revision.id)
                            }
                        }
                    case .local: _ = try db.local(id)
                    case .bookmarks: try db.verifyBookmarks(id)
                    case .window:
                        guard try db.window(id) != nil else { throw StorageFailure.corrupt }
                    case .downloadLimit: _ = try db.downloadLimit()
                    case .recovery:
                        _ = try db.recoveryDocument(id)
                        report.interrupted += 1
                    }
                }
            }
        }
        // Capture the restricted view in SQLite now that it is writable again.
        // Re-read under the writer lock so intervening edits cannot be lost.
        if !repair.isEmpty {
            try CatalogDatabase.transaction(files, .write, permit: permit) { db in
                for id in repair {
                    let record = try db.document(id)
                    if record.policyReservation != nil && record.refreshID == nil { try db.save(record) }
                }
            }
        }
        for id in inventory.policies.subtracting(policyRefs) {
            try permit.check()
            try Task.checkCancellation()
            try files.retirePolicy(id)
        }
        for id in inventory.markers.subtracting(viewable) {
            try permit.check()
            try Task.checkCancellation()
            do {
                let unused = try RevisionLease(files, revision: id, exclusive: true)
                try unused.retire(in: files)
            } catch StorageFailure.conflict {
                // A window can keep viewing a response that has since lost offline permission.
            } catch StorageFailure.corrupt {
                // Never delete an unexpected file just because the name matches.
            }
        }
        report.missing = references.subtracting(inventory.bodies).count
        for id in inventory.stages {
            try permit.check()
            try Task.checkCancellation()
            try files.remove(id, staged: true)
            report.stages += 1
        }
        for id in inventory.bodies.subtracting(references) {
            try permit.check()
            try Task.checkCancellation()
            try files.remove(id, staged: false)
            report.orphans += 1
        }
        if reviewHistory {
            // A prior launch may have held a revision beyond the two saved
            // rollback slots. Recompute under the writer lock after cleanup.
            var retired = RetiredDownloads()
            var clean = true
            let finish = { [files, changes, store = self] in
                clean = retired.remove(in: files, changes: changes)
                // A late lock or cleanup failure cannot undo the commit.
                changes.retiredHistory(retired.documents, in: store)
            }
            try CatalogDatabase.transaction(files, .write, permit: permit, didCommit: finish) { db in
                retired = try db.retainDownloads(in: files, permit: permit, limit: nil)
            }
            if !clean { throw DownloadMaintenanceFailure.cleanupPending }
        }
        try permit.check()
        return report
    }
}

extension CatalogDatabase {
    /// Callers check all linked documents in the same transaction. A damaged kind
    /// column can also hide a document or an interrupted save among other rows.
    func verifyOtherRecordsBeforeDeletion() throws {
        for kind in try kinds() {
            switch kind {
            case .document: continue
            case .downloadLimit: _ = try downloadLimit()
            case .bookmarks:
                for id in try ids(kind) { try verifyBookmarks(id) }
            case .local:
                for id in try ids(kind) {
                    try Task.checkCancellation()
                    _ = try local(id)
                }
            case .window:
                for id in try ids(kind) {
                    try Task.checkCancellation()
                    guard try window(id) != nil else { throw StorageFailure.corrupt }
                }
            case .recovery:
                for id in try ids(kind) {
                    try Task.checkCancellation()
                    _ = try recoveryDocument(id)
                }
            }
        }
    }
}
