import Foundation
import Observation
import os

/// One generation for a listing or a displayed revision. A policy or body change
/// withdraws already published values before a window starts its next read.
/// A generation carries no document data or grant.
@Observable package final class ListingLifetime: Sendable {
    package let id = UUID()
    private let live = OSAllocatedUnfairLock(initialState: true)

    package var isCurrent: Bool {
        access(keyPath: \.isCurrent)
        return live.withLock { $0 }
    }

    fileprivate func withdraw() {
        live.withLock { $0 = false }
    }
}

extension ListingLifetime: ReadingSurface {
    @MainActor package func clearReading() {
        withMutation(keyPath: \.isCurrent) { withdraw() }
    }
}

@MainActor package protocol LibraryObserver: AnyObject {
    var session: WindowSession { get }
    func localFileChanged(_ document: UUID, removed: Bool)
    func readingOrderChanged(_ document: UUID)
    func bookmarksChanged(_ document: UUID)
    func downloadLimitChanged()
    func linkedDocumentChanged(_ document: UUID, removed: LinkRemoval.Action?)
}

/// A comparison must not keep the reading or its grant alive. Each successful
/// opening has its own lease, even when two windows show the same revision.
struct DisplayMatch: Sendable {
    private let revision: UUID
    private weak var lease: RevisionLease?
    private weak var permit: SessionPermit?
    private let deadline: WindowDeadline.Check?
    let match: SourcePDF.Match

    init(revision: UUID, lease: RevisionLease, permit: SessionPermit, match: SourcePDF.Match) throws {
        self.revision = revision
        self.match = match
        self.lease = lease
        self.permit = permit
        deadline = try permit.checkedDeadline()
    }

    var currentRevision: UUID? {
        guard let permit, deadline?.expired(at: .now) != true,
            (try? permit.checkRevocation()) != nil, lease != nil
        else { return nil }
        return revision
    }
}

