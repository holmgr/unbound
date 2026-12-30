import AppKit
import SwiftUI
import UnboundCore

extension ReadingPresentation {
    /// The app and its native surfaces must be able to decline a frame without
    /// revoking an expired session from inside a SwiftUI view update.
    public var canPresentContent: Bool { session.canPresentMetadata }
}

public struct ReaderCanvas: View {
    private let display: ReadingPresentation
    private let dimOriginal: Bool
    private let wantsFocus: Bool
    private let onOriginal: (Int) -> Void
    private let onFailure: () -> Void

    public init(
        display: ReadingPresentation, dimOriginal: Bool, wantsFocus: Bool = true,
        onOriginal: @escaping (Int) -> Void,
        onFailure: @escaping () -> Void
    ) {
        self.display = display
        self.dimOriginal = dimOriginal
        self.wantsFocus = wantsFocus
        self.onOriginal = onOriginal
        self.onFailure = onFailure
    }
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    public var body: some View {
        let scheme: Scheme = colorScheme == .dark ? .dark : .light
        let stronger = contrast == .increased
        if let current = display.reading, display.canPresentContent, let focus = display.focus {
            let paper = current.style.palette.colors(system: scheme, increasedContrast: stronger).canvas
            let surround = scheme == .dark ? 0x151619 : 0xE9E9EB
            ZStack {
                Color(nsColor: NSColor(readerRGB: current.mode == .reader ? paper : surround))
                if current.mode == .original {
                    OriginalSurface(
                        display: display, revision: current.revision, focus: focus,
                        scheme: scheme, dim: dimOriginal, wantsFocus: wantsFocus, failure: onFailure)
                } else if let slice = display.slice {
                    TextSurface(
                        display: display, slice: slice, focus: focus, style: current.style,
                        scheme: scheme, stronger: stronger, expanding: display.isExpanding,
                        wantsFocus: wantsFocus, link: onOriginal, failure: onFailure)
                } else if display.isExpanding {
                    ProgressView("Preparing page…").accessibilityIdentifier("reader.preparing")
                }
            }
            .id(current.revision)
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

    func update(_ requested: Bool, target: NSView, owner: WindowSession, revision: UUID) {
        guard self.requested != requested else { return }
        self.requested = requested
        pending?.cancel()
        guard requested, let permit = try? owner.permit() else { return }
        pending = Task { [weak target, weak owner] in
            await Task.yield()
            guard !Task.isCancelled, let target, let window = target.window, window.attachedSheet == nil,
                let owner, (try? owner.validate(permit)) != nil,
                (try? owner.perform(.read).revision) == revision
            else { return }
            window.makeFirstResponder(target)
        }
    }

    func stop() { pending?.cancel() }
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
        if let next { next.display.cancelReaderExpansion(next.request) }
        next = nil
        trailing = nil
        work?.cancel()
    }
}

private struct TextSurface: NSViewRepresentable {
    let display: ReadingPresentation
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
        view.onPosition = nil
        view.onSelection = nil
        view.onViewportChange = nil
        // TextKit can put a short final page above the usual scroll limit.
        // Constrain the clip as we cover it, before AppKit reports the same
        // adjustment as a new scroll on return from the panel.
        let hidden = !context.environment.isEnabled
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
        let state = context.coordinator
        // SwiftUI can insert the text surface at zero width on a mode change.
        // TextKit cannot resolve a line or an insertion point until it is sized.
        guard !view.bounds.isEmpty else {
            view.whenSized = { [weak state] view in
                if let state { update(view, state: state) }
            }
            return
        }
        update(view, state: state)
    }

    private func update(_ view: NativeReader, state: Coordinator) {
        view.onOriginal = link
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
            view.onPosition = { [weak view, weak reporter = state.reporter] position in
                guard let view, !view.isHiddenOrHasHiddenAncestor else { return }
                reporter?.report(position, to: display, failure: failure)
            }
            view.onSelection = { [weak view, weak reporter = state.reporter] position in
                guard let view, !view.isHiddenOrHasHiddenAncestor else { return }
                reporter?.select(position, in: display, failure: failure)
            }
            state.keyboard.update(wantsFocus, target: view.text, owner: session, revision: slice.revision)
            if !expanding, slice.pages.upperBound < (display.reading?.summary.pageCount ?? 0) {
                view.onViewportChange = { [weak view, weak reporter = state.reporter] in
                    guard let view else { return }
                    reporter?.fill(view, after: slice.pages, in: display, failure: failure)
                }
                view.onViewportChange?()
            }
        } catch {
            view.clearReading()
            state.layout = nil
            state.reporter.focus = nil
            Task { @MainActor in
                if (try? session.read(slice)) != nil { failure() }
            }
        }
    }

    static func dismantleNSView(_ view: NativeReader, coordinator: Coordinator) {
        coordinator.keyboard.stop()
        coordinator.reporter.stop()
        view.onOriginal = nil
        view.clearReading()
    }
}

private struct OriginalSurface: NSViewRepresentable {
    let display: ReadingPresentation
    var session: WindowSession { display.session }
    let revision: UUID
    let focus: ReadingFocus
    let scheme: Scheme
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
        // SwiftUI can hide its own accessibility group while AppKit still exposes the document.
        view.isHidden = !context.environment.isEnabled
        let state = context.coordinator
        // The size SwiftUI proposes before insertion can put the center of
        // the viewport on an adjacent page. Wait for the first real layout.
        guard view.window != nil, !view.bounds.isEmpty else {
            view.whenSized = { [weak state] view in
                if let state { update(view, state: state) }
            }
            view.needsLayout = true
            return
        }
        view.whenSized = nil
        update(view, state: state)
    }

    private func update(_ view: OriginalReader, state: Coordinator) {
        view.onPosition = nil
        view.onSelection = nil
        do {
            if state.focus != focus.id || view.pdf.document == nil {
                try view.display(
                    revision, at: focus.position, scheme: scheme, selecting: focus.originalSelectionLength)
                state.focus = focus.id
            } else if state.scheme != scheme {
                view.pdf.backgroundColor = NSColor(readerRGB: scheme == .dark ? 0x151619 : 0xE9E9EB)
            }
            state.scheme = scheme
            view.isDimmed = dim
            state.keyboard.update(wantsFocus, target: view.pdf, owner: session, revision: revision)
            view.onPosition = { [weak state] position in
                guard let state, let origin = display.focus, state.focus == origin.id else { return }
                display.observeOriginalPage(position, from: origin, failure: failure)
            }
            view.onSelection = { [weak state] position in
                guard let state, let origin = display.focus, state.focus == origin.id else { return }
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
                if (try? session.perform(.read).revision) == revision { failure() }
            }
        }
    }

    static func dismantleNSView(_ view: OriginalReader, coordinator: Coordinator) {
        coordinator.keyboard.stop()
        view.clearReading()
    }
}
