import Foundation

private struct PriorDownload {
    let document: UUID
    let revision: UUID
    let body: UUID
    let bytes: Int
    let verified: Date
    let position: Int

    // Beyond the two rollback slots, then the older of the retained pair.
    var surplus: Bool { position >= 2 }

    static func older(_ a: Self, _ b: Self) -> Bool {
        if a.surplus != b.surplus { return a.surplus }
        if !a.surplus && a.position != b.position { return a.position > b.position }
        if a.verified != b.verified { return a.verified < b.verified }
        return a.revision.uuidString < b.revision.uuidString
    }
}

extension StoredDocument {
    fileprivate func priorDownloads(in inventory: DownloadInventory) throws -> [PriorDownload] {
        _ = try revision(defaultRevision)
        _ = try revision(publisher)
        // The pin follows the default. Keep both that default and the
        // offered update even when the reader has yet to select Later.
        var protected: Set<UUID> = [defaultRevision, publisher]
        if let deferred { protected.formUnion(deferred.values) }
        let receipts = revisions.values.compactMap { $0.body?.id }
        let references = Dictionary(grouping: receipts, by: { $0 })
        let available = revisions.values.filter {
            guard !protected.contains($0.id), let body = $0.body else { return false }
            return references[body.id]?.count == 1 && inventory.sizes[body.id] != nil
        }
        let accepted = previousDefaults ?? []
        let ranks = Dictionary(accepted.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        let ordered = available.sorted { left, right in
            let a = ranks[left.id] ?? .max
            let b = ranks[right.id] ?? .max
            if a != b { return a < b }
            let x = left.response.policy.verifiedAt
            let y = right.response.policy.verifiedAt
            if x != y { return x > y }
            return left.id.uuidString < right.id.uuidString
        }
        return ordered.enumerated().compactMap { position, revision in
            guard let body = revision.body, let bytes = inventory.sizes[body.id] else { return nil }
            return PriorDownload(
                document: id, revision: revision.id, body: body.id, bytes: bytes,
                verified: revision.response.policy.verifiedAt, position: position)
        }
    }
}

struct RetiredDownloads {
    fileprivate var selected = [UUID: [PriorDownload]]()
    fileprivate var emptied = Set<UUID>()
    fileprivate var holds = [RevisionLease]()
    var documents: Set<UUID> { Set(selected.keys) }

    /// The catalog already points away from these exact objects. No access
    /// to protected contents or additional decisions occur after commit.
    func remove(in files: ManagedFiles, changes: LibraryChanges, beforeCleanup: () -> Void = {}) -> Bool {
        for (document, items) in selected {
            changes.retiredDownloads(
                Set(items.map(\.revision)), in: document, lastCopy: emptied.contains(document))
        }
        beforeCleanup()
        var complete = true
        for items in selected.values {
            for item in items {
                do { try files.remove(item.body, staged: false) } catch { complete = false }
            }
        }
        for hold in holds {
            do { try hold.retire(in: files) } catch { complete = false }
        }
        return complete
    }
}

extension CatalogDatabase {
    /// Called within the same immediate transaction as the proposed change.
    /// No pointers or files are removed if the protected set cannot fit.
    func retainDownloads(
        in files: ManagedFiles, permit: SessionPermit, limit: DownloadLimit?,
        reviewing usage: DownloadUsage? = nil, only documentID: UUID? = nil
    ) throws -> RetiredDownloads {
        // Activation and startup can retire surplus history without adding
        // bytes. Never block an existing view on a pre-existing budget overrun.
        let maximum = limit?.bytes ?? Int.max
        _ = try kinds()
        let unresolved = Set(try ids(.recovery).map { try recoveryDocument($0) })
        var inventory = DownloadInventory()
        var choices = [PriorDownload]()
        for id in try ids(.document) {
            try Task.checkCancellation()
            let record = try document(id)
            try inventory.add(record, in: files)
            if !unresolved.contains(id), documentID == nil || documentID == id {
                try choices.append(contentsOf: record.priorDownloads(in: inventory))
            }
        }
        if let usage {
            guard usage.inventory.sizes == inventory.sizes, usage.inventory.documents == inventory.documents,
                try downloadLimit() == usage.allowance
            else { throw ReadingError.stale }
        }
        var result = RetiredDownloads()
        var total = inventory.total
        for item in choices.sorted(by: PriorDownload.older) {
            guard item.surplus || total > maximum else { break }
            try permit.require(files.scope)
            try Task.checkCancellation()
            do {
                result.holds.append(try RevisionLease(files, revision: item.revision, exclusive: true))
            } catch StorageFailure.conflict { continue }
            result.selected[item.document, default: []].append(item)
            total -= item.bytes
        }
        guard total <= maximum else { throw StorageFailure.downloadLimit }
        if !result.selected.isEmpty { try verifyOtherRecordsBeforeDeletion() }
        for (id, items) in result.selected {
            var record = try document(id)
            for item in items {
                guard record.revisions[item.revision]?.body?.id == item.body else {
                    throw StorageFailure.corrupt
                }
                record.revisions[item.revision]?.detachDownload()
            }
            if !record.revisions.values.contains(where: { $0.body != nil }) {
                result.emptied.insert(id)
            }
            try save(record)
        }
        return result
    }
}

public enum DownloadMaintenanceFailure: Error, Sendable {
    case cleanupPending
}

extension LibraryStore {
    fileprivate func applyLimit(_ desired: DownloadLimit, reviewing usage: DownloadUsage) async throws {
        let permit = usage.permit
        try permit.require(scope)
        let lease = try DirectoryLease(files, exclusive: false)
        defer { withExtendedLifetime(lease) {} }
        var retired = RetiredDownloads()
        var clean = true
        var committed = false
        let finish = { [files, changes] in
            committed = true
            clean = retired.remove(in: files, changes: changes)
        }
        do {
            // Invalidate the startup check before any observer can open another window.
            defer { if !clean { needsCleanup() } }
            try CatalogDatabase.transaction(files, .write, permit: permit, didCommit: finish) { db in
                retired = try db.retainDownloads(in: files, permit: permit, limit: desired, reviewing: usage)
                try db.save(desired)
            }
        } catch {
            if committed {
                await changes.changedLimit(in: self)
                await notifyRetirement(retired)
            }
            throw error
        }
        await changes.changedLimit(in: self)
        await notifyRetirement(retired)
        try permit.check()
        if !clean { throw DownloadMaintenanceFailure.cleanupPending }
    }

    func notifyRetirement(_ retired: RetiredDownloads) async {
        for id in retired.documents { await changes.changedLink(id, in: self) }
    }
}

extension WindowSession {
    public func setDownloadLimit(_ desired: DownloadLimit, reviewing usage: DownloadUsage) async throws {
        try validate(usage.permit)
        try await usage.store.applyLimit(desired, reviewing: usage)
        try validate(usage.permit)
    }
}
