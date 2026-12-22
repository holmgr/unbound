import Foundation
import PDFKit

public enum PDFReadError: Error, Equatable, Sendable {
    case invalid, passwordRequired, restricted, tooLarge, pageOutOfBounds
}

public struct PDFSummary: Sendable {
    public let pageCount: Int
    public let title: String?
    public let allowsCopy: Bool
}

public enum PageWarning: String, Sendable, Codable {
    case graphics, noText, complexLayout, tooDense, restricted
}

public struct PositionedPage: Sendable {
    public let index: Int
    public let bounds: CGRect
    public let lines: [SourceLine]
    public let warning: PageWarning?
}

public struct SourceLine: Sendable {
    public let text: String
    public let range: NSRange
    public let bounds: CGRect
    public let styles: [SourceStyle]
}

public struct SourceStyle: Sendable {
    public let range: NSRange
    public let size: Double
    public let isBold: Bool
    public let isItalic: Bool
    public let isCode: Bool
}

/// Confine PDFKit objects to one serial executor. Only value snapshots cross the boundary.
public actor SourcePDF {
    // PDFKit can synchronously wait on the font service. Bound that work across windows
    // without occupying every thread of Swift's cooperative executor.
    static let workQueue = DispatchSerialQueue(
        label: "com.holmgr.Unbound.pdf-extraction", qos: .userInitiated)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { Self.workQueue.asUnownedSerialExecutor() }
    public static let byteLimit = 192 * 1024 * 1024
    private var bytes: Data
    private var opened: PDFDocument?
    private let permit: SessionPermit

    public init(data: Data, permit: SessionPermit) {
        bytes = data
        self.permit = permit
    }

    static func validate(data: Data, permit: SessionPermit) async throws -> PDFSummary {
        let source = SourcePDF(data: data, permit: permit)
        let summary = try await source.inspect()
        _ = try await source.page(at: 0)
        if summary.pageCount > 1 { _ = try await source.page(at: summary.pageCount - 1) }
        await source.release()
        return summary
    }

    public func release() {
        bytes = Data()
        opened = nil
    }

    public func inspect() throws -> PDFSummary {
        let pdf = try document()
        let title = pdf.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String
        let result = PDFSummary(
            pageCount: pdf.pageCount, title: title.map { String($0.prefix(512)) },
            allowsCopy: pdf.allowsCopying
        )
        try checkAccess()
        return result
    }

    public func page(at index: Int) throws -> PositionedPage {
        let pdf = try document()
        guard (0..<pdf.pageCount).contains(index) else { throw PDFReadError.pageOutOfBounds }
        guard let page = pdf.page(at: index) else { throw PDFReadError.invalid }
        let bounds = page.bounds(for: .cropBox)
        guard bounds.width.isFinite, bounds.height.isFinite,
            (1...100_000).contains(bounds.width), (1...100_000).contains(bounds.height)
        else { throw PDFReadError.invalid }

        let result: PositionedPage
        if !pdf.allowsCopying {
            result = PositionedPage(index: index, bounds: bounds, lines: [], warning: .restricted)
        } else if page.numberOfCharacters > 80_000 {
            result = PositionedPage(index: index, bounds: bounds, lines: [], warning: .tooDense)
        } else {
            result = try extract(page, index: index, bounds: bounds)
        }
        try checkAccess()
        return result
    }

    private func checkAccess() throws {
        try Task.checkCancellation()
        try permit.check()
    }

    private func document() throws -> PDFDocument {
        try checkAccess()
        if let opened { return opened }
        guard bytes.count <= Self.byteLimit else { throw PDFReadError.tooLarge }
        guard bytes.starts(with: "%PDF-".utf8),
            bytes.suffix(2048).range(of: Data("%%EOF".utf8), options: .backwards) != nil,
            let pdf = PDFDocument(data: bytes)
        else { throw PDFReadError.invalid }
        guard !pdf.isLocked else { throw PDFReadError.passwordRequired }
        guard pdf.pageCount > 0 else { throw PDFReadError.invalid }
        guard pdf.pageCount <= 20_000 else { throw PDFReadError.tooLarge }
        guard pdf.page(at: 0) != nil else { throw PDFReadError.invalid }
        try checkAccess()
        opened = pdf
        return pdf
    }

    private func extract(_ page: PDFPage, index: Int, bounds: CGRect) throws -> PositionedPage {
        guard let attributed = page.attributedString, attributed.length > 0 else {
            return PositionedPage(index: index, bounds: bounds, lines: [], warning: .noText)
        }
        guard attributed.length == page.numberOfCharacters else {
            return PositionedPage(index: index, bounds: bounds, lines: [], warning: .complexLayout)
        }
        let text = attributed.string as NSString
        var position = 0
        var lines: [SourceLine] = []
        var warning = drawingWarning(page)
        if page.rotation != 0 { warning = .complexLayout }
        while position < text.length {
            try checkAccess()
            guard lines.count < 2_000 else {
                return PositionedPage(index: index, bounds: bounds, lines: [], warning: .tooDense)
            }
            var end = 0
            var contentsEnd = 0
            text.getLineStart(
                nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: position, length: 0))
            guard end > position else { throw PDFReadError.invalid }
            let range = NSRange(location: position, length: contentsEnd - position)
            position = end
            let value = text.substring(with: range)
            if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            guard let box = page.selection(for: range)?.bounds(for: page), !box.isEmpty,
                box.intersects(bounds), !box.isInfinite
            else {
                warning = .complexLayout
                continue
            }
            var styles: [SourceStyle] = []
            attributed.enumerateAttribute(.font, in: range) { value, span, _ in
                guard let font = value as? NSFont else { return }
                let traits = font.fontDescriptor.symbolicTraits
                styles.append(
                    SourceStyle(
                        range: span, size: font.pointSize,
                        isBold: traits.contains(.bold), isItalic: traits.contains(.italic),
                        isCode: traits.contains(.monoSpace)
                    ))
            }
            lines.append(SourceLine(text: value, range: range, bounds: box, styles: styles))
        }
        return PositionedPage(
            index: index, bounds: bounds, lines: lines, warning: lines.isEmpty ? .noText : warning)
    }
}

