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
        let body = top ? pair[1] : pair[0]
        #expect(try await owner.find(words)?.position == SourcePosition(page: 1, offset: body.range.location))
        if third {
            let start = pair[0].range.location
            #expect(reading.blocks.contains { $0.text == quote && $0.fragments.count == 2 })
            #expect(!reading.suppressedLines.contains(quote))
            if raw.lines.count == 3 { #expect(reading.warning == nil) }
            #expect(hit?.position == SourcePosition(page: 1, offset: start))
            #expect(hit?.originalCount == quote.utf16.count)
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

@Test(arguments: [false, true], [false, true]) @MainActor
func aDisplacedNeighborNumberOrGuideKeepsItsVisualRow(top: Bool, third: Bool) async throws {
    let layout = NumberRow(top: top, third: third)
    try await layout.check(layout.page("1", displaced: false), layout.page("2", displaced: true))
}

@Test(arguments: [2, 16, 30], [false, true]) @MainActor
func aMirroredNumberOrGuideCanFollowAnEntireColumn(lines: Int, third: Bool) async throws {
    let layout = NumberRow(top: true, third: third)
    var neighbor = ProofPage()
    neighbor.line("Pump installation", y: 768, size: 9)
    if third { neighbor.line("Guide", y: 754, x: 510, size: 8) }
    neighbor.line("2", y: 740, x: third ? 72 : 510, size: 12)
    neighbor.line("Check the gauge.", y: 724, size: 12)
    for i in 1..<lines {
        neighbor.line("Close the valve.", y: 724 - i * 21, size: 12)
    }
    try await layout.check(layout.page("1", displaced: false), neighbor)
}

@Test(arguments: [false, true]) @MainActor
func aPartlyClippedNumberOrOuterLabelStillCounts(third: Bool) async throws {
    let layout = NumberRow(top: true, third: third)
    var neighbor = ProofPage()
    neighbor.line("Pump installation", y: 768, size: 9)
    // At x 610 the glyph crosses the 612-point crop but remains in the text layer.
    if third { neighbor.line("M", y: 754, x: 610, size: 8) }
    neighbor.line("2", y: 740, x: third ? 72 : 610, size: 12)
    neighbor.line("Check the gauge.", y: 724, size: 12)
    try await layout.check(layout.page("1", displaced: false), neighbor)
}

@Test(arguments: [6, 17]) @MainActor
func aCrowdedMarginCannotPromoteAnInteriorNumber(rows: Int) async throws {
    let layout = NumberRow(top: true, third: true)
    var neighbor = ProofPage()
    for i in 0..<rows { neighbor.line("Setting", y: 787 - i * 2, size: 1) }
    neighbor.line("2", y: 740, x: 310, size: 12)
    neighbor.line("Check the gauge.", y: 724, size: 12)
    try await layout.check(layout.page("1", displaced: false), neighbor)
}
