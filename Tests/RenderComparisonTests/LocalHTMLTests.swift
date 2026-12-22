import Foundation
import Testing
import UnboundCore
import UnboundFixtures

@testable import RenderComparison

@Test func generatedTextCannotBecomeMarkupOrRequestExternalResources() {
    let injection = #"<img src="https://invalid.invalid/x"><script>alert('a & b')</script>"#
    let escaped = LocalHTML.escape(injection)
    #expect(!escaped.contains("<"))
    #expect(!escaped.contains(">"))
    #expect(!escaped.contains("\""))
    #expect(escaped.contains("&amp;"))
    #expect(escaped.contains("&lt;img"))
    #expect(escaped.contains("&lt;/script&gt;"))
}

@Test @MainActor
func localDocumentRetainsStructureAndDeniesRevokedInput() async throws {
    let owner = WindowSession(scope: .ordinary)
    let grant = try owner.permit()
    let source = SourcePDF(data: ReferenceManual.pdf(.original), permit: grant)
    var pages: [ReadingPage] = []
    for page in 0..<4 { pages.append(try await source.readingPage(at: page)) }
    let flow = ReadingFlow(pages: pages)
    let style = ReaderStyle()
    let dark = style.palette.colors(system: .dark, increasedContrast: false)
    let html = try LocalHTML.render(flow, style: style, colors: dark, permit: grant)
    #expect(html.contains("default-src 'none'"))
    #expect(html.contains("base-uri 'none'"))
    #expect(html.contains("script-src 'none'"))
    #expect(html.contains("<h1"))
    #expect(html.contains("<strong>Compare the two readings"))
    #expect(html.contains("<em>A single observation"))
    #expect(html.contains("tide --station east\n    --time"))
    #expect(html.contains("#original-2"))
    #expect(!html.contains("<script"))
    owner.close()
    #expect(throws: ReadingError.stale) {
        try LocalHTML.render(flow, style: style, colors: dark, permit: grant)
    }
}
