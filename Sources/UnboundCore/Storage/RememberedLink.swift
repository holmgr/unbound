import Foundation

/// A lightweight listing. Obtain a fresh LibraryItem for the visible row
/// before making a claim about a body, its eligibility or its effective pin.
public struct RememberedLink: Identifiable, Sendable {
    public let inspection = UUID()
    public let id: UUID
    public let revision: UUID
    public fileprivate(set) var lastRead: Date
    public let lastChecked: Date
    public let pinRequested: Bool
    public let updates: UpdatePreference
    public let hasUpdate: Bool
    public let hasOnlineUpdate: Bool
    public var hasDownloads: Bool { (try? permit.check()) != nil && downloaded }
    fileprivate let downloaded: Bool
    public var title: String? { lifetime.isCurrent && (try? permit.check()) != nil ? name : nil }
    public var host: String? { (try? permit.check()) == nil ? nil : publisher }
    public var position: SavedPosition? {
        guard lifetime.isCurrent, (try? permit.check()) != nil, policy.mayPin(at: now()) else { return nil }
        return saved
    }

    /// Only a verified, intact copy has a row timer for its reuse deadline.
    /// Never leave time-limited coordinates in an unverified or unavailable row.
    public func position(verifiedBy item: LibraryItem?) -> SavedPosition? {
        guard let position else { return nil }
        if policy.allowsQuotedAnchors { return position }
        guard let item, item.id == id, item.revision == revision, item.canPin,
            item.verifiedAt == policy.verifiedAt, item.freshUntil == policy.freshUntil
        else { return nil }
        return position
    }

    let permit: SessionPermit
    package let lifetime: ListingLifetime
    fileprivate let name: String?
    fileprivate let publisher: String
    fileprivate let policy: CachePolicy
    fileprivate let now: @Sendable () -> Date
    fileprivate var saved: SavedPosition?
}

extension LibraryStore {
    /// Intentional moves do not invalidate an inspection of the same body.
    /// Re-read just this record under the observing window's own authority.
    package func updatingPosition(of entry: RememberedLink) throws -> RememberedLink {
        try CatalogDatabase.transaction(files, .read, permit: entry.permit) { db in
            let record = try db.document(entry.id)
            let current = try record.revision(record.defaultRevision)
            guard current.id == entry.revision, current.response.policy == entry.policy else {
                throw ReadingError.stale
            }
            var updated = entry
            updated.lastRead = record.lastRead ?? .distantPast
            updated.saved = record.history?.position(
                for: current.id, allowingText: current.response.policy.allowsQuotedAnchors)
            return updated
        }
    }

    package nonisolated func delayUntilRefresh(_ deadline: Date) -> TimeInterval {
        min(86_400, max(0, deadline.timeIntervalSince(now())))
    }

    public func linkedItems(permit: SessionPermit) throws -> [RememberedLink] {
        try CatalogDatabase.transaction(files, .read, permit: permit) { db in
            try db.ids(.document).map { id in
                try Task.checkCancellation()
                let record = try db.document(id)
                let current = try record.revision(record.defaultRevision)
                let publisher = try record.revision(record.publisher)
                // A withdrawal for the default itself leaves no new revision to choose.
                let online =
                    record.onlineChange != nil
                    || (current.id != publisher.id && !publisher.response.policy.allowsStorage)
                return RememberedLink(
                    id: id, revision: current.id, lastRead: record.lastRead ?? .distantPast,
                    lastChecked: record.onlineChange ?? publisher.response.policy.verifiedAt,
                    pinRequested: record.pinned, updates: record.updates,
                    hasUpdate: !online && current.id != publisher.id, hasOnlineUpdate: online,
                    downloaded: record.revisions.values.contains { $0.body != nil },
                    permit: permit, lifetime: changes.lifetime(for: id),
                    name: current.response.policy.allowsQuotedAnchors ? current.title : nil,
                    publisher: record.source.host, policy: current.response.policy, now: now,
                    saved: record.history?.position(
                        for: current.id, allowingText: current.response.policy.allowsQuotedAnchors))
            }.sorted {
                $0.lastRead == $1.lastRead ? $0.id.uuidString < $1.id.uuidString : $0.lastRead > $1.lastRead
            }
        }
    }
}

extension StoredDocument {
    mutating func noteReading(_ edit: ProgressEdit, at date: Date) {
        guard edit.intent == .focusedNavigation,
            edit.record.order.follows(lastReadOrder, by: \.focusedOrder)
        else { return }
        lastReadOrder = edit.record.order
        lastRead = date
    }
}