/// A painted path, image, form XObject or shading can carry information absent from selectable text.
/// Treat an unscannable stream conservatively. Do not fetch or follow any PDF action.
private func drawingWarning(_ page: PDFPage) -> PageWarning? {
    guard let ref = page.pageRef, let table = CGPDFOperatorTableCreate() else { return .complexLayout }
    defer { CGPDFOperatorTableRelease(table) }
    for name in ["Do", "BI", "EI", "sh", "S", "s", "f", "F", "f*", "B", "B*", "b", "b*"] {
        CGPDFOperatorTableSetCallback(table, name) { _, context in
            context?.assumingMemoryBound(to: Bool.self).pointee = true
        }
    }
    let stream = CGPDFContentStreamCreateWithPage(ref)
    defer { CGPDFContentStreamRelease(stream) }
    var painted = false
    let completed = withUnsafeMutablePointer(to: &painted) { result in
        let scanner = CGPDFScannerCreate(stream, table, result)
        defer { CGPDFScannerRelease(scanner) }
        return CGPDFScannerScan(scanner)
    }
    guard completed else { return .complexLayout }
    return painted ? .graphics : nil
}

extension SourcePDF {
    public func readingPage(at index: Int) throws -> ReadingPage {
        let positioned = try page(at: index)
        let pdf = try document()
        var neighbor: String?
        if pdf.allowsCopying, pdf.pageCount > 1, let first = positioned.lines.first,
            first.bounds.midY > positioned.bounds.maxY - 0.09 * positioned.bounds.height,
            let adjacent = pdf.page(at: index == 0 ? 1 : index - 1),
            adjacent.numberOfCharacters <= 80_000
        {
            neighbor = adjacent.string?.split(whereSeparator: \.isNewline).first.map(String.init)
        }
        let result = positioned.assemble(neighborFirstLine: neighbor)
        try checkAccess()
        return result
    }
}
