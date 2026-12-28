import CoreGraphics
import Foundation

/// Only a small, flattened first page escapes the renderer. A retained
/// value does not extend the session or the publisher's deadline.
public struct LibraryPreview: Sendable {
    fileprivate let bitmap: CGImage
    fileprivate let count: Int
    fileprivate let permit: SessionPermit
    fileprivate let available: @Sendable () -> Bool

    private var allowed: Bool { (try? permit.check()) != nil && available() }
    public var image: CGImage? { allowed ? bitmap : nil }
    public var pageCount: Int? { allowed ? count : nil }
}

extension LibraryStore {
    /// Called only for a visible entry. Verify the default once and use
    /// that same read for its cover. An ineligible body is never opened.
    package func inspectPreview(_ entry: RememberedLink, permit: SessionPermit) async throws
        -> (item: LibraryItem, preview: LibraryPreview?)
    {
        try Task.checkCancellation()
        guard entry.permit === permit, changes.owns(entry.lifetime, for: entry.id)
        else { throw ReadingError.stale }
        let record = try CatalogDatabase.transaction(files, .read, permit: permit) {
            try $0.document(entry.id)
        }
        guard record.defaultRevision == entry.revision else { throw ReadingError.stale }
        let current = try record.revision(entry.revision)
        let policy = current.response.policy
        guard current.body != nil, policy.mayPin(at: now()) else {
            return (try record.status(at: now(), intact: false), nil)
        }
        let data: Data
        do {
            checkpoint(.willReadPreview)
            data = try readEligible(current, permit: permit)
        } catch StorageFailure.notFound, StorageFailure.corrupt, ReadingError.restricted {
            return (try record.status(at: now(), intact: false), nil)
        }

        let preview = try await FirstPage.shared.render(data, permit: permit, checkpoint: checkpoint) {
            [now, lifetime = entry.lifetime] in
            lifetime.isCurrent && policy.mayPin(at: now())
        }
        try Task.checkCancellation()
        let latest = try CatalogDatabase.transaction(files, .read, permit: permit) {
            try $0.document(entry.id)
        }
        let revision = try latest.revision(latest.defaultRevision)
        guard entry.lifetime.isCurrent, revision.id == current.id, revision.body == current.body,
            latest.downloadGeneration == record.downloadGeneration,
            revision.response.policy == policy
        else { throw ReadingError.stale }
        let date = now()
        let item = try latest.status(at: date, intact: true)
        return (item, policy.mayPin(at: date) ? preview : nil)
    }
}

extension WindowSession {
    /// Reuse an already-authorized snapshot. Browsing never resolves a
    /// security bookmark, prompts for a grant or reads a file from Finder.
    package func preview(_ entry: RememberedFile, in store: LibraryStore) async throws -> LibraryPreview? {
        guard try permit() === entry.permit, store.changes.owns(entry.lifetime, for: entry.id),
            let opening = previewOpening(for: entry, in: store)
        else { return nil }
        let snapshot = ListingLifetime()
        try bind(snapshot, to: entry.revision)
        let preview = try await FirstPage.shared.render(
            originalBytes(for: entry.revision), permit: entry.permit, checkpoint: store.checkpoint,
            available: { [lifetime = entry.lifetime] in lifetime.isCurrent && snapshot.isCurrent })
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

private actor FirstPage {
    static let shared = FirstPage()
    private let queue = DispatchSerialQueue(label: "com.holmgr.Unbound.covers", qos: .utility)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    func render(
        _ data: Data, permit: SessionPermit, checkpoint: @Sendable (StorageCheckpoint) -> Void,
        available: @escaping @Sendable () -> Bool
    ) throws -> LibraryPreview? {
        try permit.check()
        try Task.checkCancellation()
        guard available(), let provider = CGDataProvider(data: data as CFData),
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
        try permit.check()
        try Task.checkCancellation()
        guard available() else { return nil }
        context.drawPDFPage(page)
        checkpoint(.didDrawPreview)
        try permit.check()
        try Task.checkCancellation()
        guard available(), let bitmap = context.makeImage() else { return nil }
        return LibraryPreview(
            bitmap: bitmap, count: document.numberOfPages, permit: permit, available: available)
    }
}
