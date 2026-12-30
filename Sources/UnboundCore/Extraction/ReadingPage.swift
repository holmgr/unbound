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
    // Keep margin text available for uniqueness checks without offering it as a Reader destination.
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

    func assemble(hasRunningHeader: Bool = false) -> ReadingPage {
        let header = hasRunningHeader ? lines.first?.range : nil
        var suppressedLines: [String] = []
        let body = lines.filter { line in
            let top = line.bounds.midY > bounds.maxY - bounds.height * 0.09
            let bottom = line.bounds.midY < bounds.minY + bounds.height * 0.09
            let pageNumber = (top || bottom) && line.text == String(index + 1)
            if line.range == header || pageNumber {
                suppressedLines.append(line.text)
                return false
            }
            return true
        }
        let sizes = body.map(\.size).sorted()
        let normal = sizes.isEmpty ? 12 : sizes[(sizes.count - 1) / 2]
        var blocks: [ReadingBlock] = []
        var group: [SourceLine] = []
        var current = ReadingBlock.Kind.body
        var issue = warning
        var previous: SourceLine?
        for line in body {
            let kind = line.kind(normal: normal)
            if let prior = previous {
                let descent = prior.bounds.midY - line.bounds.midY
                if descent < -normal || abs(descent) < normal * 0.35 {
                    issue = .complexLayout
                }
                let join =
                    kind == current && (kind == .body || kind == .code)
                    && descent > 0 && descent < 1.8 * prior.size
                    && (kind == .code || abs(line.bounds.minX - prior.bounds.minX) <= normal * 1.2)
                if !join {
                    blocks.append(ReadingBlock(lines: group, kind: current, page: index))
                    group.removeAll(keepingCapacity: true)
                }
            }
            current = kind
            group.append(line)
            previous = line
        }
        if !group.isEmpty { blocks.append(ReadingBlock(lines: group, kind: current, page: index)) }
        if blocks.isEmpty && issue == nil { issue = .noText }
        return ReadingPage(
            index: index, blocks: blocks, warning: issue, bounds: bounds, hasCompleteText: hasCompleteText,
            suppressedLines: suppressedLines)
    }
}

extension SourceLine {
    fileprivate var size: Double {
        max(1, styles.first?.size ?? bounds.height)
    }

    fileprivate func kind(normal: Double) -> ReadingBlock.Kind {
        if styles.first?.isCode == true { return .code }
        if size >= normal * 1.6 { return .title }
        if size >= normal * 1.2 && styles.first?.isBold == true { return .heading }
        if text.prefix(10).range(of: #"^(?:[•‣–*-]|[0-9]{1,5}[.)])\s"#, options: .regularExpression) != nil {
            return .listItem
        }
        return .body
    }
}
