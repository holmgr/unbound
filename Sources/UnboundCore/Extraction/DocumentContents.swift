import Foundation
import PDFKit

/// Source-bound navigation only. No PDF action, file reference or link escapes extraction.
public struct DocumentChapter: Sendable, Identifiable {
    public let id: Int
    public let title: String
    public let level: Int
    public let page: Int
    fileprivate let opening: UUID
    fileprivate let position: SourcePosition?
    fileprivate let ordinate: CGFloat?

    fileprivate static func label(_ raw: String) -> String {
        let safe = raw.unicodeScalars.prefix(512).filter { !$0.properties.isBidiControl }
        let line = String(String.UnicodeScalarView(safe)).split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        return String(line.prefix(160))
    }

    fileprivate func destination(in page: ReadingPage) -> SourcePosition? {
        if let position { return position }
        let headings = page.blocks.filter {
            ($0.kind == .title || $0.kind == .heading) && Self.label($0.text) == title
        }
        if headings.count == 1 { return headings[0].id }
        // An outline can point into a page without naming the section. Resolve
        // a real PDF coordinate only when it lands on or just above a line.
        guard let y = ordinate, y.isFinite, y >= page.bounds.minY, y <= page.bounds.maxY else { return nil }
        var best: (position: SourcePosition, distance: CGFloat)?
        for block in page.blocks {
            for line in block.fragments {
                let distance = y - line.bounds.maxY
                guard distance >= -line.bounds.height, distance <= 24,
                    abs(distance) < best?.distance ?? .infinity
                else { continue }
                best = (SourcePosition(page: page.index, offset: line.sourceRange.location), abs(distance))
            }
        }
        return best?.position
    }
}

public struct DocumentContents: Sendable {
    public enum Source: Sendable { case outline, headings }
    public let source: Source
    public let chapters: [DocumentChapter]
    public let truncated: Bool

    fileprivate static let limit = 2048
}

extension WindowSession {
    public func contents(progress: (@MainActor @Sendable (Int, Int) -> Void)? = nil) async throws
        -> DocumentContents
    {
        let reading = try perform(.read)
        guard reading.summary.allowsCopy else { throw ReadingError.restricted }
        let source = try activeSource()
        let outline = try await source.pdf.embeddedContents(opening: source.opening)
        try requireOpening(source.opening)
        try Task.checkCancellation()
        if let outline { return outline }

        var chapters: [DocumentChapter] = []
        let total = reading.summary.pageCount
        for index in 0..<total {
            let page =
                index == reading.page.index ? reading.page : try await source.pdf.readingPage(at: index)
            try requireOpening(source.opening)
            try Task.checkCancellation()
            for block in page.blocks where block.kind == .title || block.kind == .heading {
                let title = DocumentChapter.label(block.text)
                guard !title.isEmpty else { continue }
                guard chapters.count < DocumentContents.limit else {
                    return DocumentContents(source: .headings, chapters: chapters, truncated: true)
                }
                chapters.append(
                    DocumentChapter(
                        id: chapters.count, title: title,
                        level: block.kind == .title ? 0 : 1, page: index, opening: source.opening,
                        position: block.id, ordinate: nil))
            }
            if (index + 1).isMultiple(of: max(1, total / 20)) || index + 1 == total {
                progress?(index + 1, total)
                try requireOpening(source.opening)
                try Task.checkCancellation()
            }
        }
        return DocumentContents(source: .headings, chapters: chapters, truncated: false)
    }

    @discardableResult
    public func visit(_ chapter: DocumentChapter) async throws -> ReadingSnapshot {
        try requireOpening(chapter.opening)
        let next = try await showPage(chapter.page, at: chapter.position)
        try requireOpening(chapter.opening)
        guard let target = chapter.destination(in: next.page), target != next.anchor else { return next }
        guard try perform(.read).anchor == next.anchor else { throw ReadingError.stale }
        return try perform(.move(revision: next.revision, to: target))
    }
}

extension SourcePDF {
    func readOutline(in document: PDFDocument, opening: UUID) throws -> DocumentContents? {
        guard let root = document.outlineRoot else { return nil }
        var visited = Set<ObjectIdentifier>()
        var chapters: [DocumentChapter] = []
        var truncated = false
        var remaining = 4096
        func collect(_ node: PDFOutline, level: Int) throws {
            guard visited.insert(ObjectIdentifier(node)).inserted else { return }
            if level == 32 {
                if node.numberOfChildren > 0 { truncated = true }
                return
            }
            for index in 0..<node.numberOfChildren {
                try checkAccess()
                guard remaining > 0, chapters.count < DocumentContents.limit else {
                    truncated = true
                    return
                }
                remaining -= 1
                guard let child = node.child(at: index) else { continue }
                if child.action == nil || child.action is PDFActionGoTo,
                    let destination = child.destination,
                    let page = destination.page, page.document === document,
                    let label = child.label
                {
                    let pageIndex = document.index(for: page)
                    let title = DocumentChapter.label(label)
                    if !title.isEmpty, (0..<document.pageCount).contains(pageIndex) {
                        chapters.append(
                            DocumentChapter(
                                id: chapters.count, title: title, level: level,
                                page: pageIndex, opening: opening, position: nil,
                                ordinate: destination.point.y))
                    }
                }
                try collect(child, level: level + 1)
            }
        }
        try collect(root, level: 0)
        try checkAccess()
        return chapters.isEmpty
            ? nil : DocumentContents(source: .outline, chapters: chapters, truncated: truncated)
    }
}
