import AppKit
import SwiftUI
import UnboundCore

extension ReadingPresentation {
    /// The app and its native surfaces must be able to decline a frame without
    /// revoking an expired session from inside a SwiftUI view update.
    public var canPresentContent: Bool { session.canPresentMetadata }

    // A fresh grant can reopen the very same revision. A retained native
    // callback belongs only to the opening that supplied its content.
    fileprivate func canPresent(_ opening: UUID) -> Bool {
        canPresentContent && session.installedOpening == opening
    }
}

public struct ReaderCanvas: View {
    private let display: ReadingPresentation
    private let zoom: WindowZoom?
    private let dimOriginal: Bool
    private let wantsFocus: Bool
    private let onOriginal: (Int) -> Void
    private let onFailure: () -> Void

    public init(
        display: ReadingPresentation, dimOriginal: Bool, zoom: WindowZoom? = nil, wantsFocus: Bool = true,
        onOriginal: @escaping (Int) -> Void,
        onFailure: @escaping () -> Void
    ) {
        self.display = display
        self.dimOriginal = dimOriginal
        self.zoom = zoom
        self.wantsFocus = wantsFocus
        self.onOriginal = onOriginal
        self.onFailure = onFailure
    }
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    public var body: some View {
        let scheme: Scheme = colorScheme == .dark ? .dark : .light
        let stronger = contrast == .increased
        if let current = display.reading, display.canPresentContent,
            let opening = display.session.installedOpening, let focus = display.focus
        {
            let paper = current.style.palette.colors(system: scheme, increasedContrast: stronger).canvas
            let surround = scheme == .dark ? 0x151619 : 0xE9E9EB
            ZStack {
                Color(nsColor: NSColor(readerRGB: current.mode == .reader ? paper : surround))
                if current.mode == .original {
                    OriginalSurface(
                        display: display, opening: opening, revision: current.revision, focus: focus,
                        scheme: scheme, zoom: zoom, dim: dimOriginal, wantsFocus: wantsFocus,
                        failure: onFailure)
                } else if let slice = display.slice {
                    TextSurface(
                        display: display, opening: opening, slice: slice, focus: focus, style: current.style,
                        scheme: scheme, stronger: stronger, expanding: display.isExpanding,
                        wantsFocus: wantsFocus, link: onOriginal, failure: onFailure)
                } else if display.isExpanding {
                    ProgressView("Preparing page…").accessibilityIdentifier("reader.preparing")
                }
            }
            .id(opening)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            // An empty SwiftUI view gives its NSHostingView a zero maximum size.
            // Keep the host flexible until the first authorized frame is ready.
            Color.clear.accessibilityHidden(true)
        }
    }
}

/// Take focus once on insertion or return from a control. Ordinary redraws,
/// including progressive layout, must not take it back during keyboard navigation.
@MainActor
private final class DocumentFocus {
    private var requested = false
    private var pending: Task<Void, Never>?

    func update(_ requested: Bool, target: NSView, display: ReadingPresentation, opening: UUID) {
        guard self.requested != requested else { return }
        self.requested = requested
        pending?.cancel()
        guard requested else { return }
        pending = Task { [weak target, weak display] in
            await Task.yield()
            guard !Task.isCancelled, let target, let window = target.window, window.attachedSheet == nil,
                !target.isHiddenOrHasHiddenAncestor, display?.canPresent(opening) == true
            else { return }
            window.makeFirstResponder(target)
        }
    }

    func stop() {
        pending?.cancel()
        requested = false
    }
}

/// Commit each visible line immediately. Coalesce only the extraction work
/// needed when scrolling crosses a page or approaches the end of the slice.
@MainActor
private final class ViewportReporter {
    private struct Observation {
        let focus: ReadingFocus
        let apply: @MainActor () async throws -> Void
    }

    private var next: (display: ReadingPresentation, request: UUID)?
    private var trailing: Observation?
    private var work: Task<Void, Never>?
    var focus: ReadingFocus?

    func select(_ position: SourcePosition, in display: ReadingPresentation, failure: () -> Void) {
        guard let focus, display.focus?.id == focus.id else { return }
        do {
            // TextKit already shows this range. Use the new focus for subsequent
            // input without scrolling or selecting it again on the next redraw.
            self.focus = try display.selectInReader(position, from: focus)
        } catch is CancellationError {
        } catch ReadingError.stale {
        } catch {
            if display.focus?.id == focus.id { failure() }
        }
    }

