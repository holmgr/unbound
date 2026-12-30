import Testing

@testable import UnboundCore
@testable import UnboundFixtures

private struct NumberRow {
    let top: Bool
    let third: Bool
    var words: String { top ? "bar is the safe limit." : "Disconnect pump" }
    var quote: String { top ? "1 \(words)" : "\(words) 1" }

    func page(_ number: String, displaced: Bool) -> ProofPage {
        var page = ProofPage()
        page.line("Pump installation", y: top ? 768 : 20, size: 9)
        // PDFKit can group the two columns. Put the number late from the edge
        // on the second row, or put Guide late when the number is third.
        let x = displaced && top != third ? 310 : 72
        let other = x == 72 ? 310 : 72
        if displaced && third { page.line("Guide", y: top ? 754 : 34, x: other, size: 8) }
        page.line(number, y: top ? 740 : 48, x: x, size: 12)
        let text = number == "1" ? words : "Check the gauge."
        page.line(text, y: top ? 724 : 64, x: x, size: 12)
        if displaced {
            page.line("Close the valve.", y: top ? 694 : 94, x: other, size: 12)
            page.line("Close the valve.", y: top ? 664 : 124, x: other, size: 12)
        }
        return page
    }

    @MainActor
    func check(_ first: ProofPage, _ second: ProofPage) async throws {
        let owner = WindowSession(scope: .ordinary)
        defer { owner.close() }
        let permit = try owner.permit()
        var intact = ProofPage()
        intact.line(quote, y: 650, size: 12)
        let old = SourcePDF(data: SyntheticPDF.render([intact]), permit: permit)
        let saved = try await old.readingPage(at: 0).passage(at: SourcePosition(page: 0, offset: 5))

        var cover = ProofPage()
        cover.line("Pump installation", y: 650, size: 22, face: .heading)
        let bytes = SyntheticPDF.render([cover, first, second])
        let source = SourcePDF(data: bytes, permit: permit)
        let raw = try await source.page(at: 1)
        let pair = raw.lines.filter { $0.text == "1" || $0.text == words }
        try #require(pair.map(\.text) == (top ? ["1", words] : [words, "1"]))
        let reading = try await source.readingPage(at: 1)
        #expect(reading.hasCompleteText)
        #expect(reading.blocks.flatMap(\.fragments).map(\.sourceRange) == raw.lines.map(\.range))
        try await owner.open(OpenPDF(data: bytes))
        let hit = try await owner.find(quote)
        if third {
            let start = pair[0].range.location
            #expect(reading.blocks.contains { $0.text == quote && $0.fragments.count == 2 })
            #expect(!reading.suppressedLines.contains(quote))
            #expect(hit?.position == SourcePosition(page: 1, offset: start))
            #expect(try await source.resolve(saved) == .exact(SourcePosition(page: 1, offset: start + 5)))
        } else {
            let blocks = reading.blocks.filter { $0.text == "1" || $0.text == words }
            #expect(blocks.map(\.text) == pair.map(\.text))
            #expect(reading.warning == .complexLayout && reading.suppressedLines.contains(quote))
            #expect(hit == nil)
            #expect(try await source.resolve(saved) == .missing(section: nil))
        }
    }
}

@Test(arguments: [false, true], [false, true]) @MainActor
func aDisplacedCurrentNumberOrGuideKeepsItsVisualRow(top: Bool, third: Bool) async throws {
    let layout = NumberRow(top: top, third: third)
    try await layout.check(layout.page("1", displaced: true), layout.page("2", displaced: false))
}
