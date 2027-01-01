import Foundation

/// A pending decision about one window's saved revision. No bytes, titles,
/// URLs or quoted text are carried out of the store for review.
public struct SavedUpdate: Identifiable, Sendable {
    let store: LibraryStore
    fileprivate(set) var choice: RevisionChoice
    fileprivate var alternative: RevisionChoice?
    let ticket: OpenTicket
    package let restoring: Bool
    package var downloadGeneration: UUID { choice.downloadGeneration }
    package var displayedRevision: UUID { choice.context.displayed }
    package var inspection: UUID { choice.inspection }
    package var isListed: Bool {
        choice.lifetime.isCurrent && alternative?.lifetime.isCurrent != false
    }
    package var isCurrent: Bool {
        (try? choice.context.permit.permitsReuse({ offlineLifetime != 0 })) == true && isListed
    }
    let expectedDefault: UUID
    let order: InputOrder?
    let preferences: InputOrder?
    public let savedPage: Int?
    public let hasTextContext: Bool

    public var isPreviousVersion: Bool { choice.action == .rollback }
    public var id: UUID { choice.id }
    public var document: UUID { choice.context.document }
    public var verifiedAt: Date { choice.verifiedAt }
    public var isDeferred: Bool { choice.isDeferred }
    public var reuse: Reuse { choice.reuse }
    public var hasPreviousPosition: Bool { choice.hasPreviousPosition }

    /// Two independent actions from the same review. Starting another open,
    /// cancelling or completing either decision invalidates the shared ticket.
    public var previousVersion: SavedUpdate? {
        guard !isPreviousVersion, let alternative else { return nil }
        var previous = self
        previous.choice = alternative
        previous.alternative = nil
        return previous
    }

    /// A time-limited body loses offline permission at its deadline, or
    /// when the wall clock moves behind the response that authorized it.
    package var offlineLifetime: TimeInterval? {
        let limits = [choice, alternative].compactMap { option -> (verified: Date, until: Date)? in
            guard let option, case .offlineUntil(let deadline) = option.reuse else { return nil }
            return (option.verifiedAt, deadline)
        }
        guard !limits.isEmpty else { return nil }
        let now = store.now()
        return limits.map { now < $0.verified ? 0 : max(0, $0.until.timeIntervalSince(now)) }.min()
    }
}

extension StoredDocument {
    fileprivate func savedReading(restoring window: UUID?) throws -> ReadingRecord? {
        let restored = window.flatMap { history?.windows[$0] }
        let previous = restored ?? history?.focused[defaultRevision]
        if let previous {
            guard previous.style.isValid, restored != nil || previous.revision == defaultRevision else {
                throw StorageFailure.corrupt
            }
            _ = try revision(previous.revision)
        }
        return previous
    }

    /// Check the exact saved position and preferences both before mapping and
    /// inside the final write. Other windows may have moved during review.
    func previousReading(for review: SavedUpdate) throws -> ReadingRecord? {
        let context = review.choice.context
        let previous = try savedReading(restoring: review.restoring ? context.window : nil)
        guard id == context.document, defaultRevision == review.expectedDefault,
            downloadGeneration == review.choice.downloadGeneration,
            (previous?.revision ?? defaultRevision) == context.displayed,
            previous?.order == review.order, previous?.preferenceOrder == review.preferences,
            (previous?.passage.quote != nil) == review.hasTextContext
        else { throw ReadingError.stale }
        return previous
    }
}

extension LibraryStore {
    func hasOfflineAlternative(for saved: LibraryItem, window: UUID, permit: SessionPermit) throws -> Bool {
        let record = try CatalogDatabase.transaction(files, .read, permit: permit) {
            try $0.document(saved.id)
        }
        let context = RevisionContext(
            permit: permit, window: window, document: saved.id, displayed: saved.revision)
        return try offlineAlternative(in: record, for: context) != nil
    }

    private func offlineAlternative(in record: StoredDocument, for context: RevisionContext) throws
        -> (revision: StoredRevision, reuse: Reuse)?
    {
        // Verification can run across a deadline. Test before reading, then
        // keep looking if this copy is no longer reusable after the read.
        func verifiedReuse(_ revision: StoredRevision) throws -> Reuse? {
            let policy = revision.response.policy
            guard policy.mayPin(at: now()), try hasBody(revision, permit: context.permit) else { return nil }
            let reuse = policy.reuse(at: now())
            switch reuse {
            case .offline, .offlineUntil: return reuse
            case .onlineOnly, .connectionRequired: return nil
            }
        }
        if try verifiedReuse(record.revision(context.displayed)) != nil { return nil }
        // A restored window can predate the current default and both
        // retained predecessors. Look for one usable copy before limiting the UI.
        for id in try record.retainedRollbacks(for: context) {
            try Task.checkCancellation()
            let previous = try record.revision(id)
            if let reuse = try verifiedReuse(previous) { return (previous, reuse) }
        }
        return nil
    }