    func report(_ position: SourcePosition, to display: ReadingPresentation, failure: @escaping () -> Void) {
        guard let focus, display.focus?.id == focus.id else { return }
        do {
            guard let request = try display.observeReaderViewport(position, from: focus) else { return }
            next = (display, request)
            schedule(display, failure: failure)
        } catch is CancellationError {
        } catch ReadingError.stale {
        } catch {
            if display.focus?.id == focus.id { failure() }
        }
    }

    func fill(
        _ view: NativeReader, after range: Range<Int>,
        in display: ReadingPresentation, failure: @escaping () -> Void
    ) {
        guard let focus, !view.isHiddenOrHasHiddenAncestor, view.needsMoreText else { return }
        trailing = Observation(focus: focus) { [weak view] in
            if let view, !view.isHiddenOrHasHiddenAncestor, view.needsMoreText {
                try await display.extendReader(after: range, from: focus)
            }
        }
        schedule(display, failure: failure)
    }

    private func dequeue() -> Observation? {
        // A selection may have changed the focus while expansion was queued.
        // Prepare around the current page without replaying an older anchor.
        if let next {
            self.next = nil
            if let focus = next.display.focus {
                return Observation(focus: focus) {
                    try await next.display.prepareReaderViewport(next.request, from: focus)
                }
            }
        }
        defer { trailing = nil }
        return trailing
    }

    private func schedule(_ display: ReadingPresentation, failure: @escaping () -> Void) {
        guard work == nil else { return }
        work = Task { [weak self, weak display] in
            guard let self, let display else { return }
            defer { self.work = nil }
            while !Task.isCancelled, let observation = self.dequeue() {
                do {
                    try await observation.apply()
                } catch is CancellationError {
                } catch ReadingError.stale {
                } catch {
                    if display.focus?.id == observation.focus.id { failure() }
                }
            }
        }
    }

    func stop() {
        focus = nil
        if let next, next.display.canPresentContent { next.display.cancelReaderExpansion(next.request) }
        next = nil
        trailing = nil
        work?.cancel()
    }
}

private struct TextSurface: NSViewRepresentable {
    let display: ReadingPresentation
    let opening: UUID
    var session: WindowSession { display.session }
    let slice: ReadingSlice
    let focus: ReadingFocus
    let style: ReaderStyle
    let scheme: Scheme
    let stronger: Bool
    let expanding: Bool
    let wantsFocus: Bool
    let link: (Int) -> Void
    let failure: () -> Void

    struct Layout: Equatable {
        let pages: Range<Int>
        let style: ReaderStyle
        let scheme: Scheme
        let stronger: Bool
    }

    @MainActor
    final class Coordinator {
        let reporter = ViewportReporter()
        let keyboard = DocumentFocus()
        var layout: Layout?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NativeReader {
        NativeReader(frame: NSRect(x: 0, y: 0, width: 720, height: 640), owner: session)
    }

    func updateNSView(_ view: NativeReader, context: Context) {
        update(view, state: context.coordinator, hidden: !context.environment.isEnabled)
    }

    private func update(_ view: NativeReader, state: Coordinator, hidden: Bool) {
        guard display.canPresent(opening) else {
            Self.dismantleNSView(view, coordinator: state)
            return
        }
        view.whenSized = nil
        view.onOriginal = nil
        view.onPosition = nil
        view.onSelection = nil
        view.onViewportChange = nil
        // TextKit can put a short final page above the usual scroll limit.
        // Constrain the clip as we cover it, before AppKit reports the same
        // adjustment as a new scroll on return from the panel.
        if hidden && !view.isHidden {
            let clip = view.contentView
            let origin = clip.constrainBoundsRect(clip.bounds).origin
            if origin != clip.bounds.origin {
                clip.scroll(to: origin)
                view.reflectScrolledClipView(clip)
            }
        }
        // SwiftUI can hide its own accessibility group while AppKit still exposes the document.
        view.isHidden = hidden
        // SwiftUI can insert the text surface at zero width on a mode change.
        // TextKit cannot resolve a line or an insertion point until it is sized.
        guard !view.bounds.isEmpty else {
            view.whenSized = { [weak state] view in
                if let state { update(view, state: state, hidden: hidden) }
            }
            return
        }
        let layout = Layout(pages: slice.pages, style: style, scheme: scheme, stronger: stronger)
        do {
            if state.layout != layout || view.selectionStart == nil {
                try view.display(slice, scheme: scheme, increasedContrast: stronger)
                state.layout = layout
            }
            if state.reporter.focus?.id != focus.id && slice.pages.contains(focus.position.page) {
                try view.reveal(focus.position)
                try view.select(focus.position, length: focus.selectionLength)
                state.reporter.focus = focus
            }
            let visible = { [weak view, weak display, opening] in
                view?.isHiddenOrHasHiddenAncestor == false && display?.canPresent(opening) == true
            }
            view.onOriginal = { [link] page in
                if visible() { link(page) }
            }
            view.onPosition = { [weak reporter = state.reporter] position in
                guard visible() else { return }
                reporter?.report(position, to: display, failure: failure)
            }
            view.onSelection = { [weak reporter = state.reporter] position in
                guard visible() else { return }
                reporter?.select(position, in: display, failure: failure)
            }
            state.keyboard.update(wantsFocus, target: view.text, display: display, opening: opening)
            if !expanding, slice.pages.upperBound < (display.reading?.summary.pageCount ?? 0) {
                view.onViewportChange = { [weak view, weak reporter = state.reporter] in
                    guard let view, visible() else { return }
                    reporter?.fill(view, after: slice.pages, in: display, failure: failure)
                }
                view.onViewportChange?()
            }
        } catch {
            view.clearReading()
            state.layout = nil
            state.reporter.focus = nil
            Task { @MainActor in
                if display.canPresent(opening), (try? session.read(slice)) != nil { failure() }
            }
        }
    }

