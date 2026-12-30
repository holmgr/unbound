import Foundation

public struct LibraryItem: Identifiable, Sendable {
    public let id: UUID
    /// Per-inspection identity for one-use controls. Never persist it in the catalog.
    let inspection = UUID()
    public var canPin: Bool {
        guard revision == defaultRevision, byteCount > 0 else { return false }
        switch reuse {
        case .offline, .offlineUntil: return true
        case .connectionRequired, .onlineOnly: return false
        }
    }
    public let title: String?
    public let host: String?
    public let revision: UUID
    public let defaultRevision: UUID
    public fileprivate(set) var freshUntil: Date?
    public let publisher: UUID
    public let updates: UpdatePreference
    public let reuse: Reuse
    public var isFresh: Bool { freshUntil != nil }
    /// Remember the reader's preference through expiry or a missing body.
    public let pinRequested: Bool
    /// An effective pin requires the current representation to be readable offline.
    public let isPinned: Bool
    public let verifiedAt: Date
    public let publisherVerifiedAt: Date
    public let hasOnlineUpdate: Bool
    public let byteCount: Int
    public let lastAttempt: Date
    public fileprivate(set) var isCheckingPublisher: Bool
    public fileprivate(set) var lastFailure: CheckFailure?
    fileprivate let activity: PublisherActivity.Observation?

    /// A delayed timer cannot extend a publisher's grant. An ordinary
    /// offline copy may still be read, but must lose its freshness claim.
    func forDisplay(at date: Date) -> Self? {
        var visible = self
        if let freshUntil, date < verifiedAt || date >= freshUntil {
            if case .offlineUntil = reuse { return nil }
            visible.freshUntil = nil
        }
        if let activity {
            switch activity.state(at: .now) {
            case .checking: break
            case .interrupted:
                // A different window's deadline may precede our own.
                visible.isCheckingPublisher = false
                visible.lastFailure = .interrupted
            case .finished:
                // Only a new inspection can distinguish success from failure.
                return nil
            }
        }
        return visible
    }
}

package struct LinkTransfer: Sendable {
    let registration: FirstOpen
    package let document: UUID
    package let ticket: TransferTicket
    let response: Representation
    let source: PublisherURL
    let updates: UpdatePreference
}

package struct InstalledLink: Sendable {
    package let item: LibraryItem
    let opening: OpenPDF
}

struct StoredRevision: Codable, Sendable {
    let id: UUID
    var title: String?
    var response: Representation
    var body: BodyReceipt?
    var detached: DetachedIdentity?
}

struct StoredDocument: Codable, Sendable {
    let id: UUID
    let source: PublisherURL
    var defaultRevision: UUID
    var publisher: UUID
    var revisions: [UUID: StoredRevision]
    var updatePreference: UpdatePreference?
    var pinned = false
    var lastRead: Date?
    var lastReadOrder: InputOrder?
    var history: ReadingHistory?
    // Each intentional removal invalidates all older requests, even if a
    // different window subsequently restores the same bytes and revision ID.
    var lastRemoval: UUID?
    var downloadGeneration: UUID { lastRemoval ?? id }
    var refreshID: UUID?
    var automaticRefreshID: UUID?
    var policyReservation: UUID?
    var validatedBy: UUID?
    var lastAttempt: Date?
    var lastFailure: CheckFailure?
    var failureStreak: Int?
    var onlineChange: Date?
    var onlineGeneration: UUID?
    // Only already-known revision IDs positively matched by this response.
    // A publisher pointer can outlive the bytes that once identified it.
    var onlineMatches: [UUID]?
    var deferred: [UUID: UUID]?
    var previousDefaults: [UUID]?

    func revision(_ id: UUID) throws -> StoredRevision {
        guard let revision = revisions[id], revision.id == id else { throw StorageFailure.corrupt }
        return revision
    }

    func hasOnlineUpdate(for displayed: UUID) -> Bool {
        // If the default was withdrawn unchanged, reusable copies keep
        // Check for Changes. A second withdrawn edition has no such action.
        let needsRequest =
            onlineGeneration != nil && revisions[displayed]?.response.policy.allowsStorage == false
        return (onlineChange != nil || needsRequest) && onlineMatches?.contains(displayed) != true
    }

