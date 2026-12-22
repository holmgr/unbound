import Foundation

extension LibraryStore {
    /// A 304 names the exact stored representation whose conditions were actually sent.
    /// No PDF processing is needed, but a missing or damaged file cannot be refreshed by metadata.
    func notModified(
        _ attempt: RefreshAttempt, at target: PublisherURL, sent: [String: String],
        headers: [String: String], requested: Date, received: Date
    ) throws -> RefreshResult {
        try attempt.permit.require(scope)
        guard !sent.isEmpty, sent == attempt.conditions(for: target),
            let updated = attempt.response.validated(
                at: target, headers: headers, requested: requested, received: received)
        else { return .retryUnconditionally }
        return try CatalogDatabase.transaction(files, .write, permit: attempt.permit) { db in
            var record = try db.current(attempt)
            var revision = try record.revision(attempt.publisher)
            guard revision.response == attempt.response else { throw ReadingError.stale }
            if updated.policy.allowsStorage {
                guard try hasBody(revision, permit: attempt.permit) else { return .retryUnconditionally }
            } else {
                // Remove the prohibited material before committing a status change. A failure to
                // write the catalog must not leave the previous, more permissive body reusable.
                try discardBody(&revision, from: &record, permit: attempt.permit)
            }
            revision.response = updated
            record.revisions[revision.id] = revision
            record.refreshID = nil
            record.lastFailure = nil
            if !updated.policy.allowsQuotedAnchors { record.limitMetadata(for: revision.id) }
            try db.save(record)
            return updated.policy.allowsStorage ? .unchanged : .onlineOnly
        }
    }

    func discardBody(
        _ revision: inout StoredRevision, from record: inout StoredDocument, permit: SessionPermit
    ) throws {
        try permit.require(scope)
        if let receipt = revision.body {
            guard receipt.scope == scope else { throw StorageFailure.corrupt }
            try files.remove(receipt.id, staged: false)
        }
        revision.body = nil
        if record.defaultRevision == revision.id { record.pinned = false }
    }
}