    static func dismantleNSView(_ view: NativeReader, coordinator: Coordinator) {
        coordinator.keyboard.stop()
        coordinator.reporter.stop()
        coordinator.layout = nil
        view.onOriginal = nil
        view.isHidden = true
        view.clearReading()
    }
}

private struct OriginalSurface: NSViewRepresentable {
    let display: ReadingPresentation
    let opening: UUID
    var session: WindowSession { display.session }
    let revision: UUID
    let focus: ReadingFocus
    let scheme: Scheme
    let zoom: WindowZoom?
    let dim: Bool
    let wantsFocus: Bool
    let failure: () -> Void

    @MainActor
    final class Coordinator {
        let keyboard = DocumentFocus()
        var focus: UUID?
        var scheme: Scheme?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> OriginalReader {
        OriginalReader(frame: NSRect(x: 0, y: 0, width: 720, height: 640), owner: session)
    }

    func updateNSView(_ view: OriginalReader, context: Context) {
        update(view, state: context.coordinator, hidden: !context.environment.isEnabled)
    }

    private func update(_ view: OriginalReader, state: Coordinator, hidden: Bool) {
        guard display.canPresent(opening) else {
            Self.dismantleNSView(view, coordinator: state)
            return
        }
        view.whenSized = nil
        view.onPosition = nil
        view.onSelection = nil
        // SwiftUI can hide its own accessibility group while AppKit still exposes the document.
        view.isHidden = hidden
        // The size SwiftUI proposes before insertion can put the center of
        // the viewport on an adjacent page. Wait for the first real layout.
        guard view.window != nil, !view.bounds.isEmpty else {
            view.whenSized = { [weak state] view in
                if let state { update(view, state: state, hidden: hidden) }
            }
            view.needsLayout = true
            return
        }
        do {
            if state.focus != focus.id || view.pdf.document == nil {
                try view.display(
                    revision, at: focus.position, scheme: scheme, selecting: focus.originalSelectionLength)
                if view.zoomState !== zoom { try zoom?.attach(view) }
                state.focus = focus.id
            } else if state.scheme != scheme {
                view.pdf.backgroundColor = NSColor(readerRGB: scheme == .dark ? 0x151619 : 0xE9E9EB)
            }
            state.scheme = scheme
            view.isDimmed = dim
            state.keyboard.update(wantsFocus, target: view.pdf, display: display, opening: opening)
            view.pendingPage = { [weak display] in display?.visiblePage }
            view.onPosition = { [weak state, weak view] position in
                guard view?.isHiddenOrHasHiddenAncestor == false, display.canPresent(opening),
                    let state, let origin = display.focus, state.focus == origin.id
                else { return }
                display.observeOriginalPage(position, from: origin, failure: failure)
            }
            view.onSelection = { [weak state, weak view] position in
                guard view?.isHiddenOrHasHiddenAncestor == false, display.canPresent(opening),
                    let state, let origin = display.focus, state.focus == origin.id
                else { return }
                // Invalidate queued observations without asking PDFKit to scroll
                // or replace the selection it just made.
                try? display.selectInOriginal(position, from: origin) { [weak state] selected in
                    state?.focus = selected.id
                }
            }
        } catch {
            view.clearReading()
            state.focus = nil
            Task { @MainActor in
                if display.canPresent(opening), (try? session.perform(.read).revision) == revision {
                    failure()
                }
            }
        }
    }

    static func dismantleNSView(_ view: OriginalReader, coordinator: Coordinator) {
        coordinator.keyboard.stop()
        coordinator.focus = nil
        coordinator.scheme = nil
        view.isHidden = true
        view.clearReading()
    }
}