    func status(
        in files: ManagedFiles, permit: SessionPermit, now: () -> Date, intact: Bool,
        target: UUID? = nil, isDisplayed: Bool = false
    ) throws -> LibraryItem {
        let current = try revision(target ?? defaultRevision)
        let requested = current.id == defaultRevision && pinned
        let policy = current.response.policy
        // Keep the reservation and retry delay intact in every catalog write.
        let activity: PublisherActivity.Observation?
        if lastFailure == .interrupted, let refreshID, refreshID == policyReservation {
            activity = PublisherActivity.observation(refreshID, in: files)
        } else {
            activity = nil
        }
        // Resolve both clocks first. Use one publisher date for all status
        // fields and one monotonic instant for the two live idle deadlines.
        try permit.require(files.scope)
        let observer = try permit.checkedDeadline()
        let date = now()
        let instant = ContinuousClock.now
        guard observer?.expired(at: instant) != true else { throw ReadingError.stale }
        let checking = activity?.state(at: instant) == .checking
        let item = LibraryItem(
            id: id, title: current.title, host: source.host, revision: current.id,
            defaultRevision: defaultRevision,
            freshUntil: intact && policy.isFresh(at: date) ? policy.freshUntil : nil,
            publisher: publisher, updates: updates,
            reuse: (intact || !policy.allowsStorage) ? policy.reuse(at: date) : .connectionRequired,
            pinRequested: requested,
            isPinned: requested && intact && policy.mayPin(at: date), verifiedAt: policy.verifiedAt,
            publisherVerifiedAt: try onlineChange ?? revision(publisher).response.policy.verifiedAt,
            // A saved window still needs a fresh online fetch to recover a
            // withdrawn edition. Only a live reader already has those bytes.
            hasOnlineUpdate: isDisplayed ? hasOnlineUpdate(for: current.id) : onlineChange != nil,
            byteCount: intact ? current.body?.byteCount ?? 0 : 0,
            lastAttempt: lastAttempt ?? policy.verifiedAt,
            isCheckingPublisher: checking, lastFailure: checking ? nil : lastFailure,
            activity: checking ? activity : nil
        )
        try permit.checkRevocation()
        try Task.checkCancellation()
        return item
    }
}

extension CatalogDatabase {
    func document(_ id: UUID) throws -> StoredDocument {
        guard let payload = try read(id) else { throw StorageFailure.notFound }
        guard var document = try? JSONDecoder().decode(StoredDocument.self, from: payload), document.id == id
        else { throw StorageFailure.corrupt }
        // A terminal decision outlives a failed SQL write. Apply it on every
        // read, including the final authorization of previously prepared bytes.
        if let attempt = document.policyReservation {
            guard document.refreshID == attempt else { throw StorageFailure.corrupt }
            do {
                document = try document.applying(
                    policies.read(attempt), from: attempt, scope: policies.files.scope)
            } catch StorageFailure.corrupt {
                try document.suspendAllReuse()
            }
        }
        return document
    }

    func save(_ document: StoredDocument) throws {
        var document = document
        if document.automaticRefreshID != document.refreshID { document.automaticRefreshID = nil }
        if let attempt = document.policyReservation, attempt != document.refreshID {
            retirePolicies.insert(attempt)
            document.policyReservation = nil
        }
        _ = try document.revision(document.defaultRevision)
        _ = try document.revision(document.publisher)
        guard let data = try? JSONEncoder().encode(document) else { throw StorageFailure.corrupt }
        try limitBookmarks(using: document)
        try put(data, id: document.id)
    }
}

extension LibraryStore {
    package func startLink(
        _ source: PublisherURL, response: Representation, permit: SessionPermit,
        updates: UpdatePreference = .automatic
    ) throws
        -> LinkTransfer
    {
        try stageLink(source, response: response, permit: permit, updates: updates, registration: nil)
    }

    func stageLink(
        _ source: PublisherURL, response: Representation, permit: SessionPermit,
        updates: UpdatePreference, registration: FirstOpen?
    ) throws -> LinkTransfer {
        try permit.require(scope)
        guard response.policy.allowsStorage else { throw ReadingError.restricted }
        let registration = try registration ?? FirstOpen(files: files, source: source, permit: permit)
        try CatalogDatabase.transaction(files, .read, permit: permit) { _ in }
        return LinkTransfer(
            registration: registration,
            document: UUID(), ticket: try begin(permit: permit), response: response, source: source,
            updates: updates)
    }

