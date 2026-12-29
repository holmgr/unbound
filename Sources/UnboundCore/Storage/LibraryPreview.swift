import CoreGraphics
import Foundation
import os

/// Only a small, flattened first page escapes the renderer. A retained
/// value does not extend the session or the publisher's deadline.
public struct LibraryPreview: Sendable {
    fileprivate let bitmap: CGImage
    fileprivate let count: Int
    fileprivate let access: PreviewAccess

    package var allowed: Bool { (try? access.check()) == true }
    public var image: CGImage? { allowed ? bitmap : nil }
    public var pageCount: Int? { allowed ? count : nil }
}

private struct PreviewAccess: Sendable {
    let permit: SessionPermit
    let lifetime: ListingLifetime
    var snapshot: ListingLifetime?
    var reusable: @Sendable () -> Bool = { true }

    func check() throws -> Bool {
        try permit.permitsReuse(reusable) && lifetime.isCurrent && snapshot?.isCurrent != false
    }
}

extension LibraryStore {
    private func previewSource(_ entry: RememberedLink) throws -> (StoredDocument, StoredRevision) {
        try entry.permit.check()
        try Task.checkCancellation()
        guard changes.owns(entry.lifetime, for: entry.id) else { throw ReadingError.stale }
        let record = try CatalogDatabase.transaction(files, .read, permit: entry.permit) {
            try $0.document(entry.id)
        }
        guard record.defaultRevision == entry.revision else { throw ReadingError.stale }
        return (record, try record.revision(entry.revision))
    }

    /// Called only for a visible entry. Verify the default once and use
    /// that same read for its cover. An ineligible body is never opened.
    package func inspectPreview(_ entry: RememberedLink, permit: SessionPermit) async throws
        -> (item: LibraryItem, preview: LibraryPreview?)
    {
        guard entry.permit === permit else { throw ReadingError.stale }
        func result(for record: StoredDocument, intact: Bool, preview: LibraryPreview? = nil) throws
            -> (LibraryItem, LibraryPreview?)
        {
            let item = try record.status(in: files, permit: permit, now: now, intact: intact)
            // The observing window can retire the row during the worker's
            // clock lookup, even when there was no cover to draw.
            guard entry.lifetime.isCurrent, changes.owns(entry.lifetime, for: entry.id) else {
                throw ReadingError.stale
            }
            return (item, item.canPin ? preview : nil)
        }
        if !entry.mayNeedPreview {
            let (record, current) = try previewSource(entry)
            let date = now()
            if current.body == nil || !current.response.policy.mayPin(at: date) {
                return try result(for: record, intact: false)
            }
        }
        try await PreviewSlot.acquire(permit, checkpoint: checkpoint)
        defer { PreviewSlot.release() }
        let (record, current) = try previewSource(entry)
        let policy = current.response.policy
        guard current.body != nil, policy.mayPin(at: now()) else {
            return try result(for: record, intact: false)
        }
        let data: Data
        do {
            checkpoint(.willReadPreview)
            data = try readEligible(current, permit: permit)
        } catch StorageFailure.notFound, StorageFailure.corrupt, ReadingError.restricted {
            return try result(for: record, intact: false)
        }

        let access = PreviewAccess(
            permit: permit, lifetime: entry.lifetime, reusable: { [now] in policy.mayPin(at: now()) })
        let preview = try await FirstPage.shared.render(data, access: access, checkpoint: checkpoint)
        try Task.checkCancellation()
        let latest = try CatalogDatabase.transaction(files, .read, permit: permit) {
            try $0.document(entry.id)
        }
        let revision = try latest.revision(latest.defaultRevision)
        guard entry.lifetime.isCurrent, revision.id == current.id, revision.body == current.body,
            latest.downloadGeneration == record.downloadGeneration,
            revision.response.policy == policy
        else { throw ReadingError.stale }
        return try result(for: latest, intact: true, preview: preview)
    }
}