    fileprivate func savedUpdate(
        _ document: UUID, window: UUID, restoring: Bool, permit: SessionPermit, ticket: OpenTicket,
        includingPrevious: Bool, renewing review: SavedUpdate? = nil
    ) throws -> SavedUpdate? {
        let record = try CatalogDatabase.transaction(files, .read, permit: permit) {
            try $0.document(document)
        }
        let previous: ReadingRecord?
        if let review {
            previous = try record.previousReading(for: review)
            let target = try record.target(of: .saved(review))
            if !target.response.policy.mayPin(at: now()) {
                // This was an explicit validation. Keep the same consent for
                // a second required check, but observe the renewed policy.
                var renewed = review
                renewed.choice.lifetime = changes.readingLifetime(for: record.id, revision: target.id)
                renewed.alternative = nil
                return renewed
            }
        } else {
            previous = try record.savedReading(restoring: restoring ? window : nil)
        }
        let context = RevisionContext(
            permit: permit, window: window, document: document,
            displayed: previous?.revision ?? record.defaultRevision)
        func choice(_ target: StoredRevision, action: RevisionChoice.Action, reuse: Reuse) -> RevisionChoice {
            RevisionChoice(
                id: target.id, action: action,
                isDeferred: action == .viewUpdate && record.deferred?[window] == target.id,
                hasPreviousPosition: record.history?.departures?[window]?[target.id] != nil,
                verifiedAt: target.response.policy.verifiedAt, reuse: reuse,
                lifetime: changes.readingLifetime(for: record.id, revision: target.id),
                context: context, downloadGeneration: record.downloadGeneration)
        }
        var update: RevisionChoice?
        if try record.canOfferUpdate(to: context) {
            let target = try record.revision(record.publisher)
            let reuse =
                try hasBody(target, permit: permit)
                ? target.response.policy.reuse(at: now()) : .connectionRequired
            update = choice(target, action: .viewUpdate, reuse: reuse)
        }
        // Permission to store a publisher update does not imply permission to
        // read it offline. Keep the two actions distinct through activation.
        var rollback: RevisionChoice?
        if includingPrevious, update == nil || update?.reuse == .connectionRequired,
            let prior = try offlineAlternative(in: record, for: context)
        {
            rollback = choice(prior.revision, action: .rollback, reuse: prior.reuse)
        }
        guard let selected = update ?? rollback else { return nil }
        return SavedUpdate(
            store: self, choice: selected, alternative: update == nil ? nil : rollback, ticket: ticket,
            restoring: restoring,
            expectedDefault: record.defaultRevision, order: previous?.order,
            preferences: previous?.preferenceOrder, savedPage: previous?.passage.position.page,
            hasTextContext: previous?.passage.quote != nil)
    }
}

extension WindowSession {
    /// Review only the saved metadata and the candidate. Never open the
    /// unvalidated previous body to recover its text or construct a snapshot.
    public func reviewSavedUpdate(
        _ document: UUID, in store: LibraryStore, restoring: Bool = false,
        includingPrevious: Bool = false
    ) async throws -> SavedUpdate? {
        let grant = try permit()
        try grant.require(store.scope)
        let ticket = try beginOpen()
        let window = id
        let offer = try await duringOpen(ticket) {
            try await store.savedUpdate(
                document, window: window, restoring: restoring, permit: grant, ticket: ticket,
                includingPrevious: includingPrevious)
        }
        try validate(grant)
        try requirePending(ticket)
        try Task.checkCancellation()
        if offer == nil { cancelOpen() }
        return offer
    }

    func require(_ review: SavedUpdate) throws {
        try validate(review.choice.context.permit)
        guard review.choice.context.window == id else { throw ReadingError.stale }
        try requirePending(review.ticket)
        try Task.checkCancellation()
    }

    /// Validation can make this exact update reusable while mapping a passage.
    /// Keep the open ticket and the original action if it still needs a connection.
    package func savedPassageOffer(_ review: SavedUpdate) async throws -> SavedUpdate {
        try require(review)
        guard review.reuse == .connectionRequired, !review.isPreviousVersion else { return review }
        let context = review.choice.context
        let current = try await duringOpen(review.ticket) {
            try await review.store.savedUpdate(
                review.document, window: context.window, restoring: review.restoring,
                permit: context.permit, ticket: review.ticket, includingPrevious: false, renewing: review)
        }
        try require(review)
        guard let current, current.id == review.id else { throw ReadingError.stale }
        return current
    }

    public func later(_ review: SavedUpdate) async throws {
        try require(review)
        try await duringOpen(review.ticket) {
            try await review.store.postpone(review.choice, saved: review)
        }
        try require(review)
        cancelOpen()
    }
}
