import Foundation

extension StoredDocument {
    /// A failed catalog write cannot grant a new freshness interval. Keep
    /// the last verified time and the permitted bytes, but insist on a full
    /// response because neither the new target nor its validators committed.
    mutating func suspendReuse(of ids: [UUID]) throws {
        guard !ids.isEmpty, Set(ids).count == ids.count else { throw StorageFailure.corrupt }
        for id in ids {
            let previous = try revision(id).response
            guard previous.policy.allowsStorage else { throw StorageFailure.corrupt }
            // Keep the last committed redirect target for digest matching.
            // A later withdrawal at that target still governs these bytes.
            let fallback = Representation(
                effective: previous.effective, headers: ["Cache-Control": "no-cache"],
                requested: previous.policy.verifiedAt, received: previous.policy.verifiedAt)
            revisions[id]?.response = fallback
            limitMetadata(for: id)
        }
        refreshID = nil
        validatedBy = nil
    }

    func applying(_ decision: PolicyJournal.Entry, from attempt: UUID, scope: Protection) throws -> Self {
        var document = self
        switch decision {
        case .checking: break
        case .requiresValidation(let ids): try document.suspendReuse(of: ids)
        case .withdrawn(let ids, let verified, let displayed):
            guard !ids.isEmpty, Set(ids).count == ids.count else { throw StorageFailure.corrupt }
            _ = try document.withdraw(
                ids, verified: verified, generation: attempt, scope: scope, displayed: Set(displayed ?? []))
        }
        return document
    }

    /// An unreadable decision could have named any copy, so none can be reused
    /// until the publisher confirms it. Other documents are unaffected.
    mutating func suspendAllReuse() throws {
        let stored = revisions.filter { $1.response.policy.allowsStorage }.map(\.key)
        if !stored.isEmpty { try suspendReuse(of: stored) }
        refreshID = nil
        validatedBy = nil
    }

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

extension CatalogDatabase {
    /// Protect only matching old responses. A newly downloaded revision
    /// cannot remove offline rights from a different prior representation.
    func saveRevalidation(
        _ record: StoredDocument, matching copies: [StoredRevision], for attempt: RefreshAttempt,
        changes: LibraryChanges, checkpoint: (StorageCheckpoint) -> Void
    ) throws {
        let limited = try copies.compactMap { copy -> UUID? in
            let policy = try record.revision(copy.id).response.policy
            return policy.allowsQuotedAnchors ? nil : copy.id
        }
        if !limited.isEmpty {
            guard record.policyReservation == attempt.id, record.refreshID == nil else {
                throw ReadingError.stale
            }
            changes.restrictReuse(of: limited, in: record)
            _ = policies.restrict(.requiresValidation(limited), for: attempt.id, checkpoint: checkpoint)
        }
        try save(record)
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
        var committed = false
        let acknowledge = { committed = true }
        defer { if !committed { needsCleanup() } }
        return try CatalogDatabase.transaction(
            files, .write, permit: attempt.permit, didCommit: acknowledge
        ) { db in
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
            try db.saveRevalidation(
                record, matching: copies, for: attempt, changes: changes, checkpoint: checkpoint)
            return .unchanged
        }
    }
}
