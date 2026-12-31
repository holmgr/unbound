import PDFKit
import Testing
import UnboundCore
import UnboundRendering

@testable import UnboundFixtures

// Issue 12 characterization. An indexed variable and a plain identifier should
// remain distinguishable, or Reader should direct the reader to Original.
@Test @MainActor
func surveyNotationLosesTheLoweredIndexWithoutWarning() async throws {
    func variable(indexed: Bool) -> ProofPage {
        var page = ProofPage()
        page.line("V", y: 650)
        page.line("2", y: indexed ? 646 : 650, x: 82, size: indexed ? 12 : 14)
        return page
    }
    let data = SyntheticPDF.render([variable(indexed: false), variable(indexed: true)])
    let pdf = try #require(PDFDocument(data: data))
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let source = SourcePDF(data: data, permit: permit)
    let style = ReaderStyle()
    let colors = style.palette.colors(system: .light, increasedContrast: false)

    func render(_ index: Int) async throws -> NSAttributedString {
        let page = try #require(pdf.page(at: index))
        try #require(page.string == "V2")
        // PDFKit's plain string conflates the two, but glyph geometry still distinguishes them.
        let drop = page.characterBounds(at: 0).minY - page.characterBounds(at: 1).minY
        if index == 0 {
            #expect(abs(drop) < 1)
        } else {
            #expect(drop > 3)
        }
        let positioned = try await source.page(at: index)
        #expect(positioned.lines.map(\.text) == ["V2"])
        let reading = try await source.readingPage(at: index)
        #expect(reading.warning == nil)
        let flow = ReadingFlow(pages: [reading])
        #expect(flow.position(at: 1) == SourcePosition(page: index, offset: 1))
        return try NativeTypesetter.render(flow, style: style, colors: colors, permit: permit)
    }

    let plain = try await render(0)
    let indexed = try await render(1)
    #expect(plain.string == "V2")
    #expect(indexed.isEqual(to: plain))
}
