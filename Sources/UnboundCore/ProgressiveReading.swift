import Foundation

extension WindowSession {
    /// Give the window its current page before preparing nearby text. When the
    /// user is already scrolling that slice, keep it in place until the wider
    /// neighborhood is ready. Every delivery is tied to this exact opening.
    public func progressiveReading(
        for revision: UUID, keeping previous: ReadingSlice? = nil,
        publish: @MainActor (ReadingSlice) async throws -> Void
    ) async throws {
        let start = try perform(.read)
        guard start.revision == revision else { throw ReadingError.stale }
        let opening = try activeSource().opening
        let page = start.anchor.page
        var retained: Range<Int>?
        if let previous, previous.revision == revision, previous.pages.contains(page) {
            _ = try read(previous)
            retained = previous.pages
        }
        let radii = retained == nil ? [0, 1, 3] : [3]
        func check() throws {
            try requireOpening(opening)
            try Task.checkCancellation()
            guard try perform(.read).anchor.page == page else { throw ReadingError.stale }
        }
        for radius in radii {
            try check()
            let range = max(0, page - radius)..<min(start.summary.pageCount, page + radius + 1)
            guard range != retained else { continue }
            let frame = try await slice(pages: range, for: revision)
            try check()
            try await publish(frame)
            try check()
            retained = range
            await Task.yield()
        }
    }
}
