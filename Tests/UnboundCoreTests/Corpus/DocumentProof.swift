import Foundation
import PDFKit
import UnboundCore

struct Mark {
    let phrase: String
    let baseline: CGFloat
    let kind: ReadingBlock.Kind?
    let x: CGFloat

    init(_ phrase: String, _ baseline: CGFloat, kind: ReadingBlock.Kind? = nil, x: CGFloat = 72) {
        self.phrase = phrase
        self.baseline = baseline
        self.kind = kind
        self.x = x
    }
}

enum PageProof {
    case text([Mark])
    case gap(PageWarning, [Mark])
}

enum QualityIssue: String, Hashable {
    case pageCount, wordAccuracy, source, structure, passage
    case unmarkedGap, unexpectedFallback, wrongWarning, missingLink, unannotated
}

struct QualityResult {
    var issues = Set<QualityIssue>()
    var words: WordScore?
    var passages = 0
    var warnings = 0
}

struct DocumentProof {
    let code: String
    let data: Data
    let pages: [PageProof]
    let text: String?
    let wraps: [Int: String]

    init(_ code: String, _ data: Data, _ pages: [PageProof], text: String? = nil, wraps: [Int: String] = [:])
    {
        self.code = code
        self.data = data
        self.pages = pages
        self.text = text
        self.wraps = wraps
    }

    @MainActor
    func evaluate() async throws -> QualityResult {
        var result = QualityResult()
        let owner = WindowSession(scope: .ordinary)
        defer { owner.close() }
        let reading = try await owner.open(OpenPDF(data: data))
        guard reading.summary.pageCount == pages.count, let original = PDFDocument(data: data),
            original.pageCount == pages.count
        else {
            result.issues.insert(.pageCount)
            return result
        }
        var actual: [String] = []
        for (index, label) in pages.enumerated() {
            let page = try await owner.showPage(index).page
            let slice = try await owner.slice(pages: index..<(index + 1), for: reading.revision)
            let flow = try owner.read(slice)
            guard page.index == index, let source = original.page(at: index),
                flow.items.allSatisfy({ $0.page == index })
            else {
                result.issues.insert(.source)
                continue
            }
            actual.append(contentsOf: page.blocks.map(\.text))
            let marks: [Mark]
            switch label {
            case .text(let required):
                if page.warning != nil { result.issues.insert(.unexpectedFallback) }
                if required.isEmpty { result.issues.insert(.unannotated) }
                marks = required
            case .gap(let reason, let required):
                marks = required
                guard let warning = page.warning else {
                    result.issues.insert(.unmarkedGap)
                    continue
                }
                if reason != warning { result.issues.insert(.wrongWarning) }
                let links = flow.items.filter { $0.warning != nil }
                if links.count == 1, let link = links.first, link.range.length > 0,
                    link.warning == reason, link.page == index,
                    flow.position(at: link.range.location) == SourcePosition(page: index, offset: 0)
                {
                    result.warnings += 1
                } else {
                    result.issues.insert(.missingLink)
                }
            }
            result.check(marks, on: source, in: flow, page: index)
        }
        if let text {
            let words = WordScore.compare(text, actual.joined(separator: "\n"), wraps: wraps)
            if !words.meetsThreshold { result.issues.insert(.wordAccuracy) }
            result.words = words
        }
        return result
    }
}

extension QualityResult {
    @MainActor
    fileprivate mutating func check(_ marks: [Mark], on source: PDFPage, in flow: ReadingFlow, page: Int) {
        let reading = flow.text as NSString
        let pdf = (source.string ?? "") as NSString
        var next = 0
        for mark in marks {
            let found = reading.range(
                of: mark.phrase, options: .literal,
                range: NSRange(location: next, length: reading.length - next))
            guard found.location != NSNotFound, found.length > 0,
                let item = flow.items.first(where: { NSLocationInRange(found.location, $0.range) }),
                let block = item.block, NSMaxRange(found) <= NSMaxRange(item.range)
            else {
                issues.insert(.passage)
                continue
            }
            next = NSMaxRange(found)
            if let kind = mark.kind, block.kind != kind { issues.insert(.structure) }
            guard let start = flow.position(at: found.location), start.page == page,
                flow.offset(for: start) == found.location,
                let line = block.fragments.first(where: { NSLocationInRange(start.offset, $0.sourceRange) }),
                NSMaxRange(line.sourceRange) <= pdf.length,
                let selection = source.selection(for: line.sourceRange),
                selection.bounds(for: source).insetBy(dx: -2, dy: -2).contains(
                    CGPoint(x: mark.x + 1, y: mark.baseline)),
                pdf.substring(with: line.sourceRange)
                    == (block.text as NSString).substring(with: line.readerRange)
            else {
                issues.insert(.source)
                continue
            }
            passages += 1
        }
    }
}
