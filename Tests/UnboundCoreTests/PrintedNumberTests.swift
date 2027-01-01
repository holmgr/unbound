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

@Test(arguments: [false, true]) @MainActor
func aRunningLineOutsideTheNumberCannotTurnItIntoAQuantity(top: Bool) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let words = top ? "bar is the safe limit." : "Disconnect pump"
    let pair = top ? ["7", words] : [words, "7"]
    let quote = pair.joined(separator: " ")
    var intact = ProofPage()
    intact.line(quote, y: 600)
    let old = SourcePDF(data: SyntheticPDF.render([intact]), permit: permit)
    let saved = try await old.readingPage(at: 0).passage(at: SourcePosition(page: 0, offset: 5))
    let label = "Pump installation"
    func page(_ number: String, outer: Bool) -> ProofPage {
        var page = ProofPage()
        if outer { page.line(label, y: top ? 768 : 20, size: 9) }
        page.line(number, y: top ? 740 : 48, x: number == "7" ? 72 : 310)
        if number == "7" {
            page.line(words, y: top ? 720 : 68)
        } else {
            page.line("Additional settings.", y: 600)
        }
        return page
    }

    for (here, there) in [(true, true), (true, false), (false, true)] {
        let pages = [page("7", outer: here), page("8", outer: there), intact]
        let source = SourcePDF(data: SyntheticPDF.render(pages), permit: permit)
        let raw = try await source.page(at: 0)
        let neighbor = try await source.page(at: 1)
        if here { try #require(raw.lines.count == 3 && raw.lines[1].text == "7") }
        if there { try #require(neighbor.lines.count == 3 && neighbor.lines[1].text == "8") }
        let lines = raw.lines.filter { $0.text != label }
        try #require(lines.map(\.text) == pair)
        let reading = try await source.readingPage(at: 0)
        let blocks = reading.blocks.filter { $0.text != label }
        #expect(blocks.map(\.text) == pair)
        #expect(blocks.map(\.id.offset) == lines.map(\.range.location))
        #expect(reading.warning == .complexLayout && reading.hasCompleteText)
        #expect(reading.suppressedLines.contains(quote))
        #expect(try await source.resolve(saved) == .ambiguous([SourcePosition(page: 2, offset: 5)]))
    }

    let mismatch = [page("7", outer: true), page("9", outer: true)]
    let control = SourcePDF(data: SyntheticPDF.render(mismatch), permit: permit)
    let reading = try await control.readingPage(at: 0)
    #expect(reading.blocks.first?.text == quote && reading.warning == nil)
    let start = top ? label.utf16.count + 1 : 0
    #expect(try await control.resolve(saved) == .exact(SourcePosition(page: 0, offset: start + 5)))
}

@Test @MainActor
func aSecondRowCannotConfirmARunningHeaderOrANonPageNumber() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    var first = ProofPage()
    first.line("Valve settings", y: 740, size: 9)
    first.line("Disconnect pump", y: 68)
    first.line("+1", y: 48)
    var other = ProofPage()
    other.line("Maintenance", y: 768, size: 9)
    other.line("Valve settings", y: 740, size: 9)
    other.line("2", y: 48)
    other.line("Maintenance", y: 20, size: 9)
    let source = SourcePDF(data: SyntheticPDF.render([first, other]), permit: permit)
    let reading = try await source.readingPage(at: 0)
    #expect(reading.blocks.map(\.text) == ["Valve settings", "Disconnect pump +1"])
    #expect(reading.warning == nil && reading.hasCompleteText)
    #expect(reading.suppressedLines.isEmpty)
}
