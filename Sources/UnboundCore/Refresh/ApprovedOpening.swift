import Foundation

extension WindowSession {
    @discardableResult
    public func openLinked(
        _ document: UUID, using client: LinkedLibrary, restoring: Bool = false, reconnecting: Bool = false,
        progress: @escaping @Sendable (TransferProgress) async -> Void = { _ in }
    ) async throws -> ReadingSnapshot {
        try await openLinked(
            document, using: client, restoring: restoring, reconnecting: reconnecting,
            generation: nil, progress: progress)
    }

    @discardableResult
    package func openLinked(
        _ document: UUID, using client: LinkedLibrary, restoring: Bool, reconnecting: Bool,
        generation: UUID?, expecting revision: UUID? = nil,
        progress: @escaping @Sendable (TransferProgress) async -> Void
    ) async throws -> ReadingSnapshot {
        let grant = try permit()
        try grant.require(client.store.scope)
        let ticket = try beginOpen()
        let slot = PublisherChecks.ViewSlot(checks: client.store.checks)
        defer { slot.finish() }
        let window = restoring ? id : nil
        let reviewWindow = reconnecting ? nil : id
        let request = try await duringOpen(ticket) {
            try await client.explicitOpen(
                document, permit: grant, ticket: ticket, slot: slot, restoring: window,
                generation: generation, expecting: revision, reviewIn: reviewWindow, progress: progress)
        }
        try Task.checkCancellation()
        try validate(grant)
        return try await open(request, ticket: ticket)
    }

    @discardableResult
    public func openApproved(
        _ input: ApprovedLink, using client: LinkedLibrary,
        progress: @escaping @Sendable (TransferProgress) async -> Void = { _ in }
    ) async throws -> ReadingSnapshot {
        try await openApproved(input, using: client, identified: nil, progress: progress)
    }

    package func openApproved(
        _ input: ApprovedLink, using client: LinkedLibrary,
        identified: (@MainActor @Sendable (PublisherRegistration) -> Void)?,
        progress: @escaping @Sendable (TransferProgress) async -> Void
    ) async throws -> ReadingSnapshot {
        try input.validate(in: self)
        let grant = try permit()
        try grant.require(client.store.scope)
        let ticket = try beginOpen()
        let slot = PublisherChecks.ViewSlot(checks: client.store.checks)
        defer { slot.finish() }
        let window = id
        let request = try await duringOpen(ticket) {
            try await client.download(
                input.source, permit: grant, ticket: ticket, updates: input.updates, slot: slot,
                reviewIn: window, approval: input.approval, identified: identified,
                progress: progress
            ).0
        }
        try Task.checkCancellation()
        try validate(grant)
        return try await open(request, ticket: ticket)
    }
}

extension LinkedLibrary {
    /// An explicit user open can reconnect. Restored windows use openSaved
    /// and never infer network permission from a stored window identifier.
    func explicitOpen(
        _ document: UUID, permit: SessionPermit, ticket: OpenTicket, slot: PublisherChecks.ViewSlot,
        restoring window: UUID? = nil, generation: UUID? = nil, expecting expectedRevision: UUID? = nil,
        reviewIn reviewWindow: UUID? = nil,
        progress: @escaping @Sendable (TransferProgress) async -> Void
    ) async throws -> OpenPDF {
        let expected: UUID
        if let generation {
            expected = generation
        } else {
            expected = try await store.downloadGeneration(document, permit: permit)
        }
        let revision: UUID
        do {
            return try await store.reopen(
                document, permit: permit, restoring: window, generation: expected, expecting: expectedRevision
            )
        } catch {
            switch error {
            case ReadingError.restricted, StorageFailure.notFound, StorageFailure.corrupt:
                // Require a readable catalog. A local integrity failure is
                // repairable only for a known source and a missing/bad body.
                let saved = try await store.item(document, permit: permit, restoring: window)
                if let expectedRevision, saved.revision != expectedRevision { throw ReadingError.stale }
                guard saved.reuse == .connectionRequired else { throw error }
                // A check now describes the publisher's new revision. It cannot
                // authorize the older default. Review the saved offer first.
                guard !saved.hasOnlineUpdate, saved.publisher == saved.revision else {
                    throw ReadingError.stale
                }
                revision = saved.revision
                // Let the reader decide before spending a network request on
                // validation. Only an explicit Reconnect bypasses this offer.
                if let reviewWindow,
                    try await store.hasOfflineAlternative(
                        for: saved, window: reviewWindow, permit: permit)
                {
                    throw ReadingError.restricted
                }
            default: throw error
            }
        }
        try Task.checkCancellation()
        let validation = try await validateView(
            document, permit: permit, ticket: ticket,
            intent: .reconnect(revision: revision, restoring: window),
            slot: slot, generation: expected, progress: progress)
        return try await store.reopen(
            document, permit: permit, restoring: window, validation: validation, generation: expected,
            expecting: revision)
    }
}
