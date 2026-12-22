import Foundation

/// A one-generation snapshot of interrupted saves. No document information is
/// exposed to views. Acknowledging an older notice cannot clear new warnings.
package struct SaveInterruption: Sendable {
    package let id = UUID()
    fileprivate let store: LibraryStore
    fileprivate let permit: SessionPermit
    fileprivate let markers: [UUID: UUID]
    fileprivate let queued: UUID?
}

extension WindowSession {
    package func interruptions(in store: LibraryStore) async throws -> SaveInterruption? {
        let grant = try permit()
        let markers = try await store.interruptedSaves(permit: grant)
        try validate(grant)
        try Task.checkCancellation()
        let queued = store.changes.unsealedSave
        guard !markers.isEmpty || queued != nil else { return nil }
        return SaveInterruption(store: store, permit: grant, markers: markers, queued: queued)
    }

    package func acknowledge(_ notice: SaveInterruption) async throws {
        try validate(notice.permit)
        try Task.checkCancellation()
        if !notice.markers.isEmpty { try await notice.store.acknowledge(notice) }
        try validate(notice.permit)
        if notice.store.changes.unsealedSave == notice.queued {
            notice.store.changes.unsealedSave = nil
        }
    }
}

extension LibraryStore {
    fileprivate func interruptedSaves(permit: SessionPermit) throws -> [UUID: UUID] {
        try CatalogDatabase.transaction(files, .read, permit: permit) { db in
            var markers: [UUID: UUID] = [:]
            for id in try db.ids(.recovery) { markers[id] = try db.recoveryDocument(id) }
            return markers
        }
    }

    fileprivate func acknowledge(_ notice: SaveInterruption) throws {
        try CatalogDatabase.transaction(files, .write, permit: notice.permit) { db in
            for (id, document) in notice.markers {
                // A retry or another window may already have cleared this marker.
                guard try db.read(id, kind: .recovery) != nil else { continue }
                guard try db.recoveryDocument(id) == document else { throw StorageFailure.conflict }
                try db.remove(id, kind: .recovery)
            }
        }
    }
}
