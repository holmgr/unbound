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
        static let sectionLimit = 160

        let quote: String
        let offset: Int
        let section: String?
        let before: String?
        let after: String?

        enum Agreement {
            case contextual, compatible, needsUniqueHeading, conflict
        }

        func compare(with other: Self?, matchingHeading: Bool) -> Agreement {
            guard let other else { return .compatible }
            if let section, let found = other.section, section != found { return .conflict }
            if section == other.section, before == other.before, after == other.after,
                before != nil || after != nil
            {
                return .contextual
            }
            let canCompareBefore = before != nil && other.before != nil
            let canCompareAfter = after != nil && other.after != nil
            if canCompareBefore && canCompareAfter {
                return before != other.before && after != other.after ? .conflict : .compatible
            }
            guard (canCompareBefore && before != other.before) || (canCompareAfter && after != other.after)
            else { return .compatible }
            // A heading cannot corroborate itself. A saved section at the limit may be a prefix.
            guard !matchingHeading, let section, section.count < Self.sectionLimit, section == other.section
            else { return .conflict }
            return .needsUniqueHeading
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
                String($0.text.prefix(Passage.TextContext.sectionLimit))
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
        let limit = 64
        var candidates: [(position: SourcePosition, agreement: Passage.TextContext.Agreement)] = []
        var headings: [SourcePosition] = []
        pages: for index in 0..<summary.pageCount {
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
                    let other = try page.passage(at: position).context
                    // Rejected copies still count toward the search bound and quote uniqueness.
                    candidates.append((position, context.compare(with: other, matchingHeading: isHeading)))
                    if candidates.count == limit { break pages }
                    start = range.location + 1
                }
            }
        }
        _ = try await inspect()
        // A later heading can invalidate an earlier candidate, even beyond the search bound.
        let complete = candidates.count < limit
        let section = complete && headings.count == 1 ? headings.first : nil
        let matches = candidates.compactMap { position, agreement -> SourcePosition? in
            switch agreement {
            case .contextual, .compatible: position
            case .needsUniqueHeading: section == nil ? nil : position
            case .conflict: nil
            }
        }
        if candidates.count == 1, let first = matches.first, context.quote.count >= 12 {
            return .exact(first)
        }
        let contextual = candidates.filter { $0.agreement == .contextual }
        if complete, contextual.count == 1, let first = contextual.first { return .exact(first.position) }
        if !matches.isEmpty { return .ambiguous(matches) }
        return .missing(section: section)
    }
}
