import CryptoKit
import Foundation

extension LibraryStore {
    /// Automatic checks never retain a restricted response for a later View Update command.
    /// Keep a fresh request available to readers of a different edition.
    func finishOnlineCheck(_ attempt: RefreshAttempt, response: Representation, bytes: Data) async throws
        -> RefreshResult
    {
        try attempt.permit.require(scope)
        guard !response.policy.allowsStorage else { throw ReadingError.restricted }
        _ = try await SourcePDF.validate(data: bytes, permit: attempt.permit)
        var hash = SHA256()
        var start = bytes.startIndex
        while start < bytes.endIndex {
            try attempt.permit.check()
            try Task.checkCancellation()
            let end = min(start + BodyStream.chunkSize, bytes.endIndex)
            hash.update(data: bytes[start..<end])
            start = end
        }
        let match = RestrictedMatch.bytes(response.effective, Data(hash.finalize()), bytes.count)
        let verified = response.policy.verifiedAt
        do {
            return try finishRestricted(attempt, verified: verified, match: match)
        } catch is UnknownResponse {
            // The writer found no reusable copy to withdraw. Only this case
            // may wait for a live view. Recheck the attempt and all targets.
            let displayed = try await changes.displayedMatches(
                attempt, comparing: .response(bytes), in: self)
            return try finishRestricted(attempt, verified: verified, match: match, displayed: displayed)
        }
    }

    private struct UnknownResponse: Error {}

    enum RestrictedMatch {
        case validator
        case bytes(PublisherURL, Data, Int)

        func revisions(in record: StoredDocument, current: StoredRevision) throws -> [StoredRevision] {
            switch self {
            case .validator:
                return try record.copiesValidated(with: current)
            case .bytes(let target, let digest, let count):
                // A withdrawn copy no longer has a retained digest. An
                // unmatched 200 verifies the publisher, not that older copy.
                return try record.matchingBodies(at: target, digest: digest, byteCount: count)
            }
        }
    }

    /// Commit the denial, delete quotes and detach each matching body atomically.
    /// A crash or failed unlink then leaves an unreachable object for authenticated recovery.
    func finishRestricted(
        _ attempt: RefreshAttempt, verified: Date, match: RestrictedMatch, displayed: [DisplayMatch]? = nil
    ) throws
        -> RefreshResult
    {
        var orphans = Set<UUID>()
        var removalFailure: (any Error)?
        var journaled = false
        var committed = false
        let purge = { [checkpoint, files] in
            // This list was authorized in the transaction. No key or further
            // reads are necessary even if the initiating window has locked.
            for orphan in orphans {
                do {
                    try files.remove(orphan, staged: false)
                    checkpoint(.removedRevokedBody)
                } catch { removalFailure = error }
            }
        }
        let recorded = { [checkpoint] in
            committed = true
            checkpoint(.recordedOnlinePolicy)
            purge()
        }
        defer {
            if journaled && !committed {
                purge()
                needsCleanup()
            } else if removalFailure != nil {
                needsCleanup()
            }
        }
        try CatalogDatabase.transaction(
            files, .write, permit: attempt.permit, didCommit: recorded
        ) { db in
            var record = try db.current(attempt)
            let current = try record.revision(attempt.publisher)
            guard current.response == attempt.response else { throw ReadingError.stale }
            let matches = try match.revisions(in: record, current: current)
            let ids = matches.map(\.id)
            let views: [DisplayMatch]
            let incoming: DetachedIdentity?
            switch match {
            case .validator:
                incoming = nil
                if let prior = attempt.conditionalDisplay, current.body?.id == prior.body {
                    views = prior.matches
                } else {
                    views = []
                }
            case .bytes(_, let digest, let count):
                incoming = DetachedIdentity(digest: digest, byteCount: count)
                if !ids.isEmpty {
                    views = attempt.matchingViews(of: ids)
                } else if let displayed {
                    views = displayed
                } else if attempt.withdrawn.isEmpty {
                    views = []
                } else {
                    throw UnknownResponse()
                }
            }
            let withdrawal = try record.withdraw(
                ids, verified: verified, generation: attempt.id, scope: scope,
                displayed: Set(views.compactMap(\.currentRevision)), incoming: incoming)
            orphans = withdrawal.bodies
            if !ids.isEmpty {
                guard record.policyReservation == attempt.id else { throw ReadingError.stale }
                changes.restrictReuse(of: ids, in: record)
                journaled = db.policies.restrict(
                    .withdrawn(ids, verified: verified, displayed: withdrawal.displayed),
                    for: attempt.id, checkpoint: checkpoint)
                if journaled { checkpoint(.journaledWithdrawal) }
            }
            try db.save(record)
        }
        try attempt.permit.require(scope)
        if let removalFailure { throw removalFailure }
        return .onlineOnly
    }
}

extension StoredDocument {
    mutating func withdraw(
        _ ids: [UUID], verified: Date, generation: UUID, scope: Protection, displayed: Set<UUID> = [],
        incoming: DetachedIdentity? = nil
    ) throws -> (bodies: Set<UUID>, displayed: [UUID]?) {
        // Content equality can suppress a duplicate offer across addresses or
        // validators. It cannot extend the authority of the withdrawal. Derive
        // these matches from the same receipts during journal replay.
        let denied = Set(ids)
        var identities = Set(try ids.compactMap { try revision($0).storedIdentity })
        // A redirect may have no receipt at all. The incoming bytes still
        // establish equality with an independently permitted edition. Keep
        // only its ID, never the incoming fingerprint.
        if ids.isEmpty, let incoming { identities.insert(incoming) }
        let independent = revisions.compactMap { id, revision -> UUID? in
            guard !denied.contains(id), let identity = revision.storedIdentity,
                identities.contains(identity)
            else { return nil }
            return id
        }.sorted { $0.uuidString < $1.uuidString }
        let live = displayed.subtracting(denied).filter {
            revisions[$0]?.response.policy.allowsStorage == false
        }.sorted { $0.uuidString < $1.uuidString }
        var bodies = Set<UUID>()
        for id in ids {
            var previous = try revision(id)
            if let receipt = previous.body {
                guard receipt.scope == scope else { throw StorageFailure.corrupt }
                bodies.insert(receipt.id)
            }
            previous.body = nil
            previous.detached = nil
            previous.response = Representation(
                effective: source, headers: ["Cache-Control": "no-store"],
                requested: verified, received: verified)
            revisions[id] = previous
            if defaultRevision == id { pinned = false }
            history?.discardPreferences(for: id)
            limitMetadata(for: id)
        }
        if let matched = ids.first { publisher = matched }
        onlineChange = ids.first == defaultRevision ? nil : verified
        let matches = ids + independent + live
        onlineMatches = matches.isEmpty ? nil : matches
        onlineGeneration = generation
        deferred = nil
        refreshID = nil
        lastFailure = nil
        return (bodies, live.isEmpty ? nil : live)
    }
}
