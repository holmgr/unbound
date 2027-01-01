import Foundation

extension WindowSession {
    @discardableResult
    public func acceptSavedUpdate(
        _ review: SavedUpdate, using client: LinkedLibrary? = nil,
        resolution: RevisionResolution = .automatic,
        progress: @escaping @Sendable (TransferProgress) async -> Void = { _ in }
    ) async throws -> RevisionResult {
        try require(review)
        let store = review.store
        guard client == nil || client?.store === store else { throw ReadingError.stale }
        try await store.validateSavedDecision(review)
        try require(review)
        if case .automatic = resolution, review.savedPage != nil, !review.hasTextContext {
            return .needsChoice(.missing(section: nil))
        }

        let ticket = review.ticket
        let slot = PublisherChecks.ViewSlot(checks: store.checks)
        defer { slot.finish() }
        let permit = review.choice.context.permit
        let (bytes, activation) = try await duringOpen(ticket) {
            let validation = try await (review.isPreviousVersion ? nil : client)?.validateView(
                review.document, permit: permit, ticket: ticket, intent: .update(.saved(review)), slot: slot,
                generation: review.choice.downloadGeneration, progress: progress)
            return try await store.prepare(.saved(review), validation: validation)
        }
        try require(review)
        let target: SourcePosition?
        if let previous = activation.previous {
            let mapped = try await duringOpen(ticket) {
                try await RevisionTarget.resolve(
                    previous.passage, in: bytes, permit: permit, resolution: resolution,
                    prior: activation.returnPosition
                ) {
                    try permit.check()
                    try Task.checkCancellation()
                }
            }
            try require(review)
            switch mapped {
            case .needsChoice(let result): return .needsChoice(result)
            case .position(let position): target = position
            }
        } else {
            switch resolution {
            case .beginning, .automatic: target = nil
            default: throw ReadingError.invalidPosition
            }
        }
        var request = OpenPDF(
            data: bytes, document: review.document, revision: review.id, position: target,
            mode: activation.previous?.mode)
        request.style = activation.previous?.style
        request.activation = activation
        let reading = try await open(request, ticket: ticket)
        return .displayed(reading.revision)
    }
}

extension LibraryStore {
    /// Discard a superseded offer before contacting the publisher or asking
    /// the reader to choose. Preparation and the commit check again.
    fileprivate func validateSavedDecision(_ review: SavedUpdate) throws {
        let permit = review.choice.context.permit
        let target = try CatalogDatabase.transaction(files, .read, permit: permit) { db in
            let document = try db.document(review.document)
            _ = try document.previousReading(for: review)
            return try document.target(of: .saved(review))
        }
        if review.isPreviousVersion {
            guard target.response.policy.mayPin(at: now()), try hasBody(target, permit: permit),
                target.response.policy.mayPin(at: now())
            else { throw ReadingError.restricted }
        }
    }
}
