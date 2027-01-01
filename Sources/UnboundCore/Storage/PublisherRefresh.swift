import Foundation

public enum RefreshResult: Equatable, Sendable {
    case candidate(UUID)
    case unchanged
    case retryUnconditionally, onlineOnly
}

struct RefreshAttempt: Sendable {
    let activity = PublisherActivity()
    var id: UUID { activity.id }
    let permit: SessionPermit
    let document: UUID
    let source: PublisherURL
    let publisher: UUID
    let response: Representation
    let mayValidate: Bool
    // Only a live View Update depends on the passage in a particular window.
    var requirePassage: WindowSession.PassageCheck?
    var withdrawn: Set<UUID> = []
    fileprivate(set) var preflight: [DisplayMatch] = []
    fileprivate(set) var conditionalDisplay: (body: UUID, matches: [DisplayMatch])?

    func matchingViews(of revisions: [UUID]) -> [DisplayMatch] {
        preflight.filter {
            guard case .stored(let copies) = $0.match else { return false }
            return !copies.isDisjoint(with: revisions)
        }
    }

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
        guard record.refreshID == attempt.id, record.publisher == attempt.publisher,
            record.automaticRefreshID == nil
                || (record.automaticRefreshID == attempt.id && record.updates == .automatic)
        else {
            throw ReadingError.stale
        }
        return record
    }
}

extension StoredDocument {
    /// A full 200 confirming the current publisher bytes replaces their policy
    /// even across a redirect. Look farther back only within the same effective
    /// URL. A response varying on anything but a fixed request field cannot
    /// be retained. No validator is inherited from any matching digest.
    func matchingBodies(at effective: PublisherURL, digest: Data, byteCount: Int) throws -> [StoredRevision] {
        let matches = try revisions.compactMap { key, revision -> StoredRevision? in
            guard key == publisher || revision.response.effective == effective,
                (revision.body?.digest ?? revision.detached?.digest) == digest,
                (revision.body?.byteCount ?? revision.detached?.byteCount) == byteCount
            else { return nil }
            guard key == revision.id, revision.response.policy.allowsStorage else {
                throw StorageFailure.corrupt
            }
            return revision
        }
        // Earlier catalogs can contain duplicate bodies. Prefer the reader's
        // default, then the publisher's most recent copy, with a stable tie break.
        func rank(_ id: UUID) -> Int { id == defaultRevision ? 0 : (id == publisher ? 1 : 2) }
        return matches.sorted { (rank($0.id), $0.id.uuidString) < (rank($1.id), $1.id.uuidString) }
    }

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
    func prepareRefresh(
        _ id: UUID, permit: SessionPermit, automatic: Bool = false, trigger: RefreshTrigger? = nil,
        onlineVersion: UUID? = nil, downloadGeneration: UUID? = nil, view: ViewIntent? = nil
    ) async throws -> RefreshAttempt {
        let reservation = try reserveRefresh(
            id, permit: permit, automatic: automatic, trigger: trigger, onlineVersion: onlineVersion,
            downloadGeneration: downloadGeneration, view: view)
        var attempt = reservation.attempt
        // A restrictive 200 can withdraw an older copy even on an unconditional
        // request. Compare each window once before contact, outside the writer.
        if !reservation.candidates.isEmpty {
            attempt.preflight =
                (try? await changes.displayedMatches(
                    attempt, comparing: .stored(reservation.candidates), in: self)) ?? []
            if let body = reservation.body, body.scope == scope,
                !attempt.conditions(for: attempt.response.effective).isEmpty
            {
                let matches = attempt.matchingViews(of: [attempt.publisher])
                if !matches.isEmpty { attempt.conditionalDisplay = (body.id, matches) }
            }
        }
        return attempt
    }

