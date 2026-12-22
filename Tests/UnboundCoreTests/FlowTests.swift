import Foundation
import Testing
import UnboundCore

@testable import UnboundFixtures

@Test @MainActor
func assembledReadingTextMapsEveryPassageAndOriginalLinkAcrossPageBoundaries() async throws {
    let owner = WindowSession(scope: .ordinary)
    let source = try SourcePDF(data: ReferenceManual.pdf(.original), permit: owner.permit())
    var pages: [ReadingPage] = []
    for index in 0..<4 { pages.append(try await source.readingPage(at: index)) }
    let flow = ReadingFlow(pages: pages)
    let string = flow.text as NSString
    let passage = string.range(of: "Compare the two readings")
    #expect(passage.location != NSNotFound)
    let reference = SourcePosition(page: 1, offset: 322)
    #expect(flow.position(at: passage.location) == reference)
    #expect(flow.offset(for: reference) == passage.location)
    #expect(flow.position(at: -1) == nil)
    #expect(flow.position(at: string.length + 1) == nil)
    let links = flow.items.filter { $0.warning != nil }
    #expect(links.count == 1)
    let link = try #require(links.first)
    #expect(link.page == 2)
    #expect(string.substring(with: link.range).contains("Original"))
    #expect(flow.position(at: link.range.location)?.page == 2)
    #expect(flow.offset(for: SourcePosition(page: 8, offset: 0)) == nil)
    for page in pages {
        for block in page.blocks {
            for span in block.fragments {
                let position = SourcePosition(page: page.index, offset: span.sourceRange.location)
                let offset = try #require(flow.offset(for: position))
                #expect(flow.position(at: offset) == position)
            }
        }
    }
}

@Test @MainActor
func firstCharacterOnAMixedPageResolvesToTheTextInsteadOfItsOriginalLink() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    var page = ProofPage()
    page.line("Chapter One", y: 680, size: 23, face: .heading)
    page.content += "q 0.2 0.5 0.7 rg 72 350 420 100 re f Q\n"
    let reading = try await owner.open(OpenPDF(data: SyntheticPDF.render([page])))
    let flow = ReadingFlow(pages: [reading.page])
    let start = SourcePosition(page: 0, offset: 0)
    #expect(reading.page.warning == .graphics)
    #expect(reading.page.blocks.first?.id == start)
    let offset = try #require(flow.offset(for: start))
    #expect(offset == (flow.text as NSString).range(of: "Chapter One").location)
    #expect(flow.position(at: offset) == start)
    #expect(flow.items.first?.warning == .graphics)
    #expect(flow.position(at: 0)?.page == 0)
}
