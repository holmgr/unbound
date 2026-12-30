import Foundation
import os

public struct TransferTicket: Sendable {
    let id: UUID
    let permit: SessionPermit
}

/// Synchronous, payload-free observations of storage and rendering boundaries. The production
/// store performs no work here. An observer cannot grant access or skip a check.
package enum StorageCheckpoint: Sendable {
    case queuedPreview, willReadPreview, didDrawPreview
    case renamedPrivateLibrary, deletedPrivateKey, deletedPrivateEntry
    case willCommitBookmarks, committedBookmarks
    case willCommitFileRegistration, willConfirmFileRegistration, committedFileRegistration
    case committedFileResume
    case willCommitUpgrade
    case willCommitActivation, committedActivation
    case willCommitLinkSetting, committedLinkSetting
    case willCommitRemoval, committedRemoval
    case authorizedRestriction
    case journaledWithdrawal, recordedOnlinePolicy, removedRevokedBody
}

public actor LibraryStore {
    private static let queue = DispatchSerialQueue(label: "com.holmgr.Unbound.library", qos: .userInitiated)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { Self.queue.asUnownedSerialExecutor() }

    public nonisolated let scope: Protection
    nonisolated let root: URL
    nonisolated let checks = PublisherChecks()
    package nonisolated let changes = LibraryChanges()
    nonisolated let identity: CatalogDatabase.Identity
    let now: @Sendable () -> Date
    let beforePrivateSync: @Sendable () throws -> Void
    let checkpoint: @Sendable (StorageCheckpoint) -> Void
    let files: ManagedFiles
    // The store actor serializes recovery. Synchronize the shared flag explicitly
    // across executor threads without holding a lock during catalog or file I/O.
    private let checkedStartup = OSAllocatedUnfairLock(initialState: false)

    func needsCleanup() {
        checkedStartup.withLock { $0 = false }
    }

    func prepareForReading(permit: SessionPermit) throws {
        try permit.require(scope)
        guard !checkedStartup.withLock({ $0 }) else { return }
        do {
            _ = try recover(permit: permit)
            checkedStartup.withLock { $0 = true }
        } catch StorageFailure.conflict {
            // A simultaneous transfer owns the folder. Read the notices now
            // and try orphan collection at the next authorized opportunity.
        }
    }

    private var drafts: [UUID: Draft] = [:]
    private weak var draining: PrivateRemovalRequest?

    func drainPrivateTransfers(for request: PrivateRemovalRequest) throws {
        guard scope == .protected else { throw ReadingError.restricted }
        try request.check()
        draining = request
        for (id, draft) in drafts where (try? draft.permit.check()) == nil {
            cancel(TransferTicket(id: id, permit: draft.permit))
        }
    }

    private struct Draft {
        let permit: SessionPermit
        let lease: DirectoryLease
        var state: State
        enum State {
            case receiving(BodyStream, FileHandle)
            case sealed(BodyReceipt)
        }
    }

    public init(root: URL, scope: Protection, now: @escaping @Sendable () -> Date = { Date() }) {
        self.init(root: root, scope: scope, now: now, checkpoint: { _ in })
    }

    package init(
        root: URL, scope: Protection, now: @escaping @Sendable () -> Date,
        beforePrivateSync: @escaping @Sendable () throws -> Void = {},
        checkpoint: @escaping @Sendable (StorageCheckpoint) -> Void
    ) {
        self.beforePrivateSync = beforePrivateSync
        self.checkpoint = checkpoint
        self.now = now
        self.scope = scope
        self.root = root.standardizedFileURL
        files = ManagedFiles(root: root, scope: scope, checkpoint: checkpoint)
        identity = files.identity
    }

    public func begin(permit: SessionPermit, limit: Int = SourcePDF.byteLimit) throws -> TransferTicket {
        try permit.require(scope)
        try Task.checkCancellation()
        guard limit > 0 else { throw StorageFailure.tooLarge }
        guard draining?.blocksTransfers != true, drafts.count < 4 else { throw StorageFailure.conflict }
        let stream = BodyStream(scope: scope, limit: limit)
        let lease = try DirectoryLease(files, exclusive: false)
        if scope == .protected,
            FileManager.default.fileExists(
                atPath: files.directory.appending(component: "catalog.sqlite").path)
        {
            try CatalogDatabase.transaction(files, .read, permit: permit) { _ in }
        }
        let handle = try files.create(stream.id)
        let ticket = TransferTicket(id: stream.id, permit: permit)
        drafts[stream.id] = Draft(permit: permit, lease: lease, state: .receiving(stream, handle))
        _ = try draft(ticket)
        return ticket
    }

    public func append(_ bytes: Data, to ticket: TransferTicket) throws {
        guard case .receiving(var stream, let handle) = try draft(ticket).state else {
            throw StorageFailure.conflict
        }
        do {
            try stream.append(bytes, permit: ticket.permit) { try files.write($0, handle: handle) }
            drafts[ticket.id]?.state = .receiving(stream, handle)
        } catch {
            cancel(ticket)
            throw error
        }
    }

    public func seal(_ ticket: TransferTicket) throws -> BodyReceipt {
        guard case .receiving(var stream, let handle) = try draft(ticket).state else {
            throw StorageFailure.conflict
        }
        do {
            let receipt = try stream.finish(permit: ticket.permit) { try files.write($0, handle: handle) }
            try files.finish(handle)
            drafts[ticket.id]?.state = .sealed(receipt)
            try ticket.permit.check()
            try Task.checkCancellation()
            return receipt
        } catch {
            cancel(ticket)
            throw error
        }
    }

    public func staged(_ ticket: TransferTicket) throws -> Data {
        guard case .sealed(let receipt) = try draft(ticket).state else { throw StorageFailure.conflict }
        return try files.read(receipt, staged: true, permit: ticket.permit)
    }

    public func cancel(_ ticket: TransferTicket) {
        guard let draft = drafts[ticket.id], draft.permit === ticket.permit else { return }
        drafts[ticket.id] = nil
        if case .receiving(_, let handle) = draft.state { try? handle.close() }
        // A failed cleanup stays unreferenced for the next recovery pass.
        try? files.remove(ticket.id, staged: true)
    }

    private func draft(_ ticket: TransferTicket) throws -> Draft {
        do {
            try ticket.permit.require(scope)
            try Task.checkCancellation()
        } catch {
            cancel(ticket)
            throw error
        }
        guard let draft = drafts[ticket.id], draft.permit === ticket.permit else {
            throw StorageFailure.conflict
        }
        return draft
    }
}

