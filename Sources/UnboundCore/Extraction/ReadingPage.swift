import Foundation

public struct SourcePosition: Hashable, Codable, Sendable, Comparable {
    public let page: Int
    public let offset: Int

    public init(page: Int, offset: Int) {
        self.page = page
        self.offset = offset
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.page, lhs.offset) < (rhs.page, rhs.offset)
    }
}

public struct ReadingPage: Sendable, Identifiable {
    public var id: Int { index }
    public let index: Int
    public let blocks: [ReadingBlock]
    public let warning: PageWarning?
    public let bounds: CGRect
    let hasCompleteText: Bool
    // The same first line can be suppressed, retained or joined into a paragraph.
    let runningHeader: String?
    // Include possible joins across uncertain margins for uniqueness checks only.
    let suppressedLines: [String]
}

public struct ReadingBlock: Sendable, Identifiable {
    public enum Kind: String, Sendable {
        case title, heading, body, listItem, code
    }

    public struct Fragment: Sendable {
        public let readerRange: NSRange
        public let sourceRange: NSRange
        public let bounds: CGRect
        public let styles: [SourceStyle]
    }

    public let id: SourcePosition
    public let kind: Kind
    public let text: String
    public let fragments: [Fragment]

    public func position(atUTF16 offset: Int) -> SourcePosition {
        guard let line = fragments.last(where: { $0.readerRange.location <= offset }) else { return id }
        let delta = min(offset - line.readerRange.location, line.sourceRange.length)
        return SourcePosition(page: id.page, offset: line.sourceRange.location + delta)
    }

    public func offset(of position: SourcePosition) -> Int? {
        guard position.page == id.page,
            let line = fragments.first(where: {
                ($0.sourceRange.location...NSMaxRange($0.sourceRange)).contains(position.offset)
            })
        else { return nil }
        return line.readerRange.location + (position.offset - line.sourceRange.location)
    }

    fileprivate init(lines: [SourceLine], kind: Kind, page: Int) {
        self.kind = kind
        self.id = SourcePosition(page: page, offset: lines[0].range.location)
        var string = ""
        var spans: [Fragment] = []
        let margin = lines.map(\.bounds.minX).min() ?? 0
        for line in lines {
            if kind == .code {
                if !spans.isEmpty { string += "\n" }
                // PDFKit removes visual whitespace before the first glyph of a code line.
                let cell = max(1, line.bounds.width / CGFloat(max(1, line.text.count)))
                let count = min(96, max(0, ((line.bounds.minX - margin) / cell).rounded()))
                string += String(repeating: " ", count: Int(count))
            } else if !string.isEmpty && !string.hasSuffix("-") {
                string += " "
            }
            let mapped = NSRange(location: string.utf16.count, length: line.text.utf16.count)
            spans.append(
                Fragment(
                    readerRange: mapped, sourceRange: line.range, bounds: line.bounds, styles: line.styles))
            string += line.text
        }
        text = string
        fragments = spans
    }
}

extension PositionedPage {
    var headerCandidate: SourceLine? {
        guard let first = lines.first, first.range.location == 0, first.size < 12,
            first.bounds.midY > bounds.maxY - bounds.height * 0.09
        else { return nil }
        return first
    }

    // A running line can sit outside the number on either page.
    static let numberRowsPerEdge = 2

    private func couldWrap(at i: Int, normal: Double) -> Bool {
        (i > 0 && lines[i - 1].canWrap(to: lines[i], normal: normal))
            || (i + 1 < lines.count && lines[i].canWrap(to: lines[i + 1], normal: normal))
    }

    // Only inspect a neighbor for a page number that could join the text.
    var wrappingNumbers: [(line: SourceLine, number: Int)] {
        guard lines.count > 1 else { return [] }
        lazy var largestSize = lines.lazy.map(\.size).max() ?? 12
        let top = lines.indices.prefix(Self.numberRowsPerEdge).filter {
            lines[$0].bounds.midY > bounds.maxY - bounds.height * 0.09
        }
        let bottom = lines.indices.suffix(Self.numberRowsPerEdge).filter {
            lines[$0].bounds.midY < bounds.minY + bounds.height * 0.09
        }
        return (top + bottom).compactMap { i in
            let line = lines[i]
            // A cover can shift printed numbering away from the PDF's page indices.
            guard line.text.utf8.count <= 5, let number = Int(line.text),
                number > 0, String(number) == line.text, couldWrap(at: i, normal: largestSize)
            else { return nil }
            return (line, number)
        }
    }

