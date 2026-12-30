import Foundation

/// Permission to request a new current view, never a copy of the checked PDF.
public struct OnlineUpdate: Identifiable, Sendable {
    public let id = UUID()
    public let document: UUID
    public let isDeferred: Bool
    public var host: String? { (try? permit.check()) == nil ? nil : publisher }
    fileprivate let publisher: String
    fileprivate let generation: UUID
    package let downloadGeneration: UUID
    fileprivate let permit: SessionPermit
    fileprivate let opening: UUID?
    fileprivate let store: LibraryStore
}

extension StoredDocument {
    func pendingOnlineVersion() throws -> UUID? {
        let response = try revision(publisher).response
        guard onlineChange != nil || !response.policy.allowsStorage else { return nil }
        // Catalogs predating the per-check token can use their last stored
        // revision once. Every subsequent restricted response rotates the token.
        return onlineGeneration ?? publisher
    }
}

struct OnlineAccess: Sendable {
    let store: LibraryStore
    let document: UUID
    let generation: UUID
    let downloadGeneration: UUID
    let permit: SessionPermit
    let ticket: UUID
}

extension LibraryStore {
    fileprivate func onlineOffer(_ document: UUID, window: UUID, opening: UUID?, permit: SessionPermit) throws
        -> OnlineUpdate?
    {
        try CatalogDatabase.transaction(files, .read, permit: permit) { db in
            let record = try db.document(document)
            guard let generation = try record.pendingOnlineVersion() else { return nil }
            return OnlineUpdate(
                document: document, isDeferred: record.deferred?[window] == generation,
                publisher: record.source.host, generation: generation,
                downloadGeneration: record.downloadGeneration,
                permit: permit, opening: opening, store: self)
        }
    }

    fileprivate func postponeOnline(_ offer: OnlineUpdate, for window: UUID, displaying revision: UUID) throws
    {
        try CatalogDatabase.transaction(files, .write, permit: offer.permit) { db in
            var record = try db.document(offer.document)
            guard record.hasOnlineUpdate(for: revision),
                record.downloadGeneration == offer.downloadGeneration,
                try record.pendingOnlineVersion() == offer.generation
            else {
                throw ReadingError.stale
            }
            // Only a per-window choice and an opaque token are retained.
            var deferred = record.deferred ?? [:]
            deferred[window] = offer.generation
            record.deferred = deferred
            try db.save(record)
        }
    }

    func validateOnline(_ access: OnlineAccess) throws {
        try CatalogDatabase.transaction(files, .read, permit: access.permit) { db in
            let record = try db.document(access.document)
            guard record.downloadGeneration == access.downloadGeneration,
                try record.pendingOnlineVersion() == access.generation, record.refreshID == nil
            else {
                throw ReadingError.stale
            }
        }
    }
}

extension LinkedLibrary {
    fileprivate func freshView(
        _ offer: OnlineUpdate, ticket: OpenTicket, slot: PublisherChecks.ViewSlot,
        progress: @escaping @Sendable (TransferProgress) async -> Void
    ) async throws -> OpenPDF {
        try await slot.wait(for: offer.document, permit: offer.permit)
        let attempt = try await store.prepareRefresh(
            offer.document, permit: offer.permit, onlineVersion: offer.generation,
            downloadGeneration: offer.downloadGeneration)
        let delivery: Delivery
        do {
            try Task.checkCancellation()
            delivery = try await request(attempt, conditional: false, automatic: false, progress: progress)
        } catch {
            try? await store.failed(attempt, problem: CheckFailure(error))
            attempt.activity.finish()
            await store.changes.changedLink(offer.document, in: store)
            throw error
        }
        attempt.activity.finish()
        await store.changes.changedLink(offer.document, in: store)
        try Task.checkCancellation()
        try offer.permit.check()
        // The publisher may have made a cacheable revision available again.
        // Leave it for review under the normal candidate and default rules.
        guard case .temporary(let data) = delivery else { throw ReadingError.stale }
        var request = OpenPDF(data: data)
        request.origin = .onlineOnly
        request.onlineAccess = OnlineAccess(
            store: store, document: offer.document, generation: attempt.id,
            downloadGeneration: offer.downloadGeneration, permit: offer.permit,
            ticket: ticket.id)
        return request
    }
}

extension WindowSession {
    public func reviewOnlineUpdate(_ document: UUID, in store: LibraryStore) async throws -> OnlineUpdate? {
        let grant = try permit()
        try grant.require(store.scope)
        let opening = installedOpening
        let result = try await store.onlineOffer(document, window: id, opening: opening, permit: grant)
        try validate(grant)
        try Task.checkCancellation()
        guard opening == installedOpening else { throw ReadingError.stale }
        return result
    }

    public func later(_ offer: OnlineUpdate) async throws {
        try validate(offer.permit)
        guard !offer.isDeferred, offer.opening == installedOpening else { throw ReadingError.stale }
        let reading = try perform(.inspect)
        guard reading.document == offer.document else { throw ReadingError.stale }
        try await offer.store.postponeOnline(offer, for: id, displaying: reading.revision)
        try validate(offer.permit)
        guard offer.opening == installedOpening else { throw ReadingError.stale }
    }

    @discardableResult public func openOnline(
        _ offer: OnlineUpdate, using client: LinkedLibrary,
        progress: @escaping @Sendable (TransferProgress) async -> Void = { _ in }
    ) async throws -> ReadingSnapshot {
        try validate(offer.permit)
        guard client.store === offer.store, offer.opening == installedOpening else {
            throw ReadingError.stale
        }
        let ticket = try beginOpen()
        let slot = PublisherChecks.ViewSlot(checks: client.store.checks)
        defer { slot.finish() }
        let request = try await duringOpen(ticket) {
            try await client.freshView(offer, ticket: ticket, slot: slot, progress: progress)
        }
        try validate(offer.permit)
        try Task.checkCancellation()
        return try await open(request, ticket: ticket)
    }
}
