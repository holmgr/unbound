import Foundation

/// A pending decision about one window's saved revision. No bytes, titles,
/// URLs or quoted text are carried out of the store for review.
public struct SavedUpdate: Identifiable, Sendable {
    let store: LibraryStore
    let choice: RevisionChoice
    let ticket: OpenTicket
    package let restoring: Bool
    package var inspection: UUID { choice.inspection }
    let expectedDefault: UUID
    let order: InputOrder?
    let preferences: InputOrder?
    public let savedPage: Int?
    public let hasTextContext: Bool

    public var id: UUID { choice.id }
    public var document: UUID { choice.context.document }
    public var verifiedAt: Date { choice.verifiedAt }
    public var isDeferred: Bool { choice.isDeferred }
    public var reuse: Reuse { choice.reuse }
    public var hasPreviousPosition: Bool { choice.hasPreviousPosition }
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
    fileprivate func savedUpdate(
        _ document: UUID, window: UUID, restoring: Bool, permit: SessionPermit, ticket: OpenTicket
    ) throws -> SavedUpdate? {
        let record = try CatalogDatabase.transaction(files, .read, permit: permit) {
            try $0.document(document)
        }
        let previous = try record.savedReading(restoring: restoring ? window : nil)
        let context = RevisionContext(
            permit: permit, window: window, document: document,
            displayed: previous?.revision ?? record.defaultRevision)
        guard try record.canOfferUpdate(to: context) else { return nil }
        let target = try record.revision(record.publisher)
        let policy = target.response.policy
        let present = try hasBody(target, permit: permit)
        let choice = RevisionChoice(
            id: target.id, action: .viewUpdate, isDeferred: record.deferred?[window] == target.id,
            hasPreviousPosition: record.history?.departures?[window]?[target.id] != nil,
            verifiedAt: policy.verifiedAt, reuse: present ? policy.reuse(at: now()) : .connectionRequired,
            context: context, downloadGeneration: record.downloadGeneration)
        return SavedUpdate(
            store: self, choice: choice, ticket: ticket, restoring: restoring,
            expectedDefault: record.defaultRevision, order: previous?.order,
            preferences: previous?.preferenceOrder, savedPage: previous?.passage.position.page,
            hasTextContext: previous?.passage.quote != nil)
    }
}

extension WindowSession {
    /// Review only the saved metadata and the candidate. Never open the
    /// unvalidated previous body to recover its text or construct a snapshot.
    public func reviewSavedUpdate(
        _ document: UUID, in store: LibraryStore, restoring: Bool = false
    ) async throws -> SavedUpdate? {
        let grant = try permit()
        try grant.require(store.scope)
        let ticket = try beginOpen()
        let window = id
        let offer = try await duringOpen(ticket) {
            try await store.savedUpdate(
                document, window: window, restoring: restoring, permit: grant, ticket: ticket)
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

    public func later(_ review: SavedUpdate) async throws {
        try require(review)
        try await duringOpen(review.ticket) {
            try await review.store.postpone(review.choice, saved: review)
        }
        try require(review)
        cancelOpen()
    }
}