    package func finishLink(_ transfer: LinkTransfer) async throws -> InstalledLink {
        let ticket = transfer.ticket
        defer {
            transfer.registration.finish()
            cancel(ticket)
        }
        guard try await transfer.registration.enter(publishing: true) == nil else {
            throw StorageFailure.conflict
        }
        let receipt = try seal(ticket)
        let verified = try await verify(ticket)
        let response = transfer.response
        let id = transfer.document
        let revision = StoredRevision(
            id: UUID(), title: response.policy.allowsQuotedAnchors ? verified.summary.title : nil,
            response: response, body: receipt)
        let record = StoredDocument(
            id: id, source: transfer.source, defaultRevision: revision.id,
            publisher: revision.id, revisions: [revision.id: revision], updatePreference: transfer.updates,
            lastRead: now())
        let lease = try DirectoryLease(files, exclusive: false)
        defer { withExtendedLifetime(lease) {} }
        let data = try install(verified)
        let registration = (transfer.registration, PublisherRegistration(record))
        try await admitDownload(receipt, permit: ticket.permit, registration: registration) { db in
            guard try db.read(id) == nil else { throw StorageFailure.conflict }
            // Two windows may have looked up the same new link before either
            // finished downloading it. The first commit owns that source.
            guard try db.linkedRecord(for: record.source) == nil else { throw StorageFailure.conflict }
            try db.save(record)
        }
        await changes.changedLink(record.id, in: self)
        try ticket.permit.check()
        let item = try record.status(in: files, permit: ticket.permit, now: now, intact: true)
        return InstalledLink(item: item, opening: OpenPDF(data: data, document: id, revision: revision.id))
    }

    public func item(_ id: UUID, permit: SessionPermit, restoring window: UUID? = nil) throws -> LibraryItem {
        try item(id, displayed: nil, permit: permit, restoring: window)
    }

    fileprivate func item(_ id: UUID, displayed: UUID?, permit: SessionPermit, restoring window: UUID? = nil)
        throws -> LibraryItem
    {
        let record = try CatalogDatabase.transaction(files, .read, permit: permit) { try $0.document(id) }
        let restored = window.flatMap { record.history?.windows[$0] }
        let current = try record.revision(displayed ?? restored?.revision ?? record.defaultRevision)
        let intact = try hasBody(current, permit: permit)
        try permit.check()
        return try record.status(
            in: files, permit: permit, now: now, intact: intact,
            target: current.id, isDisplayed: displayed != nil)
    }

    func hasBody(_ revision: StoredRevision, permit: SessionPermit) throws -> Bool {
        guard let body = revision.body, revision.response.policy.allowsStorage else { return false }
        do {
            _ = try installed(body, permit: permit)
            return true
        } catch StorageFailure.corrupt { return false } catch StorageFailure.notFound { return false }
    }

    func writeLinkSetting<Value: Sendable>(
        _ id: UUID, permit: SessionPermit, stopAutomatic: Bool = false,
        _ update: (CatalogDatabase) throws -> Value
    ) async throws -> Value {
        // A lock after COMMIT withdraws the writer's result, but cannot undo
        // the setting or leave an authorized reader following the old policy.
        var committed = false
        let result = Result {
            try CatalogDatabase.transaction(
                files, .write, permit: permit,
                didCommit: {
                    committed = true
                    checkpoint(.committedLinkSetting)
                }
            ) { db in
                let value = try update(db)
                checkpoint(.willCommitLinkSetting)
                return value
            }
        }
        if committed {
            if stopAutomatic { await checks.stopAutomatic(for: id) }
            await changes.changedLink(id, in: self)
        }
        let value = try result.get()
        try permit.check()
        return value
    }

    public func pin(_ id: UUID, enabled: Bool, permit: SessionPermit, expecting expected: LibraryItem? = nil)
        async throws -> LibraryItem
    {
        try await writeLinkSetting(id, permit: permit) { db in
            var record = try db.document(id)
            let current = try record.revision(record.defaultRevision)
            if let expected {
                // A stale control must never pin a different default or agree
                // to a shorter offline lifetime on the reader's behalf.
                guard expected.id == record.id, expected.revision == current.id,
                    expected.defaultRevision == current.id, expected.pinRequested == record.pinned
                else { throw ReadingError.stale }
                if enabled {
                    let policy = current.response.policy
                    guard policy.verifiedAt == expected.verifiedAt, policy.reuse(at: now()) == expected.reuse
                    else { throw ReadingError.stale }
                }
            }
            let intact: Bool
            if enabled {
                _ = try readEligible(current, permit: permit)
                intact = true
            } else {
                intact = try hasBody(current, permit: permit)
            }
            record.pinned = enabled
            try db.save(record)
            return try record.status(in: files, permit: permit, now: now, intact: intact)
        }
    }

    func readEligible(_ revision: StoredRevision, permit: SessionPermit) throws -> Data {
        guard revision.response.policy.mayPin(at: now()) else { throw ReadingError.restricted }
        guard let receipt = revision.body else { throw StorageFailure.notFound }
        let data = try installed(receipt, permit: permit)
        guard revision.response.policy.mayPin(at: now()) else { throw ReadingError.restricted }
        return data
    }

