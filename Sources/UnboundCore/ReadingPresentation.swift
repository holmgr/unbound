import Foundation
import Observation

public struct ReadingFocus: Identifiable, Sendable {
    public let id = UUID()
    public let position: SourcePosition
    fileprivate let match: SearchHit?
    public var selectionLength: Int { match?.utf16Count ?? 0 }
    public var originalSelectionLength: Int { match?.originalCount ?? 0 }
}

/// Only a successful open can bind these observable values to a window.
@MainActor @Observable
public final class ReadingPresentation: ReadingSurface {
    public let session: WindowSession
    public private(set) var reading: ReadingSnapshot? {
        didSet {
            // Publishing another slice, redrawing or restoring the first frame
            // is never a new choice of reading position.
            guard let prior = oldValue, let reading,
                reading.revision == prior.revision, reading.document == progress.document,
                reading.anchor != prior.anchor || reading.mode != prior.mode || reading.style != prior.style
            else { return }
            let intent: ProgressIntent =
                reading.anchor == prior.anchor ? .focusedPreferences : .focusedNavigation
            progress.note(isFocused() ? intent : .restoreWindow)
        }
    }
    public private(set) var slice: ReadingSlice?
    public private(set) var focus: ReadingFocus?
    public private(set) var fileName: String?
    public private(set) var isExpanding = false

    public let progress: WindowProgress
    @ObservationIgnored package var isFocused: @MainActor () -> Bool = { false }

    public init(session: WindowSession) {
        self.session = session
        progress = WindowProgress(session: session)
    }

    @ObservationIgnored private var preparation: UUID?

    public func clearReading() {
        preparation = nil
        isExpanding = false
        reading = nil
        focus = nil
        slice = nil
        fileName = nil
    }

    public func presentCurrent() async throws {
        let current = try session.perform(.read)
        try session.bind(self, to: current.revision)
        if session.scope == .ordinary, let source = try? session.localOpening() {
            fileName = source.file.url.lastPathComponent
        } else {
            fileName = nil
        }
        try await present(current, keeping: nil)
    }

    private func present(
        _ current: ReadingSnapshot, keeping previous: ReadingSlice?,
        match: SearchHit? = nil, scroll: Bool = true
    ) async throws {
        let id = UUID()
        preparation = id
        defer {
            if preparation == id {
                if current.mode == .reader && slice == nil {
                    // The open or navigation already committed. Cancelling neighbor
                    // preparation must never leave the active page blank.
                    slice = try? session.committedPage(for: current.revision, at: current.page.index)
                }
                preparation = nil
                isExpanding = false
            }
        }
        reading = current
        if scroll { focus = ReadingFocus(position: current.anchor, match: match) }
        guard current.mode == .reader else {
            slice = nil
            return
        }
        slice = previous
        isExpanding = true
        try await session.progressiveReading(for: current.revision, keeping: previous) { next in
            guard self.preparation == id else { throw ReadingError.stale }
            self.slice = next
        }
    }
}

extension ReadingPresentation {
    public func go(to page: Int, mode: ReadingMode? = nil) async throws {
        let current = try session.perform(.read)
        if mode == .reader && !current.summary.allowsCopy { throw ReadingError.restricted }
        var target = try await session.showPage(page)
        if let mode { target = try session.perform(.mode(mode)) }
        try await present(target, keeping: retained(for: page))
    }

    public func setMode(_ mode: ReadingMode) async throws {
        let current = try session.perform(.mode(mode))
        guard current.mode != reading?.mode else { return }
        let selection = focus?.position == current.anchor ? focus?.match : nil
        try await present(current, keeping: nil, match: selection)
    }

    public func setStyle(_ style: ReaderStyle) throws {
        reading = try session.perform(.style(style))
    }

    /// Viewport observations never issue a second scroll. Reject delayed observations
    /// after a deliberate jump, replacement or change of mode.
    public func follow(_ position: SourcePosition, from origin: ReadingFocus) async throws {
        let current = try session.perform(.read)
        try Task.checkCancellation()
        guard origin.id == focus?.id, current.revision == reading?.revision,
            current.mode == reading?.mode, current.anchor == reading?.anchor
        else { throw ReadingError.stale }
        guard position != current.anchor else { return }
        if current.anchor.page == position.page {
            reading = try session.perform(.move(revision: current.revision, to: position))
            return
        }
        let retained = retained(for: position.page)
        let next = try await session.observeViewport(position, within: retained) {
            origin.id == self.focus?.id
        }
        guard origin.id == focus?.id else { throw ReadingError.stale }
        if let range = retained?.pages,
            range.lowerBound > 0 && position.page <= range.lowerBound + 1
                || range.upperBound < current.summary.pageCount && position.page >= range.upperBound - 2
        {
            try await present(next, keeping: retained, scroll: false)
        } else {
            reading = next
        }
    }

    public func visit(
        _ bookmark: PersonalBookmark, in store: LibraryStore, resolution: RevisionResolution = .automatic
    ) async throws -> BookmarkVisit {
        let result = try await session.visit(bookmark, in: store, resolution: resolution)
        if result == .displayed {
            let next = try session.perform(.read)
            try await present(next, keeping: retained(for: next.anchor.page))
        }
        return result
    }

    public func visit(_ match: SearchHit) async throws {
        let next = try await session.visit(match)
        try await present(next, keeping: retained(for: next.anchor.page), match: match)
    }

    public func visit(_ chapter: DocumentChapter) async throws {
        let next = try await session.visit(chapter)
        try await present(next, keeping: retained(for: next.anchor.page))
    }

    /// A chapter divider or scanned page can take up just one line in Reader.
    /// Prepare beyond a visible trailing edge while retaining space to scroll back.
    public func extendReader(after pages: Range<Int>, from origin: ReadingFocus) async throws {
        let current = try session.perform(.read)
        try Task.checkCancellation()
        guard focus?.id == origin.id, current.mode == .reader,
            let drawn = slice, drawn.pages == pages, drawn.revision == current.revision
        else { throw ReadingError.stale }
        guard !isExpanding else { return }
        let start = max(pages.lowerBound, current.anchor.page - 3)
        let end = min(start + 32, pages.upperBound + 8, current.summary.pageCount)
        guard end > pages.upperBound else { return }
        let next = try await session.slice(pages: start..<end, for: current.revision)
        let latest = try session.perform(.read)
        guard focus?.id == origin.id, !isExpanding, latest.mode == .reader,
            slice?.pages == pages, latest.anchor.page == current.anchor.page
        else { throw ReadingError.stale }
        slice = next
    }

    private func retained(for page: Int) -> ReadingSlice? {
        guard let slice, slice.pages.contains(page) else { return nil }
        return slice
    }
}
