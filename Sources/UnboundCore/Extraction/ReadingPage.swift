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

    // A running line can sit outside the number. PDFKit can also return a mirrored
    // number after the next body line. Rank one extra line without reordering text.
    static let numberRowsPerEdge = 2
    static let numberSampleSize = numberRowsPerEdge + 1

    static func numberRows<Row>(
        _ sample: some Collection<Row>, top: Bool, midY: (Row) -> CGFloat
    ) -> ArraySlice<Row> {
        sample.sorted { top ? midY($0) > midY($1) : midY($0) < midY($1) }.prefix(numberRowsPerEdge)
    }

    private func couldWrap(at i: Int, normal: Double) -> Bool {
        (i > 0 && lines[i - 1].canWrap(to: lines[i], normal: normal))
            || (i + 1 < lines.count && lines[i].canWrap(to: lines[i + 1], normal: normal))
    }

    // Only inspect a neighbor for a page number that could join the text.
    var wrappingNumbers: [(line: SourceLine, number: Int)] {
        guard lines.count > 1 else { return [] }
        lazy var largestSize = lines.lazy.map(\.size).max() ?? 12
        let first = Self.numberRows(lines.indices.prefix(Self.numberSampleSize), top: true) {
            lines[$0].bounds.midY
        }
        let last = Self.numberRows(lines.indices.suffix(Self.numberSampleSize), top: false) {
            lines[$0].bounds.midY
        }
        let top = first.filter {
            lines[$0].bounds.midY > bounds.maxY - bounds.height * 0.09
        }
        let bottom = last.filter {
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
        func bodySizes() -> (normal: Double, largestMedian: Double) {
            let sizes = lines.lazy.map { (size: $0.size, margin: margins.contains($0.range.location)) }
                .sorted { $0.size > $1.size }
            let count = lines.count - margins.count
            var regular = 0
            var candidates = 0
            var largestMedian: Double?
            for sample in sizes {
                if sample.margin { candidates += 1 } else { regular += 1 }
                // The lower median requires a strict majority at or above this size.
                // Include only margins that help reach it, so a small footer cannot
                // mask a larger line that moved into the opposite margin.
                if largestMedian == nil, regular + candidates > (count + candidates) / 2 {
                    largestMedian = sample.size
                }
                if regular > count / 2 { return (sample.size, largestMedian ?? sample.size) }
            }
            return (12, 12)
        }
        let (normal, largestMedian) = bodySizes()
        var blocks: [ReadingBlock] = []
        var group: [SourceLine] = []
        var current = ReadingBlock.Kind.body
        var issue = warning
        var previous: SourceLine?
        var possibleStart: Int?
        func finishBlock(at end: Int, uncertainBreak: Bool = false) {
            // Only prose and code can wrap. A recovered paragraph can end on a
            // line that would have looked like a title in isolation.
            let kind = group.count > 1 && current != .code ? .body : current
            if uncertainBreak {
                issue = issue ?? .complexLayout
                possibleStart = possibleStart ?? (end - group.count)
            } else if let start = possibleStart {
                // Emit each disjoint run once. Prose needs only the joined text,
                // while code needs the common margin to recover indentation.
                let run = body[start..<end]
                if kind == .code {
                    suppressedLines.append(ReadingBlock(lines: Array(run), kind: .code, page: index).text)
                } else {
                    var text = ""
                    for line in run {
                        if !text.isEmpty && !text.hasSuffix("-") { text += " " }
                        text += line.text
                    }
                    suppressedLines.append(text)
                }
                possibleStart = nil
            }
            blocks.append(ReadingBlock(lines: group, kind: kind, page: index))
            group.removeAll(keepingCapacity: true)
        }
        for (i, line) in body.enumerated() {
            let kind = line.kind(normal: normal)
            if let prior = previous {
                let descent = prior.bounds.midY - line.bounds.midY
                if descent < -normal || abs(descent) < normal * 0.35 {
                    issue = .complexLayout
                }
                let join =
                    kind == current && (kind == .body || kind == .code)
                    && prior.canWrap(to: line, normal: normal)
                let alternative =
                    !join && largestMedian > normal && prior.canWrap(to: line, normal: largestMedian)
                    && prior.kind(normal: largestMedian) == .body && line.kind(normal: largestMedian) == .body
                if !join && !alternative {
                    finishBlock(at: i)
                } else if alternative || margins.contains(prior.range.location)
                    || margins.contains(line.range.location)
                {
                    // Only continuous prose in the alternative body size can restore
                    // a dropped wrap. Keep doubtful joins as duplicate evidence only.
                    let bodyPair =
                        prior.size == largestMedian && line.size == largestMedian
                        && prior.styles.first?.isBold == false && line.styles.first?.isBold == false
                    let numbered =
                        numberedOffsets.contains(prior.range.location)
                        || numberedOffsets.contains(line.range.location)
                    if numbered || !prior.continuesStyle(into: line) || (alternative && !bodyPair) {
                        finishBlock(at: i, uncertainBreak: true)
                    }
                }
            }
            current = kind
            group.append(line)
            previous = line
        }
        if !group.isEmpty { finishBlock(at: body.count) }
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
        let marker = #"^(?:[•‣–*-]|[0-9]{1,5}[.)]|\([0-9]{1,5}\)|\[[ xX]\])\s"#
        return text.prefix(10).range(of: marker, options: .regularExpression) != nil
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