    func readForView(
        _ revision: StoredRevision, in record: StoredDocument, permit: SessionPermit,
        validation: ViewValidation?
    ) throws -> Data {
        guard let validation else { return try readEligible(revision, permit: permit) }
        try validation.require(record, revision: revision, permit: permit)
        guard let receipt = revision.body else { throw StorageFailure.notFound }
        return try installed(receipt, permit: permit)
    }

    func reopen(
        _ document: UUID, permit: SessionPermit, restoring window: UUID? = nil,
        validation: ViewValidation? = nil, generation: UUID? = nil, expecting expectedRevision: UUID? = nil
    ) throws -> OpenPDF {
        let record = try CatalogDatabase.transaction(files, .read, permit: permit) {
            try $0.document(document)
        }
        // Even a new download of identical bytes needs a new reader decision.
        if let generation, generation != record.downloadGeneration { throw ReadingError.stale }
        let restored = window.flatMap { record.history?.windows[$0] }
        let revision = try record.revision(restored?.revision ?? record.defaultRevision)
        // A peer can roll back between the reader's decision and this read.
        // Restoring a window still targets that window's own saved revision.
        if let expectedRevision, revision.id != expectedRevision { throw ReadingError.stale }
        let progress = restored ?? record.history?.focused[revision.id]
        if let progress {
            guard progress.revision == revision.id, progress.style.isValid else {
                throw StorageFailure.corrupt
            }
        }
        let data = try readForView(revision, in: record, permit: permit, validation: validation)
        var opening = OpenPDF(
            data: data, document: document, revision: revision.id,
            position: progress?.passage.position, mode: progress?.mode)
        opening.style = progress?.style
        guard let receipt = revision.body else { throw StorageFailure.notFound }
        opening.cachedAccess = CachedAccess(
            permit: permit, policy: revision.response.policy, now: now, store: self, body: receipt.id,
            validation: validation)
        return opening
    }
}

extension LibraryStore {
    func validateReopen(_ request: OpenPDF, access: CachedAccess) throws {
        let record = try CatalogDatabase.transaction(files, .read, permit: access.permit) {
            try $0.document(request.document)
        }
        let revision = try record.revision(request.revision)
        if let validation = access.validation {
            try validation.require(record, revision: revision, permit: access.permit)
        } else {
            guard revision.response.policy.mayPin(at: now()) else { throw ReadingError.restricted }
        }
        guard revision.body?.id == access.body else { throw ReadingError.stale }
    }
}

struct CachedAccess: Sendable {
    let permit: SessionPermit
    let policy: CachePolicy
    let now: @Sendable () -> Date
    let store: LibraryStore
    let body: UUID
    let validation: ViewValidation?

    func check(_ grant: SessionPermit, ticket: OpenTicket?) throws {
        guard permit === grant else { throw ReadingError.stale }
        if let validation { return try validation.require(grant, ticket: ticket) }
        guard policy.mayPin(at: now()) else { throw ReadingError.restricted }
    }
}

extension WindowSession {
    @discardableResult
    public func openSaved(_ document: UUID, from store: LibraryStore, restoring: Bool = false) async throws
        -> ReadingSnapshot
    {
        try await openSaved(document, from: store, restoring: restoring, generation: nil)
    }

    @discardableResult
    package func openSaved(
        _ document: UUID, from store: LibraryStore, restoring: Bool, generation: UUID?,
        expecting revision: UUID? = nil
    ) async throws -> ReadingSnapshot {
        let grant = try permit()
        let ticket = try beginOpen()
        let request: OpenPDF
        do {
            request = try await store.reopen(
                document, permit: grant, restoring: restoring ? id : nil, generation: generation,
                expecting: revision)
        } catch let failure as StorageFailure {
            // The body can go missing after another window verified it. Retire
            // that inspection before publishing recovery or accepting a retry.
            if failure == .notFound || failure == .corrupt, (try? grant.require(store.scope)) != nil {
                store.changes.changedLink(document, in: store)
            }
            throw failure
        }
        try validate(grant)
        return try await open(request, ticket: ticket)
    }
}

extension LibraryStore {
    public func documentIDs(permit: SessionPermit) throws -> [UUID] {
        try CatalogDatabase.transaction(files, .read, permit: permit) { db in
            try db.ids(.document).map { try db.document($0).id }
        }
    }
}

extension WindowSession {
    public func linkedItem(in store: LibraryStore) async throws -> LibraryItem {
        let reading = try perform(.inspect)
        guard reading.origin == .linked else { throw ReadingError.restricted }
        let context = RevisionContext(
            permit: try permit(), window: id, document: reading.document, displayed: reading.revision)
        let status = try await store.item(
            context.document, displayed: context.displayed, permit: context.permit)
        try require(context)
        return status
    }
}