package struct VerifiedBody: Sendable {
    let ticket: TransferTicket
    let receipt: BodyReceipt
    let summary: PDFSummary

    fileprivate init(ticket: TransferTicket, receipt: BodyReceipt, summary: PDFSummary) {
        self.ticket = ticket
        self.receipt = receipt
        self.summary = summary
    }
}

extension LibraryStore {
    package func verify(_ ticket: TransferTicket) async throws -> VerifiedBody {
        guard case .sealed(let receipt) = try draft(ticket).state else { throw StorageFailure.conflict }
        do {
            let summary = try await SourcePDF.validate(data: staged(ticket), permit: ticket.permit)
            _ = try draft(ticket)
            return VerifiedBody(ticket: ticket, receipt: receipt, summary: summary)
        } catch {
            cancel(ticket)
            throw error
        }
    }

    /// Installation alone never authorizes reuse. Only a subsequent committed catalog pointer can do so.
    @discardableResult
    package func install(_ body: VerifiedBody) throws -> Data {
        let ticket = body.ticket
        guard case .sealed(let receipt) = try draft(ticket).state, receipt == body.receipt
        else { throw StorageFailure.conflict }
        defer { cancel(ticket) }
        try files.install(ticket.id)
        do {
            // Validation yields to PDFKit. Read the actual destination through the same
            // integrity path used on cold open before a pointer can reference it.
            return try installed(receipt, permit: ticket.permit)
        } catch {
            try? files.remove(ticket.id, staged: false)
            throw error
        }
    }

    func installed(_ receipt: BodyReceipt, permit: SessionPermit) throws -> Data {
        try permit.require(scope)
        guard receipt.scope == scope else { throw ReadingError.restricted }
        return try files.read(receipt, staged: false, permit: permit)
    }
}