    func assemble(hasRunningHeader: Bool = false, numberedOffsets: Set<Int> = []) -> ReadingPage {
        // The body median is unknown until filtering. Bound it from above so small print
        // cannot lose an indented continuation that paragraph assembly would have joined.
        lazy var largestSize = lines.lazy.map(\.size).max() ?? 12
        var suppressedLines: [String] = []
        var margins: Set<Int> = []
        let body = lines.enumerated().compactMap { i, line -> SourceLine? in
            let top = line.bounds.midY > bounds.maxY - bounds.height * 0.09
            let bottom = line.bounds.midY < bounds.minY + bounds.height * 0.09
            let pageNumber =
                (top || bottom)
                && (line.text == String(index + 1) || numberedOffsets.contains(line.range.location))
            guard (hasRunningHeader && i == 0) || pageNumber else { return line }
            // Repeated checklists still need the first step as context for the next one.
            if line.startsListItem { return line }
            margins.insert(line.range.location)
            // A suppressed fragment alone cannot reveal a quote that spans the line break.
            if couldWrap(at: i, normal: largestSize) { return line }
            suppressedLines.append(line.text)
            return nil
        }
        // Retaining a possible continuation must not change the body indent or heading thresholds.
        let sizes = body.lazy.filter { !margins.contains($0.range.location) }.map(\.size).sorted()
        let normal = sizes.isEmpty ? 12 : sizes[(sizes.count - 1) / 2]
        var blocks: [ReadingBlock] = []
        var group: [SourceLine] = []
        var current = ReadingBlock.Kind.body
        var issue = warning
        var previous: SourceLine?
        var possibleWrap: [SourceLine] = []
        func finishBlock(uncertainBreak: Bool = false) {
            // A change of type or an aligned number on the next page casts doubt on the wrap.
            // Keep both lines mapped separately and check the possible full quote too.
            if uncertainBreak {
                issue = issue ?? .complexLayout
                possibleWrap.append(contentsOf: group)
            } else if !possibleWrap.isEmpty {
                suppressedLines.append(
                    ReadingBlock(lines: possibleWrap + group, kind: current, page: index).text)
                possibleWrap.removeAll(keepingCapacity: true)
            }
            blocks.append(ReadingBlock(lines: group, kind: current, page: index))
            group.removeAll(keepingCapacity: true)
        }
        for line in body {
            let kind = line.kind(normal: normal)
            if let prior = previous {
                let descent = prior.bounds.midY - line.bounds.midY
                if descent < -normal || abs(descent) < normal * 0.35 {
                    issue = .complexLayout
                }
                let join =
                    kind == current && (kind == .body || kind == .code)
                    && prior.canWrap(to: line, normal: normal)
                if !join {
                    finishBlock()
                } else if margins.contains(prior.range.location) || margins.contains(line.range.location),
                    !prior.continuesStyle(into: line) || numberedOffsets.contains(prior.range.location)
                        || numberedOffsets.contains(line.range.location)
                {
                    finishBlock(uncertainBreak: true)
                }
            }
            current = kind
            group.append(line)
            previous = line
        }
        if !group.isEmpty { finishBlock() }
        if blocks.isEmpty && issue == nil { issue = .noText }
        return ReadingPage(
            index: index, blocks: blocks, warning: issue, bounds: bounds, hasCompleteText: hasCompleteText,
            runningHeader: hasRunningHeader ? lines.first?.text : nil, suppressedLines: suppressedLines)
    }
}

extension SourceLine {
    fileprivate var size: Double {
        max(1, styles.first?.size ?? bounds.height)
    }

    fileprivate var startsListItem: Bool {
        text.prefix(10).range(
            of: #"^(?:[•‣–*-]|[0-9]{1,5}[.)]|\([0-9]{1,5}\)|\[ \])\s"#, options: .regularExpression) != nil
    }

    fileprivate func continuesStyle(into next: SourceLine) -> Bool {
        guard let end = styles.last, let start = next.styles.first else { return false }
        return end.size == start.size && end.isBold == start.isBold && end.isItalic == start.isItalic
    }

    fileprivate func canWrap(to next: SourceLine, normal: Double) -> Bool {
        let descent = bounds.midY - next.bounds.midY
        guard descent > 0, descent < 1.8 * size else { return false }
        return styles.first?.isCode == true || abs(bounds.minX - next.bounds.minX) <= normal * 1.2
    }

    fileprivate func kind(normal: Double) -> ReadingBlock.Kind {
        if styles.first?.isCode == true { return .code }
        if size >= normal * 1.6 { return .title }
        if size >= normal * 1.2 && styles.first?.isBold == true { return .heading }
        if startsListItem { return .listItem }
        return .body
    }
}
