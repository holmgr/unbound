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
        guard updated.policy.allowsStorage else {
            return try finishRestricted(attempt, verified: updated.policy.verifiedAt, match: .validator)
        }
        return try CatalogDatabase.transaction(files, .write, permit: attempt.permit) { db in
            var record = try db.current(attempt)
            var revision = try record.revision(attempt.publisher)
            guard revision.response == attempt.response else { throw ReadingError.stale }
            guard try hasBody(revision, permit: attempt.permit) else { return .retryUnconditionally }
            revision.response = updated
            record.revisions[revision.id] = revision
            record.refreshID = nil
            record.validatedBy = attempt.id
            record.lastFailure = nil
            if !updated.policy.allowsQuotedAnchors { record.limitMetadata(for: revision.id) }
            try db.save(record)
            return .unchanged
        }
    }
}
