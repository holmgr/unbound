import Testing

@testable import UnboundCore
@testable import UnboundFixtures

@Test(arguments: [false, true], [false, true]) @MainActor
func printedNumbersAfterACoverCannotCompleteAnInstruction(top: Bool, italic: Bool) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let words = top ? "bar is the safe limit." : "Disconnect pump"
    var cover = ProofPage()
    cover.line("Pump installation", y: 680, size: 20, face: .heading)
    func numbered(_ number: String, x: Int) -> ProofPage {
        var page = ProofPage()
        page.line(number, y: top ? 750 : 48, x: x, face: italic ? .italic : .serif)
        page.line(words, y: top ? 730 : 68, x: x)
        return page
    }
    let first = numbered("1", x: 72)
    let second = numbered("2", x: 310)
    let source = SourcePDF(data: SyntheticPDF.render([cover, first, second]), permit: permit)
    // Both the first page after the cover and the last page have just one confirming neighbor.
    for index in [1, 2] {
        let expected = top ? [String(index), words] : [words, String(index)]
        let quote = expected.joined(separator: " ")
        var instruction = ProofPage()
        instruction.line(quote, y: 600)
        let old = SourcePDF(data: SyntheticPDF.render([instruction]), permit: permit)
        let saved = try await old.readingPage(at: 0).passage(at: SourcePosition(page: 0, offset: 5))
        try #require(saved.quote == quote)
        let raw = try await source.page(at: index)
        try #require(raw.lines.map(\.text) == expected)
        let reading = try await source.readingPage(at: index)
        #expect(reading.blocks.map(\.text) == expected)
        #expect(reading.blocks.flatMap(\.fragments).map(\.sourceRange) == raw.lines.map(\.range))
        #expect(reading.warning == .complexLayout && reading.hasCompleteText)
        #expect(reading.suppressedLines == [quote])
        #expect(try await source.resolve(saved) == .missing(section: nil))
    }

    // A physical page three does not confirm a printed one. Keep the genuine wrap.
    if !italic {
        let pages = [cover, first, numbered("3", x: 310)]
        let control = SourcePDF(data: SyntheticPDF.render(pages), permit: permit)
        let reading = try await control.readingPage(at: 1)
        #expect(reading.blocks.map(\.text) == [top ? "1 \(words)" : "\(words) 1"])
        #expect(reading.warning == nil && reading.hasCompleteText)
    }
}
