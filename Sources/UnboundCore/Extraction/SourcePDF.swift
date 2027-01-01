import CryptoKit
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
    // A layout warning can coexist with complete text. Early exits leave coverage unproven.
    private(set) var hasCompleteText = false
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

    func embeddedContents(opening: UUID) throws -> DocumentContents? {
        try readOutline(in: document(), opening: opening)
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

    func checkAccess() throws {
        try Task.checkCancellation()
        try permit.check()
    }

    struct Candidate: Sendable {
        let revision: UUID
        let byteCount: Int
        let digest: Data
    }

    enum Comparison: Sendable {
        case response(Data)
        case stored([Candidate])
    }

    enum Match: Sendable {
        case response
        case stored(Set<UUID>)
    }

    /// Compare against a still-authorized view without exporting its bytes
    /// or keeping a fingerprint after withdrawal.
    func match(_ incoming: Comparison, requestedBy requester: SessionPermit) throws -> Match? {
        try checkAccess()
        switch incoming {
        case .response(let data): guard bytes.count == data.count else { return nil }
        case .stored(let candidates):
            guard candidates.contains(where: { $0.byteCount == bytes.count }) else { return nil }
        }
        var hash = SHA256()
        for offset in stride(from: 0, to: bytes.count, by: BodyStream.chunkSize) {
            try requester.check()
            try checkAccess()
            let chunk = bytes.dropFirst(offset).prefix(BodyStream.chunkSize)
            switch incoming {
            case .response(let data):
                guard chunk == data.dropFirst(offset).prefix(BodyStream.chunkSize) else { return nil }
            case .stored: hash.update(data: chunk)
            }
        }
        try requester.check()
        try checkAccess()
        guard case .stored(let candidates) = incoming else { return .response }
        let digest = Data(hash.finalize())
        let copies = candidates.compactMap { candidate in
            candidate.byteCount == bytes.count && candidate.digest == digest ? candidate.revision : nil
        }
        return copies.isEmpty ? nil : .stored(Set(copies))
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
        guard let value = page.string, !value.isEmpty else {
            return PositionedPage(
                index: index, bounds: bounds, lines: [], warning: .noText,
                hasCompleteText: page.numberOfCharacters == 0)
        }
        let text = value as NSString
        guard text.length == page.numberOfCharacters, let ref = page.pageRef else {
            return PositionedPage(index: index, bounds: bounds, lines: [], warning: .complexLayout)
        }
        let paint = PagePaint.scan(ref)
        var position = 0
        var lines: [SourceLine] = []
        var hasCompleteText = true
        var warning = paint.warning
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
                hasCompleteText = false
                warning = .complexLayout
                continue
            }
            let spans = paint.styles(for: value, range: range, box: box)
            if spans == nil && warning == nil { warning = .complexLayout }
            let styles = spans ?? []
            lines.append(SourceLine(text: value, range: range, bounds: box, styles: styles))
        }
        return PositionedPage(
            index: index, bounds: bounds, lines: lines, warning: lines.isEmpty ? .noText : warning,
            hasCompleteText: hasCompleteText)
    }
}

extension SourcePDF {
    public func readingPage(at index: Int) throws -> ReadingPage {
        let positioned = try page(at: index)
        let margins = try runningMargins(on: positioned)
        let result = positioned.assemble(hasRunningHeader: margins.header, numberedOffsets: margins.numbers)
        try checkAccess()
        return result
    }

    private func runningMargins(on page: PositionedPage) throws -> (header: Bool, numbers: Set<Int>) {
        let header = page.headerCandidate
        let numbers = page.wrappingNumbers
        guard header != nil || !numbers.isEmpty else { return (false, []) }
        let pdf = try document()
        guard pdf.allowsCopying, pdf.pageCount > 1 else { return (false, []) }
        let neighbor = page.index == 0 ? 1 : page.index - 1
        let found = try alignedMargins(on: page, in: pdf, at: neighbor, header: header, numbers: numbers)
        // A cover or divider may have no page number. Only read the other
        // neighbor for numbers still at risk of joining a body line.
        guard page.index > 0, page.index + 1 < pdf.pageCount, found.numbers.count < numbers.count else {
            return found
        }
        try checkAccess()
        let unresolved = numbers.filter { !found.numbers.contains($0.line.range.location) }
        let next = try alignedMargins(on: page, in: pdf, at: page.index + 1, header: nil, numbers: unresolved)
        return (found.header, found.numbers.union(next.numbers))
    }

