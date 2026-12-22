import Foundation

extension StoredDocument {
    /// A 304 has no new bytes. Require the exact target and the same
    /// conditional request before applying its policy to a duplicate.
    func copiesValidated(with current: StoredRevision) throws -> [StoredRevision] {
        guard let body = current.body else { return [current] }
        let url = current.response.effective
        let sent = current.response.conditions(for: url)
        guard !sent.isEmpty else { throw ReadingError.stale }
        return try matchingBodies(at: url, digest: body.digest, byteCount: body.byteCount)
            .filter { $0.response.conditions(for: url) == sent }
    }
}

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
            let revision = try record.revision(attempt.publisher)
            guard revision.response == attempt.response else { throw ReadingError.stale }
            guard try hasBody(revision, permit: attempt.permit) else { return .retryUnconditionally }
            let copies = try record.copiesValidated(with: revision)
            for copy in copies {
                // Merge into each response separately. Headers omitted by the
                // server must not erase a stricter directive on an older copy.
                guard
                    let merged = copy.response.validated(
                        at: target, headers: headers, requested: requested, received: received),
                    merged.policy.allowsStorage
                else { throw StorageFailure.corrupt }
                record.revisions[copy.id]?.response = merged
                if !merged.policy.allowsQuotedAnchors { record.limitMetadata(for: copy.id) }
            }
            if let preferred = copies.first, preferred.id != revision.id,
                try hasBody(preferred, permit: attempt.permit)
            {
                record.publisher = preferred.id
                record.deferred = nil
            }
            record.refreshID = nil
            record.validatedBy = attempt.id
            record.lastFailure = nil
            try db.save(record)
            return .unchanged
        }
    }
}