    /// Keep the directory lease and writer confined to synchronous reservation.
    private func reserveRefresh(
        _ id: UUID, permit: SessionPermit, automatic: Bool, trigger: RefreshTrigger?,
        onlineVersion: UUID?, downloadGeneration: UUID?, view: ViewIntent?
    ) throws -> (attempt: RefreshAttempt, body: BodyReceipt?, candidates: [SourcePDF.Candidate]) {
        try permit.require(scope)
        let lease = try DirectoryLease(files, exclusive: false)
        defer { withExtendedLifetime(lease) {} }
        let directory = lease.descriptor
        var reserving = false
        let acknowledged = { reserving = false }
        // A failed or ambiguous commit can leave a newly reserved file.
        // Only a fresh inventory can tell which attempt SQLite retained.
        defer { if reserving { needsCleanup() } }
        return try CatalogDatabase.transaction(files, .write, permit: permit, didCommit: acknowledged) { db in
            var record = try db.document(id)
            if let downloadGeneration, record.downloadGeneration != downloadGeneration {
                throw ReadingError.stale
            }
            if let onlineVersion, try record.pendingOnlineVersion() != onlineVersion {
                throw ReadingError.stale
            }
            try view?.require(record, in: self, permit: permit)
            let instant = now()
            if let trigger, try !record.isDue(trigger, at: instant) { throw CheckDeferred() }
            guard !automatic || record.updates == .automatic else { throw ReadingError.restricted }
            let current = try record.revision(record.publisher)
            let attempt = RefreshAttempt(
                permit: permit, document: id, source: record.source, publisher: current.id,
                response: current.response, mayValidate: record.onlineChange == nil && current.body != nil,
                withdrawn: Set(
                    record.revisions.values.compactMap {
                        $0.response.policy.allowsStorage ? nil : $0.id
                    }))
            if let previous = record.policyReservation { db.retirePolicies.insert(previous) }
            reserving = true
            try db.policies.reserve(attempt.id)
            record.policyReservation = attempt.id
            record.refreshID = attempt.id
            record.automaticRefreshID = automatic ? attempt.id : nil
            record.validatedBy = nil
            record.lastAttempt = instant
            // An unacknowledged reservation counts as an interrupted check
            // on restart. A successful response clears lastFailure.
            record.failureStreak = min(10, record.consecutiveFailures + 1)
            record.lastFailure = .interrupted
            try db.save(record)
            // Register before another connection can see the commit. The
            // attempt releases the registration if the transaction fails.
            attempt.activity.begin(directory: directory, scope: scope, permit: permit)
            let candidates: [SourcePDF.Candidate] =
                attempt.withdrawn.isEmpty
                ? []
                : record.revisions.values.compactMap { revision in
                    guard let identity = revision.storedIdentity else { return nil }
                    return SourcePDF.Candidate(
                        revision: revision.id, byteCount: identity.byteCount, digest: identity.digest)
                }
            return (attempt, current.body, candidates)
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
        let matches = try CatalogDatabase.transaction(files, .read, permit: attempt.permit) {
            try $0.current(attempt).matchingBodies(
                at: transfer.response.effective, digest: receipt.digest, byteCount: receipt.byteCount)
        }
        let existing = matches.first
        let intact = try existing.map { try hasBody($0, permit: attempt.permit) } ?? false
        if !intact { try install(verified) }

        let policy = transfer.response.policy
        let revision = StoredRevision(
            id: existing?.id ?? UUID(),
            title: policy.allowsQuotedAnchors ? verified.summary.title : nil,
            response: transfer.response, body: intact ? existing?.body : receipt)
        return try await admitDownload(intact ? nil : receipt, permit: attempt.permit) { db in
            var record = try db.current(attempt)
            // A second process may have reclaimed this old copy while
            // validation ran. Never restore a pointer from an earlier read.
            if intact, try record.revision(revision.id).body?.id != revision.body?.id {
                throw ReadingError.stale
            }
            let unchanged = revision.id == record.publisher || revision.id == record.defaultRevision
            if record.publisher != revision.id { record.deferred = nil }
            for alias in matches.dropFirst() {
                record.revisions[alias.id]?.response = transfer.response
                if !policy.allowsQuotedAnchors { record.limitMetadata(for: alias.id) }
            }
            record.revisions[revision.id] = revision
            record.publisher = revision.id
            record.validatedBy = unchanged ? attempt.id : nil
            record.refreshID = nil
            record.lastFailure = nil
            record.onlineChange = nil
            record.onlineGeneration = nil
            record.onlineMatches = nil
            if !policy.allowsQuotedAnchors { record.limitMetadata(for: revision.id) }
            try db.saveRevalidation(
                record, matching: matches, for: attempt, changes: changes, checkpoint: checkpoint)
            return unchanged ? .unchanged : .candidate(revision.id)
        }
    }
}