    private func alignedMargins(
        on page: PositionedPage, in pdf: PDFDocument, at neighbor: Int, header: SourceLine?,
        numbers: [(line: SourceLine, number: Int)]
    ) throws -> (header: Bool, numbers: Set<Int>) {
        guard let adjacent = pdf.page(at: neighbor) else { return (false, []) }
        let count = adjacent.numberOfCharacters
        guard (1...80_000).contains(count), let value = adjacent.string, value.utf16.count == count
        else { return (false, []) }
        try checkAccess()
        let crop = adjacent.bounds(for: .cropBox)
        let text = value as NSString
        // A header and several numbers can share a sample. Keep the existing limit
        // of six full-line measurements across both margins of this neighbor.
        var boxes: [NSRange: CGRect] = [:]
        func measure(_ range: NSRange) throws -> CGRect? {
            if boxes[range] == nil {
                guard boxes.count < 6 else { return nil }
                try checkAccess()
                boxes[range] = adjacent.selection(for: range)?.bounds(for: adjacent) ?? .null
            }
            guard let box = boxes[range], !box.isEmpty, !box.isInfinite else { return nil }
            return box
        }

        func aligned(_ line: SourceLine, expectedNumber: String? = nil) throws -> Bool {
            let top = line.bounds.midY > page.bounds.midY
            let inset = top ? page.bounds.maxY - line.bounds.midY : line.bounds.midY - page.bounds.minY
            let candidates: [NSRange]
            var outer: [NSRange] = []
            if let expectedNumber {
                guard value.contains(expectedNumber) else { return false }
                guard
                    let sample = try numberRows(
                        on: adjacent, text: text, crop: crop, top: top, inset: inset,
                        height: line.bounds.height)
                else {
                    // Even the number's own row was too crowded to measure. Keep
                    // an uncertain break only for a complete decimal line.
                    return value.range(of: "(?m)^\(expectedNumber)$", options: .regularExpression) != nil
                }
                candidates = sample.candidates
                outer = sample.outer
            } else {
                // Running headers must still match the first line in source order.
                var contentsEnd = 0
                text.getLineStart(
                    nil, end: nil, contentsEnd: &contentsEnd, for: NSRange(location: 0, length: 1))
                candidates = [NSRange(location: 0, length: contentsEnd)]
            }
            for range in candidates {
                if let expectedNumber, range.length != expectedNumber.utf16.count { continue }
                guard text.substring(with: range) == (expectedNumber ?? line.text) else { continue }
                // Missing geometry cannot safely turn a possible page number into prose.
                guard let box = try measure(range) else { return expectedNumber != nil }
                let other = top ? crop.maxY - box.midY : box.midY - crop.minY
                guard box.intersects(crop), other < crop.height * 0.09, abs(other - inset) <= 1,
                    abs(box.height - line.bounds.height) <= 1
                else { continue }
                if outer.count <= PositionedPage.numberRowsPerEdge && outer.contains(range) { return true }
                var ahead = 0
                for row in outer where row != range {
                    guard let prior = try measure(row), prior.intersects(crop) else { continue }
                    let closer = top ? prior.midY > box.midY : prior.midY < box.midY
                    if closer || (prior.midY == box.midY && row.location < range.location) {
                        ahead += 1
                        if ahead == PositionedPage.numberRowsPerEdge { break }
                    }
                }
                if ahead < PositionedPage.numberRowsPerEdge { return true }
            }
            return false
        }
        var repeated = false
        if let header { repeated = try aligned(header) }
        var offsets: Set<Int> = []
        for (line, number) in numbers {
            let expected = number + (neighbor - page.index)
            if expected > 0, try aligned(line, expectedNumber: String(expected)) {
                offsets.insert(line.range.location)
            }
        }
        return (repeated, offsets)
    }

    private func numberRows(
        on page: PDFPage, text: NSString, crop: CGRect, top: Bool, inset: CGFloat, height: CGFloat
    ) throws -> (candidates: [NSRange], outer: [NSRange])? {
        // Include all columns from the edge through the expected number. One point of
        // tolerance on both center and height adds 1.5 points to its half-height.
        // Extend beyond the crop for partially visible glyphs. Check full boxes later.
        let radius = height / 2 + 1.5
        let y = top ? crop.maxY - inset : crop.minY + inset
        let band = CGRect(
            x: crop.minX - radius, y: (top ? y : crop.minY) - radius,
            width: crop.width + 2 * radius, height: inset + 2 * radius)
        let sample = try marginRows(on: page, in: band, text: text)
        if sample.complete { return (sample.rows, sample.rows) }
        // A crowded margin may hide the number. Look at its expected position
        // separately and keep the outer lines as evidence against a match.
        let row = CGRect(x: band.minX, y: y - radius, width: band.width, height: 2 * radius)
        let close = try marginRows(on: page, in: row, text: text)
        return close.complete ? (close.rows, sample.rows) : nil
    }

    // A rectangular selection can contain partial lines and trailing line breaks.
    // Recover whole source lines before comparing decimal text or measuring a row.
    private func marginRows(
        on page: PDFPage, in band: CGRect, text: NSString
    ) throws -> (rows: [NSRange], complete: Bool) {
        try checkAccess()
        guard let selection = page.selection(for: band) else { return ([], true) }
        let count = selection.numberOfTextRanges(on: page)
        let limit = 16
        var rows: [NSRange] = []
        for i in 0..<min(limit, count) {
            let span = selection.range(at: i, on: page)
            guard span.location >= 0, span.location < text.length,
                span.length > 0, span.length <= text.length - span.location
            else { return (rows, false) }
            var start = 0
            var end = 0
            var contentsEnd = 0
            text.getLineStart(
                &start, end: &end, contentsEnd: &contentsEnd,
                for: NSRange(location: span.location, length: 1))
            guard NSMaxRange(span) <= end else { return (rows, false) }
            let range = NSRange(location: start, length: contentsEnd - start)
            if range.length > 0 && !rows.contains(range) { rows.append(range) }
        }
        return (rows, count <= limit)
    }
}
