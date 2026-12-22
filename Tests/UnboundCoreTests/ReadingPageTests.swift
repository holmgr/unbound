import Foundation
import Testing
import UnboundCore
import UnboundFixtures

@Test @MainActor
func reflowPreservesMeaningfulFormattingAndMapsOffsetsToPDF() async throws {
    let owner = WindowSession(scope: .ordinary)
    let source = try SourcePDF(data: ReferenceManual.pdf(.original), permit: owner.permit())
    let opening = try await source.readingPage(at: 0)
    #expect(opening.warning == nil)
    #expect(opening.blocks.first?.text == "A Field Guide to Tides")
    #expect(opening.blocks.first?.kind == .title)
    #expect(opening.blocks.filter { $0.kind == .listItem }.count == 3)
    #expect(opening.blocks.last?.text == "3. Write down any changes in wind or weather.")
    #expect(opening.blocks.contains { $0.text.contains("a weather-worn gauge") })
    let reading = try await source.readingPage(at: 1)
    let section = try #require(reading.blocks.first { $0.text == "A second observation" })
    #expect(section.kind == .heading)
    let paragraph = try #require(reading.blocks.first { $0.text.hasPrefix("Wait until") })
    #expect(paragraph.text.contains("same mark and record the time"))
    let position = paragraph.position(atUTF16: 72)
    #expect(position == SourcePosition(page: 1, offset: 265))
    #expect(paragraph.offset(of: position) == 72)
    #expect(paragraph.offset(of: SourcePosition(page: 2, offset: 265)) == nil)
    let bold = try #require(reading.blocks.first { $0.text.hasPrefix("Compare") })
    #expect(bold.id == SourcePosition(page: 1, offset: 322))
    #expect(bold.fragments.first?.styles.first?.isBold == true)
    #expect(bold.fragments.first?.bounds.contains(CGPoint(x: 80, y: 446)) == true)
    #expect(reading.blocks.last?.fragments.first?.styles.first?.isItalic == true)
}

@Test @MainActor
func codeRetainsLineBreaksAndFallbackPointsToTheMixedPage() async throws {
    let owner = WindowSession(scope: .ordinary)
    let source = try SourcePDF(data: ReferenceManual.pdf(.original), permit: owner.permit())
    let mixed = try await source.readingPage(at: 2)
    #expect(mixed.index == 2)
    #expect(mixed.warning == .graphics)
    let notebook = try await source.readingPage(at: 3)
    let command = try #require(notebook.blocks.first { $0.kind == .code })
    #expect(command.text == "tide --station east\n    --time 08:15 --height 1.20")
    #expect(command.position(atUTF16: 24) == SourcePosition(page: 3, offset: 111))
    #expect(notebook.warning == nil)
}
