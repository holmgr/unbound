import Foundation

extension WindowSession {
    @discardableResult
    public func openLinked(
        _ document: UUID, using client: LinkedLibrary, restoring: Bool = false,
        progress: @escaping @Sendable (TransferProgress) async -> Void = { _ in }
    ) async throws -> ReadingSnapshot {
        let grant = try permit()
        try grant.require(client.store.scope)
        let ticket = try beginOpen()
        let slot = PublisherChecks.ViewSlot(checks: client.store.checks)
        defer { slot.finish() }
        let window = restoring ? id : nil
        let request = try await duringOpen(ticket) {
            try await client.explicitOpen(
                document, permit: grant, ticket: ticket, slot: slot, restoring: window, progress: progress)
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
        try input.validate(in: self)
        let grant = try permit()
        try grant.require(client.store.scope)
        let ticket = try beginOpen()
        let slot = PublisherChecks.ViewSlot(checks: client.store.checks)
        defer { slot.finish() }
        let request = try await duringOpen(ticket) {
            if let id = try await client.store.linkedDocument(for: input.source, permit: grant) {
                return try await client.explicitOpen(
                    id, permit: grant, ticket: ticket, slot: slot, progress: progress)
            }
            do {
                return try await client.download(
                    input.source, permit: grant, ticket: ticket, updates: input.updates, progress: progress
                ).0
            } catch StorageFailure.conflict {
                // A concurrent first open may have won the registration race.
                // Keep its identity and update preference, even if ours differed.
                guard let id = try await client.store.linkedDocument(for: input.source, permit: grant)
                else { throw StorageFailure.conflict }
                return try await client.explicitOpen(
                    id, permit: grant, ticket: ticket, slot: slot, progress: progress)
            }
        }
        try Task.checkCancellation()
        try validate(grant)
        return try await open(request, ticket: ticket)
    }
}

extension LinkedLibrary {
    /// An explicit user open can reconnect. Restored windows use openSaved
    /// and never infer network permission from a stored window identifier.
    fileprivate func explicitOpen(
        _ document: UUID, permit: SessionPermit, ticket: OpenTicket, slot: PublisherChecks.ViewSlot,
        restoring window: UUID? = nil, progress: @escaping @Sendable (TransferProgress) async -> Void
    ) async throws -> OpenPDF {
        do {
            return try await store.reopen(document, permit: permit, restoring: window)
        } catch {
            switch error {
            case ReadingError.restricted, StorageFailure.notFound, StorageFailure.corrupt:
                // Require a readable catalog. A local integrity failure is
                // repairable only for a known source and a missing/bad body.
                let saved = try await store.item(document, permit: permit, restoring: window)
                guard saved.reuse == .connectionRequired else { throw error }
                // A check now describes the publisher's new revision. It cannot
                // authorize the older default. Review the saved offer first.
                guard !saved.hasOnlineUpdate, saved.publisher == saved.revision else {
                    throw ReadingError.stale
                }
            default: throw error
            }
        }
        try Task.checkCancellation()
        let validation = try await validateView(
            document, permit: permit, ticket: ticket, slot: slot, progress: progress)
        return try await store.reopen(document, permit: permit, restoring: window, validation: validation)
    }
}