extension WindowSession {
    /// Reuse an already-authorized snapshot. Browsing never resolves a
    /// security bookmark, prompts for a grant or reads a file from Finder.
    package func preview(_ entry: RememberedFile, in store: LibraryStore) async throws -> LibraryPreview? {
        guard try permit() === entry.permit, store.changes.owns(entry.lifetime, for: entry.id),
            let opening = previewOpening(for: entry, in: store)
        else { return nil }
        try await PreviewSlot.acquire(entry.permit, checkpoint: store.checkpoint)
        defer { PreviewSlot.release() }
        try validate(entry.permit)
        try Task.checkCancellation()
        guard entry.lifetime.isCurrent, previewOpening(for: entry, in: store) == opening else { return nil }
        let snapshot = ListingLifetime()
        try bind(snapshot, to: entry.revision)
        store.checkpoint(.willReadPreview)
        let access = PreviewAccess(permit: entry.permit, lifetime: entry.lifetime, snapshot: snapshot)
        let preview = try await FirstPage.shared.render(
            originalBytes(for: entry.revision), access: access, checkpoint: store.checkpoint)
        try validate(entry.permit)
        try Task.checkCancellation()
        guard entry.lifetime.isCurrent, previewOpening(for: entry, in: store) == opening else { return nil }
        return preview
    }

    private func previewOpening(for entry: RememberedFile, in store: LibraryStore) -> UUID? {
        guard let opened = try? localOpening(), opened.library === store,
            let reading = try? perform(.inspect), reading.document == entry.id,
            reading.revision == entry.revision
        else { return nil }
        return opened.id
    }
}

/// Wait outside the renderer so a long draw cannot hold up cancellation
/// or leave another window's decrypted PDF waiting on the serial executor.
private enum PreviewSlot {
    private typealias Waiter = (id: UUID, ready: CheckedContinuation<Void, any Error>)
    private static let queue = OSAllocatedUnfairLock(initialState: (busy: false, waiting: [Waiter]()))

    static func acquire(
        _ permit: SessionPermit, checkpoint: @Sendable (StorageCheckpoint) -> Void
    ) async throws {
        let id = UUID()
        let hook = try permit.cancelOnRevoke { withdraw(id, throwing: ReadingError.stale) }
        defer { permit.finished(hook) }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, any Error>) in
                do {
                    let queued = try queue.withLock { state in
                        try permit.check()
                        try Task.checkCancellation()
                        if state.busy {
                            state.waiting.append((id, ready))
                            return true
                        }
                        state.busy = true
                        return false
                    }
                    if queued { checkpoint(.queuedPreview) } else { ready.resume() }
                } catch {
                    ready.resume(throwing: error)
                }
            }
        } onCancel: {
            withdraw(id, throwing: CancellationError())
        }
    }

    private static func withdraw(_ id: UUID, throwing error: any Error) {
        let removed = queue.withLock { state -> Waiter? in
            guard let index = state.waiting.firstIndex(where: { $0.id == id }) else { return nil }
            return state.waiting.remove(at: index)
        }
        removed?.ready.resume(throwing: error)
    }

    static func release() {
        let next = queue.withLock { state -> Waiter? in
            guard state.waiting.isEmpty else { return state.waiting.removeFirst() }
            state.busy = false
            return nil
        }
        next?.ready.resume()
    }
}

private actor FirstPage {
    static let shared = FirstPage()
    private let queue = DispatchSerialQueue(label: "com.holmgr.Unbound.covers", qos: .utility)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    func render(
        _ data: Data, access: PreviewAccess, checkpoint: @Sendable (StorageCheckpoint) -> Void
    ) throws -> LibraryPreview? {
        try Task.checkCancellation()
        guard try access.check(), let provider = CGDataProvider(data: data as CFData),
            let document = CGPDFDocument(provider), document.isUnlocked,
            let page = document.page(at: 1)
        else { return nil }
        let box = page.getBoxRect(.cropBox)
        guard box.width.isFinite, box.height.isFinite, box.width > 0, box.height > 0 else { return nil }
        let rotated = !page.rotationAngle.isMultiple(of: 180)
        let longest = max(box.width, box.height)
        let width = max(1, Int((512 * ((rotated ? box.height : box.width) / longest)).rounded()))
        let height = max(1, Int((512 * ((rotated ? box.width : box.height) / longest)).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        let frame = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(frame)
        context.concatenate(
            page.getDrawingTransform(.cropBox, rect: frame, rotate: 0, preserveAspectRatio: true))
        try Task.checkCancellation()
        guard try access.check() else { return nil }
        context.drawPDFPage(page)
        checkpoint(.didDrawPreview)
        try Task.checkCancellation()
        guard try access.check(), let bitmap = context.makeImage() else { return nil }
        return LibraryPreview(bitmap: bitmap, count: document.numberOfPages, access: access)
    }
}
