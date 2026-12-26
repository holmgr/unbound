import Foundation
import PDFKit
import UnboundCore

package struct SurveyMetrics: Sendable {
    package private(set) var pages = 0
    package private(set) var warnings: [PageWarning: Int] = [:]
    package private(set) var blocks: [ReadingBlock.Kind: Int] = [:]
    package private(set) var source = 0
    package private(set) var mapped = 0
    package private(set) var hyphens = 0
    package private(set) var internalLinks = 0
    package private(set) var externalLinks = 0
    package private(set) var outline = false
    package private(set) var openUS: UInt64 = 0
    package private(set) var firstUS: UInt64 = 0
    package private(set) var p95US: UInt64 = 0
    package private(set) var totalUS: UInt64 = 0

    mutating func add(_ page: ReadingPage) {
        pages += 1
        if let warning = page.warning { warnings[warning, default: 0] += 1 }
        for block in page.blocks {
            blocks[block.kind, default: 0] += 1
            for fragment in block.fragments { mapped += fragment.sourceRange.length }
        }
    }

    package static func measure(_ data: Data, permit: SessionPermit) async throws -> Self {
        var result = Self()
        let started = DispatchTime.now().uptimeNanoseconds
        let reader = SourcePDF(data: data, permit: permit)
        let summary = try await reader.inspect()
        result.openUS = elapsed(since: started)
        var samples = [UInt64]()
        for index in 0..<summary.pageCount {
            let start = DispatchTime.now().uptimeNanoseconds
            let page = try await reader.readingPage(at: index)
            samples.append(elapsed(since: start))
            result.add(page)
        }
        await reader.release()
        result.firstUS = samples[0]
        result.p95US = samples.sorted()[(95 * samples.count - 1) / 100]
        if summary.allowsCopy { try result.countOriginal(data, permit: permit) }
        result.totalUS = elapsed(since: started)
        try permit.check()
        return result
    }

    private static func elapsed(since start: UInt64) -> UInt64 {
        (DispatchTime.now().uptimeNanoseconds - start) / 1_000
    }

    // Keep an independent source count. Using extracted lines here would hide
    // missing text. No PDFKit objects or document strings leave this pass.
    private mutating func countOriginal(_ data: Data, permit: SessionPermit) throws {
        guard let pdf = PDFDocument(data: data), pdf.allowsCopying, pdf.pageCount == pages else {
            throw PDFReadError.invalid
        }
        outline = (pdf.outlineRoot?.numberOfChildren ?? 0) > 0
        for index in 0..<pages {
            try Task.checkCancellation()
            try permit.check()
            try autoreleasepool {
                guard let page = pdf.page(at: index) else { throw PDFReadError.invalid }
                let characters = page.numberOfCharacters
                source += characters
                if characters <= 80_000, let text = page.string {
                    for line in text.split(whereSeparator: \.isNewline) {
                        if line.last == "-" || line.last == "‐" || line.last == "\u{AD}" { hyphens += 1 }
                    }
                }
                for link in page.annotations where link.type == "Link" {
                    if link.action is PDFActionURL || link.action is PDFActionRemoteGoTo {
                        externalLinks += 1
                    } else if link.action is PDFActionGoTo || link.destination != nil {
                        internalLinks += 1
                    }
                }
            }
        }
    }
}
