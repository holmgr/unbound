import Foundation

public enum SearchDirection: Sendable { case forward, backward }

/// A match is a range in one specific opening. No copied query or result text survives in it.
public struct SearchHit: Sendable {
    public let position: SourcePosition
    public let utf16Count: Int
    let originalCount: Int
    public let wrapped: Bool
    fileprivate let opening: UUID
    fileprivate let pageRange: NSRange
}

enum DocumentSearchResult: Sendable {
    case hit(SearchHit)
    case noMatches
    case incomplete(pages: Int, firstPage: Int)
    case noSearchableText(firstPage: Int)
}

extension WindowSession {
    public func find(
        _ query: String, after prior: SearchHit? = nil, direction: SearchDirection = .forward,
        progress: (@MainActor @Sendable (Int, Int) -> Void)? = nil
    ) async throws -> SearchHit? {
        guard
            case .hit(let hit) = try await searchDocument(
                query, after: prior, direction: direction, progress: progress)
        else { return nil }
        return hit
    }

    func searchDocument(
        _ query: String, after prior: SearchHit? = nil, direction: SearchDirection = .forward,
        progress: (@MainActor @Sendable (Int, Int) -> Void)? = nil
    ) async throws -> DocumentSearchResult {
        let reading = try perform(.read)
        guard reading.summary.allowsCopy else { throw ReadingError.restricted }
        let source = try activeSource()
        if let prior { try requireOpening(prior.opening) }
        guard query.utf16.count <= 1024 else { throw PDFReadError.tooLarge }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return .noMatches }
        let anchor = prior?.position ?? reading.anchor
        let count = reading.summary.pageCount
        let forward = direction == .forward
        var firstGap: Int?
        var gapCount = 0
        var searchedText = false
        // Search the first page again in full on wrap. A match can straddle the initial cursor.
        for step in 0...count {
            try requireOpening(source.opening)
            try Task.checkCancellation()
            let raw = anchor.page + (forward ? step : -step)
            let index = (count + raw) % count
            let result = try await source.pdf.match(
                needle, page: index, visible: reading.page, opening: source.opening,
                forward: forward, start: step == 0 ? anchor : nil, previous: prior?.pageRange,
                wrapped: raw < 0 || raw >= count)
            try requireOpening(source.opening)
            try Task.checkCancellation()
            switch result {
            case .hit(let hit):
                return .hit(hit)
            case .miss(let searchable, let gap):
                // Only the match range changes on wrap. Count each page once.
                guard step < count else { break }
                searchedText = searchedText || searchable
                if gap {
                    if firstGap == nil { firstGap = index }
                    gapCount += 1
                }
                progress?(step + 1, count)
            }
        }
        guard let firstGap else { return .noMatches }
        return searchedText
            ? .incomplete(pages: gapCount, firstPage: firstGap)
            : .noSearchableText(firstPage: firstGap)
    }

    @discardableResult
    public func visit(_ hit: SearchHit) async throws -> ReadingSnapshot {
        try await visit(hit, ifCurrent: { true })
    }

    func visit(_ hit: SearchHit, ifCurrent: () -> Bool) async throws -> ReadingSnapshot {
        try requireOpening(hit.opening)
        return try await showPage(
            hit.position.page, at: hit.position, originalSelection: nil, ifCurrent: ifCurrent)
    }
}

private enum PageSearchResult: Sendable {
    case hit(SearchHit)
    case miss(searchable: Bool, gap: Bool)
}

extension SourcePDF {
    fileprivate func match(
        _ needle: String, page index: Int, visible: ReadingPage, opening: UUID,
        forward: Bool, start: SourcePosition?, previous: NSRange?, wrapped: Bool
    ) throws -> PageSearchResult {
        try checkAccess()
        let page = index == visible.index ? visible : try readingPage(at: index)
        let flow = ReadingFlow(pages: [page])
        let text = flow.text as NSString
        var region = NSRange(location: 0, length: text.length)
        if let start {
            let cursor: Int
            if let previous {
                cursor = forward ? NSMaxRange(previous) : previous.location
            } else {
                guard let offset = flow.offset(for: start) else { throw ReadingError.invalidPosition }
                cursor = offset
            }
            guard (0...text.length).contains(cursor) else { throw ReadingError.invalidPosition }
            region =
                forward
                ? NSRange(location: cursor, length: text.length - cursor)
                : NSRange(location: 0, length: cursor)
        }
        var options: NSString.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
        if !forward { options.insert(.backwards) }
        for item in forward ? flow.items : flow.items.reversed() {
            try checkAccess()
            guard let block = item.block else { continue }
            let interval = NSIntersectionRange(item.range, region)
            guard interval.length > 0 else { continue }
            let found = text.range(of: needle, options: options, range: interval)
            guard found.location != NSNotFound, found.length > 0 else { continue }
            let position = block.position(atUTF16: found.location - item.range.location)
            // A line break after a genuine hyphen occupies space in the PDF
            // text layer even when it disappears from the reflowed string.
            let last = block.position(atUTF16: NSMaxRange(found) - 1 - item.range.location)
            guard last.offset >= position.offset else { throw ReadingError.invalidPosition }
            return .hit(
                SearchHit(
                    position: position, utf16Count: found.length,
                    originalCount: last.offset - position.offset + 1,
                    wrapped: wrapped,
                    opening: opening, pageRange: found))
        }
        let searchable = !page.blocks.isEmpty
        // A graphics or layout warning can coexist with complete selectable text.
        return .miss(searchable: searchable, gap: !searchable || !page.hasCompleteText)
    }
}
