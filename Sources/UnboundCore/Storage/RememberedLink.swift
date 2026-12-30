import Foundation

/// A lightweight listing. Obtain a fresh LibraryItem for the visible row
/// before making a claim about a body, its eligibility or its effective pin.
public struct RememberedLink: Identifiable, Sendable {
    public fileprivate(set) var inspection = UUID()
    public let id: UUID
    public let revision: UUID
    fileprivate var readDate: Date
    fileprivate let checkDate: Date
    fileprivate let pinned: Bool
    fileprivate let schedule: UpdatePreference
    private var isCurrent: Bool { (try? permit.check()) != nil && lifetime.isCurrent }
    public var lastRead: Date { isCurrent ? readDate : .distantPast }
    public var lastChecked: Date? { isCurrent ? checkDate : nil }
    public var pinRequested: Bool { isCurrent && pinned }
    public var updates: UpdatePreference? { isCurrent ? schedule : nil }
    public var hasUpdate: Bool { isCurrent && savedUpdate }
    public var hasOnlineUpdate: Bool { isCurrent && onlineUpdate }
    public var hasDownloads: Bool { isCurrent && downloaded }
    fileprivate let savedUpdate: Bool
    fileprivate let onlineUpdate: Bool
    fileprivate let downloaded: Bool
    public var title: String? { isCurrent ? name : nil }
    public var host: String? { (try? permit.check()) != nil && downloadLifetime.isCurrent ? publisher : nil }
    public var position: SavedPosition? {
        guard (try? permit.permitsReuse({ policy.mayPin(at: now()) })) == true, lifetime.isCurrent else {
            return nil
        }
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

    /// The window can go idle or the listing can retire before the view
    /// receives its invalidation. Check both on each read of a cached row.
    package func visibleStatus(_ item: LibraryItem) -> LibraryItem? {
        guard item.id == id, item.revision == revision else { return nil }
        var visible: LibraryItem?
        let allowed = try? permit.permitsReuse {
            visible = item.forDisplay(at: now())
            return visible != nil
        }
        return allowed == true && lifetime.isCurrent ? visible : nil
    }

    let permit: SessionPermit
    package let lifetime: ListingLifetime
    package let downloadLifetime: ListingLifetime
    package let downloadGeneration: UUID
    fileprivate let name: String?
    fileprivate let publisher: String
    fileprivate let policy: CachePolicy
    fileprivate let body: UUID?
    fileprivate let wasFresh: Bool
    fileprivate let now: @Sendable () -> Date
    fileprivate var saved: SavedPosition?

    /// Scheduling hint only. The store verifies the current default and
    /// publisher policy again before reporting its status or opening bytes.
    package var mayNeedPreview: Bool { body != nil && policy.mayPin(at: now()) }

    /// Keep a visible row's work only within the same window grant and live
    /// store generation. Position and reading order come from the new listing.
    fileprivate mutating func preserveInspection(from previous: Self?) {
        guard let previous, permit === previous.permit, lifetime === previous.lifetime, lifetime.isCurrent,
            downloadGeneration == previous.downloadGeneration,
            revision == previous.revision, body == previous.body, policy == previous.policy,
            wasFresh == previous.wasFresh, pinned == previous.pinned,
            schedule == previous.schedule, checkDate == previous.checkDate,
            savedUpdate == previous.savedUpdate, onlineUpdate == previous.onlineUpdate,
            downloaded == previous.downloaded
        else { return }
        inspection = previous.inspection
    }
}

extension LibraryStore {
    /// Intentional moves do not invalidate an inspection of the same body.
    /// Re-read just this record under the observing window's own authority.
    package func updatingPosition(of entry: RememberedLink) throws -> RememberedLink {
        try CatalogDatabase.transaction(files, .read, permit: entry.permit) { db in
            let record = try db.document(entry.id)
            let current = try record.revision(record.defaultRevision)
            guard record.downloadGeneration == entry.downloadGeneration,
                current.id == entry.revision, current.response.policy == entry.policy
            else {
                throw ReadingError.stale
            }
            var updated = entry
            updated.readDate = record.lastRead ?? .distantPast
            updated.saved = record.history?.position(
                for: current.id, allowingText: current.response.policy.allowsQuotedAnchors)
            return updated
        }
    }

    package nonisolated func delayUntilRefresh(_ deadline: Date) -> TimeInterval {
        min(86_400, max(0, deadline.timeIntervalSince(now())))
    }

    public func linkedItems(permit: SessionPermit) throws -> [RememberedLink] {
        try linkedItems(permit: permit, preservingInspectionsOf: [])
    }

    package func linkedItems(permit: SessionPermit, preservingInspectionsOf previous: [RememberedLink])
        throws -> [RememberedLink]
    {
        let prior = Dictionary(uniqueKeysWithValues: previous.lazy.map { ($0.id, $0) })
        return try CatalogDatabase.transaction(files, .read, permit: permit) { db in
            let date = now()
            return try db.ids(.document).map { id in
                try Task.checkCancellation()
                let record = try db.document(id)
                let current = try record.revision(record.defaultRevision)
                let publisher = try record.revision(record.publisher)
                // Rolling back after a withdrawal does not create an online offer.
                // Use the Reader's choices for the revision Resume will open.
                var entry = RememberedLink(
                    id: id, revision: current.id, readDate: record.lastRead ?? .distantPast,
                    checkDate: record.onlineChange ?? publisher.response.policy.verifiedAt,
                    pinned: record.pinned, schedule: record.updates,
                    savedUpdate: try record.canOfferUpdate(from: current.id),
                    onlineUpdate: record.hasOnlineUpdate(for: current.id),
                    downloaded: record.revisions.values.contains { $0.body != nil },
                    permit: permit, lifetime: changes.lifetime(for: id),
                    downloadLifetime: changes.downloadLifetime(for: id),
                    downloadGeneration: record.downloadGeneration,
                    name: current.response.policy.allowsQuotedAnchors ? current.title : nil,
                    publisher: record.source.host, policy: current.response.policy, body: current.body?.id,
                    wasFresh: current.response.policy.isFresh(at: date), now: now,
                    saved: record.history?.position(
                        for: current.id, allowingText: current.response.policy.allowsQuotedAnchors))
                entry.preserveInspection(from: prior[id])
                return entry
            }.sorted {
                $0.readDate == $1.readDate ? $0.id.uuidString < $1.id.uuidString : $0.readDate > $1.readDate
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
