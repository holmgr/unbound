import Foundation

public enum RefreshResult: Equatable, Sendable {
    case candidate(UUID)
    case unchanged
    case retryUnconditionally, onlineOnly
}

struct RefreshAttempt: Sendable {
    let id = UUID()
    let permit: SessionPermit
    let document: UUID
    let source: PublisherURL
    let publisher: UUID
    let response: Representation
    let mayValidate: Bool
    func conditions(for destination: PublisherURL) -> [String: String] {
        mayValidate ? response.conditions(for: destination) : [:]
    }
}

struct PublisherTransfer: Sendable {
    let attempt: RefreshAttempt
    let ticket: TransferTicket
    let response: Representation
}

extension CatalogDatabase {
    /// Compare at installation too. Another process can start a check during PDF validation.
    func current(_ attempt: RefreshAttempt) throws -> StoredDocument {
        let record = try document(attempt.document)
        guard record.refreshID == attempt.id, record.publisher == attempt.publisher else {
            throw ReadingError.stale
        }
        return record
    }
}

extension StoredDocument {
    mutating func limitMetadata(for revision: UUID) {
        revisions[revision]?.title = nil
        guard var history else { return }
        if var focused = history.focused[revision] {
            focused.passage = focused.passage.coordinatesOnly()
            history.focused[revision] = focused
        }
        for (window, var record) in history.windows where record.revision == revision {
            record.passage = record.passage.coordinatesOnly()
            history.windows[window] = record
        }
        self.history = history
    }
}

extension LibraryStore {
    func prepareRefresh(_ id: UUID, permit: SessionPermit) throws -> RefreshAttempt {
        try CatalogDatabase.transaction(files, .write, permit: permit) { db in
            var record = try db.document(id)
            let current = try record.revision(record.publisher)
            let attempt = RefreshAttempt(
                permit: permit, document: id, source: record.source, publisher: current.id,
                response: current.response, mayValidate: record.onlineChange == nil && current.body != nil)
            record.refreshID = attempt.id
            record.validatedBy = nil
            record.lastAttempt = now()
            record.lastFailure = .interrupted
            try db.save(record)
            return attempt
        }
    }

    func startResponse(_ attempt: RefreshAttempt, response: Representation) throws -> PublisherTransfer {
        try attempt.permit.require(scope)
        guard response.policy.allowsStorage else { throw ReadingError.restricted }
        _ = try CatalogDatabase.transaction(files, .read, permit: attempt.permit) { try $0.current(attempt) }
        return PublisherTransfer(
            attempt: attempt, ticket: try begin(permit: attempt.permit), response: response)
    }

    func finishResponse(_ transfer: PublisherTransfer) async throws -> RefreshResult {
        let attempt = transfer.attempt
        let ticket = transfer.ticket
        defer { cancel(ticket) }
        guard ticket.permit === attempt.permit else { throw ReadingError.stale }
        let receipt = try seal(ticket)
        let verified = try await verify(ticket)
        let lease = try DirectoryLease(files, exclusive: false)
        defer { withExtendedLifetime(lease) {} }
        let current = try CatalogDatabase.transaction(files, .read, permit: attempt.permit) {
            try $0.current(attempt).revision(attempt.publisher)
        }

        let same = current.body?.digest == receipt.digest && current.body?.byteCount == receipt.byteCount
        let intact = try same && hasBody(current, permit: attempt.permit)
        if !intact { try install(verified) }

        let policy = transfer.response.policy
        let revision = StoredRevision(
            id: same ? current.id : UUID(),
            title: policy.allowsQuotedAnchors ? verified.summary.title : nil,
            response: transfer.response, body: intact ? current.body : receipt)
        return try CatalogDatabase.transaction(files, .write, permit: attempt.permit) { db in
            var record = try db.current(attempt)
            record.revisions[revision.id] = revision
            record.publisher = revision.id
            record.validatedBy = same ? attempt.id : nil
            record.refreshID = nil
            record.lastFailure = nil
            record.onlineChange = nil
            if !policy.allowsQuotedAnchors { record.limitMetadata(for: revision.id) }
            try db.save(record)
            return same ? .unchanged : .candidate(revision.id)
        }
    }
}