/// Scoped to the store that owns the documents. There is no global stream of
/// private document IDs and observing a store cannot extend a window's life.
@MainActor @Observable package final class LibraryChanges {
    nonisolated init() {}
    let warnings = WarningWrites()
    private typealias Lifetimes = OSAllocatedUnfairLock<[UUID: ListingLifetime]>
    private nonisolated let listings = Lifetimes(initialState: [:])
    private nonisolated let downloads = Lifetimes(initialState: [:])
    enum Use: Sendable { case reuse, bookmarkStorage }
    private struct Reading: Sendable {
        let document: UUID
        let revision: UUID
        let use: Use
        weak var lifetime: ListingLifetime?
    }
    private nonisolated let readings = OSAllocatedUnfairLock(initialState: [Reading]())
    @ObservationIgnored private lazy var sessions = NSHashTable<WindowSession>.weakObjects()
    private var localRemovals = Set<UUID>()

    @ObservationIgnored private lazy var observers = NSHashTable<AnyObject>.weakObjects()

    nonisolated func lifetime(for document: UUID) -> ListingLifetime {
        lifetime(for: document, in: listings)
    }

    // Revalidation or a pin change can retire a listing while the same
    // publisher is still a valid choice. Only removal ends this lifetime.
    package nonisolated func downloadLifetime(for document: UUID) -> ListingLifetime {
        lifetime(for: document, in: downloads)
    }

    private nonisolated func lifetime(for document: UUID, in registry: Lifetimes) -> ListingLifetime {
        registry.withLock { current in
            if let lifetime = current[document] { return lifetime }
            let lifetime = ListingLifetime()
            current[document] = lifetime
            return lifetime
        }
    }

    nonisolated func owns(_ lifetime: ListingLifetime, for document: UUID) -> Bool {
        listings.withLock { $0[document] === lifetime }
    }

    private func invalidate(_ document: UUID) {
        let prior = listings.withLock { $0.removeValue(forKey: document) }
        prior?.clearReading()
    }

    /// Once the default pointer commits, an inspection of the old listing
    /// cannot speak for it, even while the writer is retiring old downloads.
    nonisolated func withdrawLinkListing(_ document: UUID) {
        guard let prior = listings.withLock({ $0.removeValue(forKey: document) }) else { return }
        prior.withdraw()
        Task { @MainActor in prior.clearReading() }
    }

    // A window can still display A after B becomes the Library default.
    // Only the windows themselves retain these revision-specific observations.
    nonisolated func readingLifetime(
        for document: UUID, revision: UUID, use: Use = .reuse
    ) -> ListingLifetime {
        readings.withLock { entries in
            entries.removeAll { $0.lifetime == nil }
            if let current = entries.first(where: {
                $0.document == document && $0.revision == revision && $0.use == use
            })?.lifetime {
                return current
            }
            let lifetime = ListingLifetime()
            entries.append(Reading(document: document, revision: revision, use: use, lifetime: lifetime))
            return lifetime
        }
    }

    /// The policy journal can deny reuse before the catalog commit and
    /// cleanup finish. Withdraw access synchronously, without calling a UI
    /// observer from the store or holding the registry lock across a callback.
    nonisolated func restrictReuse(of revisions: [UUID], in record: StoredDocument) {
        // A revalidation requirement withdraws quotes. Coordinates can
        // still be saved unless storage permission itself was withdrawn.
        withdraw(record.id, includingListing: revisions.contains(record.defaultRevision)) { id, use in
            revisions.contains(id)
                && (use == .reuse || record.revisions[id]?.response.policy.allowsStorage != true)
        }
    }

    /// Both removal actions retire every saved copy, even when some
    /// revisions no longer have a body in the catalog.
    nonisolated func removedDownloads(for document: UUID) {
        withdraw(document, includingListing: true, removing: true) { _, _ in true }
    }

    /// Retention can only select previous versions. Keep the current
    /// reading and the publisher's offered version available.
    nonisolated func retiredDownloads(_ revisions: Set<UUID>, in document: UUID, lastCopy: Bool) {
        withdraw(document, includingListing: lastCopy) { id, _ in revisions.contains(id) }
    }

    private nonisolated func withdraw(
        _ document: UUID, includingListing: Bool, removing: Bool = false,
        matching: @Sendable (UUID, Use) -> Bool
    ) {
        var prior = readings.withLock { entries in
            var affected: [ListingLifetime] = []
            entries.removeAll { entry in
                guard let lifetime = entry.lifetime else { return true }
                guard entry.document == document, matching(entry.revision, entry.use) else { return false }
                affected.append(lifetime)
                return true
            }
            return affected
        }
        if includingListing, let listing = listings.withLock({ $0.removeValue(forKey: document) }) {
            prior.append(listing)
        }
        if removing, let download = downloads.withLock({ $0.removeValue(forKey: document) }) {
            prior.append(download)
        }
        guard !prior.isEmpty else { return }
        for lifetime in prior { lifetime.withdraw() }
        Task { @MainActor [prior] in
            for lifetime in prior { lifetime.clearReading() }
        }
    }

    package func observe(_ observer: any LibraryObserver) {
        observers.add(observer)
    }

    private func notify(_ document: UUID, removed: Bool, in store: LibraryStore, except: SessionPermit? = nil)
    {
        for case let observer as any LibraryObserver in observers.allObjects {
            let session = observer.session
            guard let permit = try? session.permit(), permit !== except,
                (try? permit.require(store.scope)) != nil
            else { continue }
            observer.localFileChanged(document, removed: removed)
        }
    }

    /// Announce only the opaque identity. Every observing reader must
    /// authorize its own inspection of the policy for its displayed copy.
    func changedLink(_ document: UUID, in store: LibraryStore, removed: LinkRemoval.Action? = nil) {
        invalidate(document)
        notifyLink(document, in: store, removed: removed)
    }

    /// Recovery has already withdrawn just the retired revisions and, if
    /// needed, the last download. Leave the current listing intact.
    nonisolated func retiredHistory(_ documents: Set<UUID>, in store: LibraryStore) {
        guard !documents.isEmpty else { return }
        Task { @MainActor in
            for document in documents { notifyLink(document, in: store, removed: nil) }
        }
    }

    func notifyLink(_ document: UUID, in store: LibraryStore, removed: LinkRemoval.Action? = nil) {
        for case let observer as any LibraryObserver in observers.allObjects {
            guard let permit = try? observer.session.permit(),
                (try? permit.require(store.scope)) != nil
            else { continue }
            observer.linkedDocumentChanged(document, removed: removed)
        }
    }

    func changedBookmarks(_ document: UUID, in store: LibraryStore, from writer: WindowSession) {
        for case let observer as any LibraryObserver in observers.allObjects {
            guard observer.session !== writer, let permit = try? observer.session.permit(),
                (try? permit.require(store.scope)) != nil
            else { continue }
            observer.bookmarksChanged(document)
        }
    }

    func moved(in document: UUID, store: LibraryStore) {
        for case let observer as any LibraryObserver in observers.allObjects {
            guard let permit = try? observer.session.permit(), (try? permit.require(store.scope)) != nil
            else { continue }
            observer.readingOrderChanged(document)
        }
    }

    func changedLimit(in store: LibraryStore) {
        for case let observer as any LibraryObserver in observers.allObjects {
            guard let permit = try? observer.session.permit(), (try? permit.require(store.scope)) != nil
            else { continue }
            observer.downloadLimitChanged()
        }
    }

    func retainedLocal(_ document: UUID, in store: LibraryStore, from writer: SessionPermit) {
        invalidate(document)
        notify(document, removed: false, in: store, except: writer)
    }

    // At COMMIT the old grant or revision is already obsolete. The writer
    // may close or lock before it returns from the catalog transaction.
    nonisolated func replacedLocal(_ document: UUID, in store: LibraryStore, from writer: SessionPermit) {
        let prior = listings.withLock { $0.removeValue(forKey: document) }
        prior?.withdraw()
        Task { @MainActor in
            prior?.clearReading()
            notify(document, removed: false, in: store, except: writer)
        }
    }

    func watch(_ session: WindowSession) {
        sessions.add(session)
    }

    func displayedMatches(
        _ attempt: RefreshAttempt, comparing comparison: SourcePDF.Comparison, in store: LibraryStore
    ) async throws -> [DisplayMatch] {
        var matches = [DisplayMatch]()
        for session in sessions.allObjects {
            try Task.checkCancellation()
            try attempt.permit.require(store.scope)
            if let match = await session.matchingDisplay(attempt, comparing: comparison, in: store) {
                matches.append(match)
            }
        }
        return matches
    }

    // Check and reserve in a single turn on the same actor that captures
    // edits. No window can start saving a page or bookmark in the gap.
    func beginLocalRemoval(_ document: UUID, in store: LibraryStore) throws {
        guard !sessions.allObjects.contains(where: { $0.hasUnfinishedEdits(for: document, in: store) })
        else { throw PendingLocalEdits() }
        guard localRemovals.insert(document).inserted else { throw ReadingError.stale }
    }

    func isRemovingLocal(_ document: UUID) -> Bool { localRemovals.contains(document) }

    func endLocalRemoval(_ document: UUID) { localRemovals.remove(document) }

    func forgotLocal(_ document: UUID, in store: LibraryStore) {
        invalidate(document)
        notify(document, removed: true, in: store)
        for session in sessions.allObjects {
            session.didForgetLocal(document, in: store)
        }
    }
}
