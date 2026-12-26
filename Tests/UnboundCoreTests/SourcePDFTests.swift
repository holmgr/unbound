import Foundation
import PDFKit
import Testing

@testable import UnboundCore
@testable import UnboundFixtures

@Test @MainActor
func extractVisiblePageFirstWithGenuineSourceCoordinates() async throws {
    let window = WindowSession(scope: .ordinary)
    let document = try SourcePDF(data: ReferenceManual.pdf(.original), permit: window.permit())
    let summary = try await document.inspect()
    #expect(summary.pageCount == 4)
    #expect(summary.title == "A Field Guide to Tides")
    let page = try await document.page(at: 1)
    #expect(page.index == 1)
    #expect(page.warning == nil)
    let line = try #require(page.lines.first { $0.text.hasPrefix("Compare the two readings") })
    #expect(line.range == NSRange(location: 322, length: 42))
    #expect(line.bounds.contains(CGPoint(x: 80, y: 446)))
    #expect(line.styles.first?.isBold == true)
    #expect(page.lines.contains { $0.text.hasPrefix("A single") && $0.styles.first?.isItalic == true })
    let last = try await document.page(at: 3)
    #expect(last.lines.contains { $0.text.contains("station") && $0.styles.first?.isCode == true })
    #expect(last.warning == nil)
}

@Test @MainActor
func selectableCaptionNeverHidesAnUnextractedDiagram() async throws {
    let window = WindowSession(scope: .ordinary)
    let document = try SourcePDF(data: ReferenceManual.pdf(.original), permit: window.permit())
    let mixed = try await document.page(at: 2)
    #expect(mixed.lines.contains { $0.text.hasPrefix("Figure 1.") })
    #expect(mixed.warning == .graphics)
}

@Test @MainActor
func extractionRejectsBadDataAndStaleOrOutOfRangeRequests() async throws {
    let window = WindowSession(scope: .ordinary)
    let permit = try window.permit()
    let bytes = ReferenceManual.pdf(.original)
    for invalid in [Data(), Data("<html>sign in</html>".utf8), Data(bytes.dropLast(40))] {
        let document = SourcePDF(data: invalid, permit: permit)
        await #expect(throws: PDFReadError.invalid) { try await document.inspect() }
    }
    let valid = SourcePDF(data: bytes, permit: permit)
    for index in [-1, 4] {
        await #expect(throws: PDFReadError.pageOutOfBounds) { try await valid.page(at: index) }
    }
    window.close()
    await #expect(throws: ReadingError.stale) { try await valid.page(at: 0) }
    await #expect(throws: ReadingError.stale) { try await valid.inspect() }
}

@Test @MainActor
func manyIndependentWindowsCanOpenWithoutStarvingSwiftWorkers() async throws {
    let owner = WindowSession(scope: .ordinary)
    let grant = try owner.permit()
    let data = ReferenceManual.pdf(.original)
    let total = try await withThrowingTaskGroup(of: Int.self, returning: Int.self) { workers in
        for index in 0..<36 {
            workers.addTask {
                let doc = SourcePDF(data: data, permit: grant)
                let page = try await doc.readingPage(at: index % 4)
                return page.blocks.isEmpty ? 0 : 1
            }
        }
        var result = 0
        for try await count in workers { result += count }
        return result
    }
    #expect(total == 36)
    owner.close()
}

extension SourcePDF {
    fileprivate func isOnBoundedWorker() -> Bool {
        let marker = DispatchSpecificKey<Int>()
        Self.workQueue.setSpecific(key: marker, value: 1)
        defer { Self.workQueue.setSpecific(key: marker, value: nil) }
        return DispatchQueue.getSpecific(key: marker) == 1 && !Thread.isMainThread
    }
}

@Test @MainActor
func synchronousFontLookupsRunOnTheBoundedPDFQueue() async throws {
    let owner = WindowSession(scope: .ordinary)
    let doc = try SourcePDF(data: ReferenceManual.pdf(.original), permit: owner.permit())
    #expect(await doc.isOnBoundedWorker())
    owner.close()
}

@Test @MainActor
func surveyCountsWarningsAndBlockKindsAcrossTheManual() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let report = try await SurveyMetrics.measure(ReferenceManual.pdf(.original), permit: owner.permit())
    #expect(report.pages == 4)
    #expect(report.warnings == [.graphics: 1])
    #expect(report.blocks[.title] == 4)
    #expect(report.blocks[.listItem] == 3)
    #expect(report.blocks[.heading] == 2)
    #expect(report.blocks[.code] == 1)
    #expect((report.blocks[.body] ?? 0) > 0)
    #expect(report.source > report.mapped && report.mapped > 0)
    #expect(report.hyphens == 0)
    #expect(!report.outline)
    #expect(report.totalUS >= report.openUS + report.firstUS)
    #expect(report.p95US >= report.firstUS)

    var columns = ProofPage()
    columns.line("Left", y: 680)
    columns.line("Right", y: 680, x: 310)
    let mixed = try await SurveyMetrics.measure(
        SyntheticPDF.render([ProofPage(), columns]), permit: owner.permit())
    #expect(mixed.warnings == [.noText: 1, .complexLayout: 1])
    var counts = SurveyMetrics()
    let dense = PositionedPage(index: 0, bounds: .zero, lines: [], warning: .tooDense)
    counts.add(dense.assemble(neighborFirstLine: nil))
    #expect(counts.warnings == [.tooDense: 1])
}

@Test @MainActor
func surveyCountsSourceCoverageAndLinksWithoutFollowingThem() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    var page = ProofPage()
    page.paragraph(["Sea-", "side"], y: 680)
    let pdf = try #require(PDFDocument(data: SyntheticPDF.render([page])))
    let first = try #require(pdf.page(at: 0))
    let destination = PDFDestination(page: first, at: .zero)
    let bounds = CGRect(x: 70, y: 670, width: 40, height: 12)
    let local = PDFAnnotation(bounds: bounds, forType: .link, withProperties: nil)
    local.destination = destination
    first.addAnnotation(local)
    let external = PDFAnnotation(bounds: bounds.offsetBy(dx: 0, dy: -21), forType: .link, withProperties: nil)
    external.url = URL(string: "https://example.invalid/marker")
    first.addAnnotation(external)
    let bytes = try #require(pdf.dataRepresentation())
    let report = try await SurveyMetrics.measure(bytes, permit: owner.permit())
    #expect(report.source == 9)
    #expect(report.mapped == 8)
    #expect(report.hyphens == 1)
    #expect(report.internalLinks == 1 && report.externalLinks == 1)
    // PDFKit discards added outlines on serialization. Write the outline directly.
    let withOutline = SyntheticPDF.render(
        [page],
        outline: [
            "<< /Type /Outlines /First 11 0 R /Last 11 0 R /Count 1 >>",
            "<< /Parent 10 0 R /Title (Section) /Dest [8 0 R /Fit] >>",
        ])
    let navigation = try await SurveyMetrics.measure(withOutline, permit: owner.permit())
    #expect(navigation.outline)
}
