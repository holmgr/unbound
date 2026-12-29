import CryptoKit
import Foundation

public enum LinkRemovalFailure: Error, Sendable {
    case inUse, noDownload, cleanupPending
}

/// Consent covers one action, document snapshot and window authorization.
public struct LinkRemoval: Identifiable, Sendable {
    public enum Action: Sendable { case download, link }

    public let id = UUID()
    public let action: Action
    public var document: UUID { entry.id }
    public var title: String? { entry.title }
    public var host: String? { entry.host }
    public var downloadCount: Int? { (try? entry.permit.check()) == nil ? nil : count }
    fileprivate let entry: RememberedLink
    fileprivate let store: LibraryStore
    fileprivate let count: Int
    fileprivate let version: Data
}

extension CatalogDatabase {
    /// Compare the actual stored payload, including any intervening progress
    /// or preference edit. Re-encoding a dictionary could reorder its keys.
    fileprivate func linkVersion(_ id: UUID, for action: LinkRemoval.Action) throws -> Data {
        guard let data = try read(id) else { throw StorageFailure.notFound }
        var version = Data(SHA256.hash(data: data))
        // Removing the link also discards personal bookmarks. Withdrawing
        // just the download leaves the bookmark set untouched.
        if action == .link, let marks = try read(id, kind: .bookmarks) {
            version.append(contentsOf: SHA256.hash(data: marks))
        }
        return version
    }

    fileprivate func validateOwnership(of record: StoredDocument, scope: Protection) throws -> Set<UUID> {
        try verifyOtherRecordsBeforeDeletion()
        var objects = Set<UUID>()
        for (id, revision) in record.revisions {
            guard id == revision.id else { throw StorageFailure.corrupt }
            if let body = revision.body {
                guard body.scope == scope else { throw StorageFailure.corrupt }
                objects.insert(body.id)
            }
        }
        // A corrupt link must never cause deletion of an independent download.
        for id in try ids(.document) where id != record.id {
            let other = try document(id)
            for revision in other.revisions.values {
                guard record.revisions[revision.id] == nil,
                    revision.body.map({ !objects.contains($0.id) }) ?? true
                else { throw StorageFailure.corrupt }
            }
        }
        return objects
    }
}

extension LibraryStore {
    fileprivate func reviewRemoval(_ action: LinkRemoval.Action, entry: RememberedLink) throws -> LinkRemoval
    {
        try CatalogDatabase.transaction(files, .read, permit: entry.permit) { db in
            let record = try db.document(entry.id)
            let publisher = try record.revision(record.publisher)
            guard record.defaultRevision == entry.revision, record.pinned == entry.pinRequested,
                record.updates == entry.updates, record.source.host == entry.host,
                (record.onlineChange ?? publisher.response.policy.verifiedAt) == entry.lastChecked
            else { throw ReadingError.stale }
            let count = record.revisions.values.count { $0.body != nil }
            guard action == .link || count > 0 else { throw LinkRemovalFailure.noDownload }
            return LinkRemoval(
                action: action, entry: entry, store: self, count: count,
                version: try db.linkVersion(record.id, for: action))
        }
    }

    fileprivate func removeLink(_ removal: LinkRemoval) async throws {
        let permit = removal.entry.permit
        let id = removal.document
        var committed = false
        do {
            try commitRemoval(removal, permit: permit) { committed = true }
        } catch {
            // Always refresh authorized observers after a possible COMMIT,
            // even if the initiating grant disappeared during cleanup.
            if committed { await changes.changedLink(id, in: self, removed: removal.action) }
            throw error
        }
        await changes.changedLink(id, in: self, removed: removal.action)
    }

    private func commitRemoval(_ removal: LinkRemoval, permit: SessionPermit, didCommit: @escaping () -> Void)
        throws
    {
        try permit.require(scope)
        let lease = try DirectoryLease(files, exclusive: false)
        defer { withExtendedLifetime(lease) {} }
        let directory = lease.descriptor
        let id = removal.document
        var holds = [RevisionLease]()
        var bodies = Set<UUID>()
        var cleanupPending = false
        var withdrawal: LinkApproval.Removal?
        defer { if cleanupPending { needsCleanup() } }
        let finish = { [files, checkpoint, changes] in
            withdrawal?.commit()
            changes.removedDownloads(for: id)
            didCommit()
            checkpoint(.committedRemoval)
            // Cleanup uses only the authorized deletion list. No key or
            // further catalog access is needed after a successful commit.
            for body in bodies {
                do { try files.remove(body, staged: false) } catch { cleanupPending = true }
            }
            for hold in holds {
                do { try hold.retire(in: files) } catch { cleanupPending = true }
            }
        }
        try CatalogDatabase.transaction(files, .write, permit: permit, didCommit: finish) { db in
            guard try db.linkVersion(id, for: removal.action) == removal.version else {
                throw ReadingError.stale
            }
            var record = try db.document(id)
            withdrawal = try LinkApproval.Removal(record.source, directory: directory, scope: scope)
            bodies = try db.validateOwnership(of: record, scope: scope)
            for revision in record.revisions.values {
                // A bodyless revision cannot start a new view in this transaction.
                // A window still reading after policy withdrawal owns an existing marker.
                do {
                    holds.append(
                        try reserveRevision(
                            revision.id, forReclaiming: true, permit: permit,
                            createMarker: revision.body != nil))
                } catch StorageFailure.notFound where revision.body == nil {
                    continue
                } catch StorageFailure.conflict { throw LinkRemovalFailure.inUse }
            }
            switch removal.action {
            case .download:
                for revision in record.revisions.keys {
                    record.revisions[revision]?.detachDownload()
                }
                record.lastRemoval = UUID()
                record.refreshID = nil
                record.validatedBy = nil
                record.pinned = false
                // An automatic refresh would immediately undo the removal.
                record.updatePreference = .manualOnly
                try db.save(record)
            case .link:
                if let check = record.policyReservation { db.retirePolicies.insert(check) }
                try db.removeReferences(to: .linked(id))
                try db.remove(id, kind: .document)
            }
            checkpoint(.willCommitRemoval)
        }
        if cleanupPending { throw LinkRemovalFailure.cleanupPending }
    }
}

extension WindowSession {
    public func reviewRemoval(_ action: LinkRemoval.Action, of entry: RememberedLink, in store: LibraryStore)
        async throws -> LinkRemoval
    {
        try validate(entry.permit)
        let result = try await store.reviewRemoval(action, entry: entry)
        try validate(entry.permit)
        return result
    }

    public func confirmRemoval(_ removal: LinkRemoval) async throws {
        let permit = removal.entry.permit
        try validate(permit)
        try await removal.store.checks.whileRemoving(removal.document, permit: permit) {
            try await removal.store.removeLink(removal)
        }
        try validate(permit)
    }
}
