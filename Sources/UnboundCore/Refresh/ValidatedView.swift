import Foundation

/// A queued reader may have waited behind a publisher change. Check the
/// decision in the reservation transaction, before recording a new attempt.
enum ViewIntent: Sendable {
    case transfer(revision: UUID, restoring: UUID?)
    case reconnect(revision: UUID, restoring: UUID?)
    case update(RevisionDecision)

    func require(_ record: StoredDocument, in store: LibraryStore, permit: SessionPermit) throws {
        switch self {
        case .transfer(let revision, let window):
            // A transfer can ask a publisher to return to the saved edition.
            // It cannot adopt a peer's different choice while queued.
            let restored = window.flatMap { record.history?.windows[$0]?.revision }
            guard (restored ?? record.defaultRevision) == revision else { throw ReadingError.stale }
        case .reconnect(let revision, let window):
            let restored = window.flatMap { record.history?.windows[$0]?.revision }
            // A policy withdrawal for identical bytes keeps the revision ID
            // but requires a separate Open Online decision.
            guard try record.pendingOnlineVersion() == nil, record.publisher == revision,
                (restored ?? record.defaultRevision) == revision
            else { throw ReadingError.stale }
        case .update(let decision):
            let choice = decision.choice
            guard choice.context.permit === permit, choice.action == .viewUpdate else {
                throw ReadingError.stale
            }
            _ = try record.target(of: decision)
            if case .saved(let review) = decision {
                guard review.store === store else { throw ReadingError.stale }
                _ = try record.previousReading(for: review)
            }
        }
    }
}

/// A publisher acknowledgment belongs to one open ticket. Neither a timestamp nor
/// an automatic refresh can produce this capability for a later reader.
struct ViewValidation: Sendable {
    private let attempt: RefreshAttempt
    private let ticket: UUID
    private let validatedRevision: UUID

    fileprivate init(attempt: RefreshAttempt, ticket: OpenTicket, validatedRevision: UUID) {
        self.validatedRevision = validatedRevision
        self.attempt = attempt
        self.ticket = ticket.id
    }

    func require(_ grant: SessionPermit, ticket: OpenTicket?) throws {
        guard grant === attempt.permit, ticket?.id == self.ticket else { throw ReadingError.stale }
        try grant.check()
    }

    func require(_ document: StoredDocument, revision: StoredRevision, permit: SessionPermit) throws {
        guard permit === attempt.permit, document.id == attempt.document,
            revision.id == validatedRevision, document.publisher == revision.id,
            document.validatedBy == attempt.id
        else { throw ReadingError.stale }
        guard revision.response.policy.allowsStorage else { throw ReadingError.restricted }
        try permit.check()
    }
}

extension LibraryStore {
    /// A 200 can return the default again after an unaccepted update.
    /// Bind this ticket to the actual verified bytes, never to the earlier request's validator.
    fileprivate func validatedRevision(for attempt: RefreshAttempt) throws -> UUID {
        try CatalogDatabase.transaction(files, .read, permit: attempt.permit) { db in
            let record = try db.document(attempt.document)
            guard record.validatedBy == attempt.id else { throw ReadingError.stale }
            return try record.revision(record.publisher).id
        }
    }
}

extension LinkedLibrary {
    func validateView(
        _ document: UUID, permit: SessionPermit, ticket: OpenTicket, intent: ViewIntent,
        slot: PublisherChecks.ViewSlot? = nil, generation: UUID? = nil,
        requirePassage: WindowSession.PassageCheck? = nil,
        progress: @escaping @Sendable (TransferProgress) async -> Void
    ) async throws -> ViewValidation {
        try permit.require(store.scope)
        let reservation = slot ?? PublisherChecks.ViewSlot(checks: store.checks)
        guard reservation.checks === store.checks else { throw ReadingError.stale }
        defer { if slot == nil { reservation.finish() } }
        let expected: UUID
        if let generation {
            expected = generation
        } else {
            expected = try await store.downloadGeneration(document, permit: permit)
        }
        try await reservation.wait(for: document, permit: permit)
        try await requirePassage?()
        var attempt = try await store.prepareRefresh(
            document, permit: permit, downloadGeneration: expected, view: intent)
        attempt.requirePassage = requirePassage
        switch try await check(attempt, automatic: false, progress: progress) {
        case .unchanged:
            let target = try await store.validatedRevision(for: attempt)
            // A 200 matching a peer's new default also counts as unchanged.
            switch intent {
            case .transfer(let revision, _), .reconnect(let revision, _):
                guard target == revision else { throw ReadingError.stale }
            case .update: break
            }
            return ViewValidation(attempt: attempt, ticket: ticket, validatedRevision: target)
        case .candidate: throw ReadingError.stale
        case .onlineOnly: throw ReadingError.restricted
        case .retryUnconditionally: throw TransportFailure.invalidResponse
        }
    }
}

extension WindowSession {
    @discardableResult
    public func openValidated(
        _ document: UUID, using client: LinkedLibrary, restoring: Bool = false,
        progress: @escaping @Sendable (TransferProgress) async -> Void = { _ in }
    ) async throws -> ReadingSnapshot {
        let grant = try permit()
        let ticket = try beginOpen()
        let slot = PublisherChecks.ViewSlot(checks: client.store.checks)
        defer { slot.finish() }
        let window = restoring ? id : nil
        let request = try await duringOpen(ticket) {
            let target = try await client.store.publisherTarget(document, permit: grant, restoring: window)
            let validation = try await client.validateView(
                document, permit: grant, ticket: ticket,
                intent: .transfer(revision: target.revision, restoring: window), slot: slot,
                generation: target.generation, progress: progress)
            return try await client.store.reopen(
                document, permit: grant, restoring: window, validation: validation,
                generation: target.generation, expecting: target.revision)
        }
        try validate(grant)
        return try await open(request, ticket: ticket)
    }
}

extension WindowSession {
    @discardableResult
    public func activate(
        _ choice: RevisionChoice, using client: LinkedLibrary, resolution: RevisionResolution = .automatic,
        progress: @escaping @Sendable (TransferProgress) async -> Void = { _ in }
    ) async throws -> RevisionResult {
        let context = choice.context
        try require(context)
        guard choice.action == .viewUpdate else { throw ReadingError.restricted }
        let decision = RevisionDecision.displayed(choice, try captureProgress(.restoreWindow).record)
        let ticket = try beginOpen()
        let requirePassage = passageCheck(for: ticket)
        let slot = PublisherChecks.ViewSlot(checks: client.store.checks)
        defer { slot.finish() }
        let (bytes, activation) = try await duringOpen(ticket) {
            let validation = try await client.validateView(
                context.document, permit: context.permit, ticket: ticket, intent: .update(decision),
                slot: slot, generation: choice.downloadGeneration,
                requirePassage: requirePassage, progress: progress)
            return try await client.store.prepare(decision, validation: validation)
        }
        try requirePending(ticket)
        return try await displayRevision(
            bytes, activation: activation, ticket: ticket, resolution: resolution)
    }
}
