import Foundation

public enum RefreshTrigger: Sendable { case opened, scheduled }

extension LinkedLibrary {
    public func checkIfDue(
        _ document: UUID, on event: RefreshTrigger, permit: SessionPermit,
        progress: @escaping @Sendable (TransferProgress) async -> Void = { _ in }
    ) async throws -> RefreshResult? {
        try permit.require(store.scope)
        try Task.checkCancellation()
        do {
            let attempt = try await store.prepareRefresh(
                document, permit: permit, automatic: true, trigger: event)
            return try await check(attempt, automatic: true, progress: progress)
        } catch is CheckDeferred {
            return nil
        }
    }
}

struct CheckDeferred: Error {}

extension StoredDocument {
    private static let day: TimeInterval = 86_400

    var consecutiveFailures: Int {
        lastFailure == nil ? 0 : min(10, max(1, failureStreak ?? 1))
    }

    /// The publisher may have advanced while this window is reading an
    /// older revision. A stale viewport must not force another request for B.
    func isDue(_ trigger: RefreshTrigger, at time: Date) throws -> Bool {
        guard updates == .automatic, onlineChange == nil else { return false }
        let policy = try revision(publisher).response.policy
        guard policy.allowsStorage, time > policy.verifiedAt, !policy.isFresh(at: time) else { return false }
        if consecutiveFailures > 0, let lastAttempt {
            let delay = min(Self.day, 300 * Double(1 << (consecutiveFailures - 1)))
            return time.timeIntervalSince(lastAttempt) >= delay
        }
        return trigger == .opened || time.timeIntervalSince(policy.verifiedAt) >= Self.day
    }
}

extension LibraryStore {
    /// Enumerate metadata only. Recheck consent, freshness and the grant
    /// when reserving each attempt, even if this list was just read.
    public func dueDocuments(permit: SessionPermit) throws -> [UUID] {
        let instant = now()
        return try CatalogDatabase.transaction(files, .read, permit: permit) { db in
            var work: [(Date, UUID)] = []
            for id in try db.ids(.document) {
                try Task.checkCancellation()
                let record = try db.document(id)
                if try record.isDue(.scheduled, at: instant) {
                    let checked =
                        try record.lastAttempt ?? record.revision(record.publisher).response.policy.verifiedAt
                    work.append((checked, id))
                }
            }
            return work.sorted { ($0.0, $0.1.uuidString) < ($1.0, $1.1.uuidString) }.map(\.1)
        }
    }
}
