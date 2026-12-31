import Foundation
import Observation
import UnboundCore

public enum ZoomCommand: CaseIterable, Sendable {
    case zoomIn, zoomOut, actualSize, fit
}

/// Keep manual scale only for the lifetime of this document in this window.
/// A new PDFKit view must compute its own fit from its actual frame.
@MainActor @Observable
public final class WindowZoom: ReadingSurface {
    private let session: WindowSession
    private var document: UUID?
    private weak var surface: OriginalReader?
    private var available = Set<ZoomCommand>()
    private var manualScale: CGFloat?

    init(session: WindowSession) { self.session = session }

    public func canPerform(_ command: ZoomCommand) -> Bool {
        guard let surface, !surface.isHiddenOrHasHiddenAncestor else { return false }
        return available.contains(command) && surface.canZoom(command)
    }

    public func perform(_ command: ZoomCommand) {
        guard canPerform(command) else { return }
        surface?.zoom(command)
    }

    func attach(_ view: OriginalReader) throws {
        let reading = try session.perform(.inspect)
        guard reading.mode == .original, view.pdf.owner === session else { throw ReadingError.stale }
        try session.bind(self, to: reading.revision)
        if document != reading.document { manualScale = nil }
        document = reading.document
        surface = view
        view.zoomState = self
        if let manualScale { view.restoreScale(manualScale) }
        update(view)
    }

    func update(_ view: OriginalReader) {
        guard view === surface, session.canPresentMetadata else { return }
        manualScale = view.pdf.autoScales ? nil : view.pdf.scaleFactor
        available = Set(ZoomCommand.allCases.filter { view.canZoom($0) })
    }

    public func clearReading() {
        surface = nil
        available.removeAll()
        // An accepted revision replaces all reading surfaces. Retain the
        // scale across that installation, including updates made in Reader.
        if let opening = session.installedOpening, let next = session.presentedReading(for: opening),
            next.document == document, (try? session.bind(self, to: next.revision)) != nil
        {
            return
        }
        document = nil
        manualScale = nil
    }
}
