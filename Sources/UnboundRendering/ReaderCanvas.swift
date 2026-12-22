import AppKit
import SwiftUI
import UnboundCore

public struct ReaderCanvas: View {
    private let display: ReadingPresentation
    private let dimOriginal: Bool
    private let onOriginal: (Int) -> Void
    private let onFailure: () -> Void

    public init(
        display: ReadingPresentation, dimOriginal: Bool, onOriginal: @escaping (Int) -> Void,
        onFailure: @escaping () -> Void
    ) {
        self.display = display
        self.dimOriginal = dimOriginal
        self.onOriginal = onOriginal
        self.onFailure = onFailure
    }
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    public var body: some View {
        let scheme: Scheme = colorScheme == .dark ? .dark : .light
        let stronger = contrast == .increased
        if let current = display.reading, let focus = display.focus {
            let paper = current.style.palette.colors(system: scheme, increasedContrast: stronger).canvas
            let surround = scheme == .dark ? 0x151619 : 0xE9E9EB
            ZStack {
                Color(nsColor: NSColor(readerRGB: current.mode == .reader ? paper : surround))
                if current.mode == .original {
                    OriginalSurface(
                        display: display, revision: current.revision, focus: focus,
                        scheme: scheme, dim: dimOriginal, failure: onFailure)
                } else if let slice = display.slice {
                    TextSurface(
                        display: display, slice: slice, focus: focus, style: current.style,
                        scheme: scheme, stronger: stronger, link: onOriginal, failure: onFailure)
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

/// Reduce a burst of clip changes to its last observation. Never cancel an
/// expansion midway merely because the same page scrolled another line.
@MainActor
private final class ViewportReporter {
    private var next: (SourcePosition, ReadingFocus)?
    private var work: Task<Void, Never>?

    func report(
        _ position: SourcePosition, from focus: ReadingFocus,
        to display: ReadingPresentation, failure: @escaping () -> Void
    ) {
        next = (position, focus)
        guard work == nil else { return }
        work = Task { [weak self, weak display] in
            guard let self, let display else { return }
            defer { self.work = nil }
            while let (position, origin) = self.next, !Task.isCancelled {
                self.next = nil
                do {
                    try await display.follow(position, from: origin)
                } catch is CancellationError {
                } catch ReadingError.stale {
                } catch {
                    if display.focus?.id == origin.id { failure() }
                }
            }
        }
    }

    func stop() {
        next = nil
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
        var layout: Layout?
        var focus: UUID?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NativeReader {
        NativeReader(frame: NSRect(x: 0, y: 0, width: 720, height: 640), owner: session)
    }

    func updateNSView(_ view: NativeReader, context: Context) {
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
        view.onPosition = nil
        view.onOriginal = link
        let layout = Layout(pages: slice.pages, style: style, scheme: scheme, stronger: stronger)
        do {
            if state.layout != layout || view.selectionStart == nil {
                try view.display(slice, scheme: scheme, increasedContrast: stronger)
                state.layout = layout
            }
            if state.focus != focus.id && slice.pages.contains(focus.position.page) {
                try view.reveal(focus.position)
                try view.select(focus.position, length: focus.selectionLength)
                state.focus = focus.id
            }
            view.onPosition = { [weak reporter = state.reporter] position in
                reporter?.report(position, from: focus, to: display, failure: failure)
            }
        } catch {
            view.clearReading()
            state.layout = nil
            state.focus = nil
            Task { @MainActor in
                if (try? session.read(slice)) != nil { failure() }
            }
        }
    }

    static func dismantleNSView(_ view: NativeReader, coordinator: Coordinator) {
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
    let failure: () -> Void

    @MainActor
    final class Coordinator {
        let reporter = ViewportReporter()
        var focus: UUID?
        var scheme: Scheme?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> OriginalReader {
        OriginalReader(frame: NSRect(x: 0, y: 0, width: 720, height: 640), owner: session)
    }

    func updateNSView(_ view: OriginalReader, context: Context) {
        let state = context.coordinator
        view.onPosition = nil
        do {
            if state.focus != focus.id || view.pdf.document == nil {
                try view.display(revision, at: focus.position, scheme: scheme)
                state.focus = focus.id
            } else if state.scheme != scheme {
                view.pdf.backgroundColor = NSColor(readerRGB: scheme == .dark ? 0x151619 : 0xE9E9EB)
            }
            state.scheme = scheme
            view.isDimmed = dim
            view.onPosition = { [weak reporter = state.reporter] position in
                reporter?.report(position, from: focus, to: display, failure: failure)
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
        coordinator.reporter.stop()
        view.clearReading()
    }
}
