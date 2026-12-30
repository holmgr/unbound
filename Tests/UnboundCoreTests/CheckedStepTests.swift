import Testing

@testable import UnboundCore
@testable import UnboundFixtures

private func checklistPage(_ first: String, _ next: String) -> ProofPage {
    var page = ProofPage()
    page.line(first, y: 750, size: 10)
    page.line(next, y: 682, size: 10)
    return page
}

@Test(arguments: ["[ ]", "[x]", "[X]"]) @MainActor
func checkingARepeatedFirstStepKeepsBothSearchHitsAndSourcePositions(marker: String) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let phrase = "Close the inlet valve."
    let first = "\(marker) \(phrase)"
    let following = ["[ ] Record the pressure.", "[ ] Check the seal."]
    let bytes = SyntheticPDF.render(following.map { checklistPage(first, $0) })
    let opening = try await owner.open(OpenPDF(data: bytes))
    let hit = try await owner.find(phrase)
    #expect(hit?.position == SourcePosition(page: 0, offset: 4))
    #expect(try await owner.find(phrase, after: hit)?.position == SourcePosition(page: 1, offset: 4))
    let second = try await owner.showPage(1)
    for (index, reading) in [opening, second].enumerated() {
        let page = reading.page
        #expect(reading.anchor == SourcePosition(page: index, offset: 0))
        #expect(page.blocks.map(\.text) == [first, following[index]])
        #expect(page.blocks.map(\.kind) == [.listItem, .listItem])
        #expect(page.blocks.map(\.id.offset) == [0, first.utf16.count + 1])
        #expect(page.suppressedLines.isEmpty && page.warning == nil && page.hasCompleteText)
    }
}

@Test(arguments: ["[x]Axis", "[XX] Appendix", "[a] Reference", "Axis [X] label"]) @MainActor
func bracketedLabelsStillBehaveAsOrdinaryTextAndRunningHeaders(label: String) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let first = checklistPage(label, "First paragraph.")
    let single = SourcePDF(data: SyntheticPDF.render([first]), permit: permit)
    let page = try await single.readingPage(at: 0)
    #expect(page.blocks.map(\.text) == [label, "First paragraph."])
    #expect(page.blocks.map(\.kind) == [.body, .body])
    let pages = [first, checklistPage(label, "Second paragraph.")]
    let repeated = SourcePDF(data: SyntheticPDF.render(pages), permit: permit)
    let reading = try await repeated.readingPage(at: 0)
    #expect(reading.blocks.map(\.text) == ["First paragraph."])
    #expect(reading.suppressedLines == [label] && reading.warning == nil && reading.hasCompleteText)
}
