import Foundation

/// A PDF location remains usable if policy forbids retaining any of the textual context.
public struct Passage: Codable, Equatable, Sendable {
    public let position: SourcePosition
    public let block: SourcePosition?
    public let bounds: CGRect?
    public var quote: String? { context?.quote }
    public var section: String? { context?.section }
    fileprivate let context: TextContext?

    fileprivate struct TextContext: Codable, Equatable, Sendable {
        let quote: String
        let offset: Int
        let section: String?
        let before: String?
        let after: String?

        func conflicts(with other: Self?, matchingHeading: Bool) -> Bool {
            guard let other else { return false }
            if let section, let found = other.section, section != found { return true }
            let canCompareBefore = before != nil && other.before != nil
            let canCompareAfter = after != nil && other.after != nil
            if canCompareBefore && canCompareAfter {
                return before != other.before && after != other.after
            }
            // A shared heading can corroborate an edited lone neighbor, unless the
            // heading is itself the literal match.
            if !matchingHeading, let section, section == other.section { return false }
            return (canCompareBefore && before != other.before) || (canCompareAfter && after != other.after)
        }
    }

    public func coordinatesOnly() -> Self {
        Self(position: position, block: block, bounds: bounds, context: nil)
    }
}

public enum PassageMatch: Equatable, Sendable {
    case exact(SourcePosition)
    case ambiguous([SourcePosition])
    case missing(section: SourcePosition?)
}

extension ReadingPage {
    public func passage(at position: SourcePosition) throws -> Passage {
        guard contains(position) else { throw ReadingError.invalidPosition }
        guard let i = blocks.firstIndex(where: { $0.offset(of: position) != nil }),
            let offset = blocks[i].offset(of: position)
        else { return Passage(position: position, block: nil, bounds: nil, context: nil) }
        let block = blocks[i]
        let box = block.fragments.last { $0.readerRange.location <= offset }?.bounds
        let value = block.text as NSString
        let start = min(max(0, offset - 192), max(0, value.length - 384))
        let window = value.rangeOfComposedCharacterSequences(
            for: NSRange(location: start, length: min(384, value.length)))
        let context = Passage.TextContext(
            quote: value.substring(with: window), offset: offset - window.location,
            section: blocks[...i].last { $0.kind == .title || $0.kind == .heading }.map {
                String($0.text.prefix(160))
            },
            before: i > 0 ? String(blocks[i - 1].text.suffix(96)) : nil,
            after: i + 1 < blocks.count ? String(blocks[i + 1].text.prefix(96)) : nil)
        return Passage(position: position, block: block.id, bounds: box, context: context)
    }
}

extension SourcePDF {
    /// Search only for literal text. Similar spelling or a nearby page number is never proof.
    public nonisolated func resolve(_ passage: Passage) async throws -> PassageMatch {
        let summary = try await inspect()
        guard summary.allowsCopy, let context = passage.context, !context.quote.isEmpty,
            (0...context.quote.utf16.count).contains(context.offset)
        else { return .missing(section: nil) }
        var literalCount = 0
        var matches: [SourcePosition] = []
        var contextual: [SourcePosition] = []
        var headings: [SourcePosition] = []
        for index in 0..<summary.pageCount {
            let page = try await readingPage(at: index)
            for block in page.blocks {
                try Task.checkCancellation()
                let isHeading = block.kind == .title || block.kind == .heading
                if isHeading, block.text == context.section, headings.count < 2 {
                    headings.append(block.id)
                }
                let text = block.text as NSString
                var start = 0
                while start < text.length {
                    let range = text.range(
                        of: context.quote, options: .literal,
                        range: NSRange(location: start, length: text.length - start))
                    if range.location == NSNotFound { break }
                    let position = block.position(atUTF16: range.location + context.offset)
                    // Rejected copies still count toward the search bound and quote uniqueness.
                    literalCount += 1
                    let other = try page.passage(at: position).context
                    if !context.conflicts(with: other, matchingHeading: isHeading) {
                        matches.append(position)
                        if let other,
                            context.section == other.section, context.before == other.before,
                            context.after == other.after,
                            context.before != nil || context.after != nil
                        {
                            contextual.append(position)
                        }
                    }
                    if literalCount == 64 {
                        _ = try await inspect()
                        return matches.isEmpty ? .missing(section: nil) : .ambiguous(matches)
                    }
                    start = range.location + 1
                }
            }
        }
        _ = try await inspect()
        if literalCount == 1, let first = matches.first, context.quote.count >= 12 {
            return .exact(first)
        }
        if contextual.count == 1, let first = contextual.first { return .exact(first) }
        if !matches.isEmpty { return .ambiguous(matches) }
        return .missing(section: headings.count == 1 ? headings.first : nil)
    }
}
