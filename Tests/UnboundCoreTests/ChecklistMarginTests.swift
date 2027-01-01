import Testing

@testable import UnboundCore
@testable import UnboundFixtures

@Test(arguments: ["(1)", "[ ]"]) @MainActor
func repeatedChecklistMarkersKeepTheFirstStepAndItsContext(marker: String) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let north = "\(marker) Open the north valve."
    let south = "\(marker) Open the south valve."
    let next = marker == "(1)" ? "(2)" : "[ ]"
    let instruction = "\(next) Record the pressure."
    func checklist(_ step: String, _ following: String) -> ProofPage {
        var page = ProofPage()
        page.line(step, y: 750, size: 10)
        page.line(following, y: 680, size: 10)
        return page
    }

    let old = SourcePDF(data: SyntheticPDF.render([checklist(north, instruction)]), permit: permit)
    let point = SourcePosition(page: 0, offset: north.utf16.count + 1)
    let saved = try await old.readingPage(at: 0).passage(at: point)
    try #require(saved.quote == instruction)
    let pages = [checklist(south, "\(next) Test the alarm."), checklist(south, instruction)]
    let update = SourcePDF(data: SyntheticPDF.render(pages), permit: permit)
    let reading = try await update.readingPage(at: 1)
    #expect(reading.blocks.map(\.text) == [south, instruction])
    #expect(reading.blocks.map(\.kind) == [.listItem, .listItem])
    #expect(reading.blocks.map(\.id.offset) == [0, south.utf16.count + 1])
    #expect(reading.suppressedLines.isEmpty && reading.warning == nil && reading.hasCompleteText)
    #expect(try await update.resolve(saved) == .missing(section: nil))
}
