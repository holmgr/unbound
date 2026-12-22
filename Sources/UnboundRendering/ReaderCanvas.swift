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
                        session: display.session, revision: current.revision, focus: focus,
                        scheme: scheme, dim: dimOriginal, failure: onFailure)
                } else if let slice = display.slice {
                    TextSurface(
                        session: display.session, slice: slice, focus: focus, style: current.style,
                        scheme: scheme, stronger: stronger, link: onOriginal, failure: onFailure)
                } else if display.isExpanding {
                    ProgressView("Preparing page…").accessibilityIdentifier("reader.preparing")
                }
            }
            .id(current.revision)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct TextSurface: NSViewRepresentable {
    let session: WindowSession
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
        var layout: Layout?
        var focus: UUID?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NativeReader {
        NativeReader(frame: NSRect(x: 0, y: 0, width: 720, height: 640), owner: session)
    }

    func updateNSView(_ view: NativeReader, context: Context) {
        let state = context.coordinator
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
        view.onOriginal = nil
        view.clearReading()
    }
}

private struct OriginalSurface: NSViewRepresentable {
    let session: WindowSession
    let revision: UUID
    let focus: ReadingFocus
    let scheme: Scheme
    let dim: Bool
    let failure: () -> Void

    @MainActor
    final class Coordinator {
        var focus: UUID?
        var scheme: Scheme?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> OriginalReader {
        OriginalReader(frame: NSRect(x: 0, y: 0, width: 720, height: 640), owner: session)
    }

    func updateNSView(_ view: OriginalReader, context: Context) {
        let state = context.coordinator
        do {
            if state.focus != focus.id || view.pdf.document == nil {
                try view.display(revision, at: focus.position, scheme: scheme)
                state.focus = focus.id
            } else if state.scheme != scheme {
                view.pdf.backgroundColor = NSColor(readerRGB: scheme == .dark ? 0x151619 : 0xE9E9EB)
            }
            state.scheme = scheme
            view.isDimmed = dim
        } catch {
            view.clearReading()
            state.focus = nil
            Task { @MainActor in
                if (try? session.perform(.read).revision) == revision { failure() }
            }
        }
    }

    static func dismantleNSView(_ view: OriginalReader, coordinator: Coordinator) {
        view.clearReading()
    }
}
