import AppKit
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@Test @MainActor
func nativeTypographyPreservesSourceAndSemanticCuesInBothAppearances() async throws {
    let owner = WindowSession(scope: .ordinary)
    let grant = try owner.permit()
    let source = SourcePDF(data: ReferenceManual.pdf(.original), permit: grant)
    var pages: [ReadingPage] = []
    for index in 0..<4 { pages.append(try await source.readingPage(at: index)) }
    let flow = ReadingFlow(pages: pages)
    for scheme in [Scheme.light, .dark] {
        let style = ReaderStyle()
        let colors = style.palette.colors(system: scheme, increasedContrast: false)
        let text = try NativeTypesetter.render(flow, style: style, colors: colors, permit: grant)
        #expect(text.string == flow.text)
        let ns = text.string as NSString
        func font(_ value: String) throws -> NSFont {
            let at = ns.range(of: value).location
            return try #require(text.attribute(.font, at: at, effectiveRange: nil) as? NSFont)
        }
        let body = try font("At dawn")
        #expect(body.pointSize == 19)
        #expect(try font("Reading the water").pointSize > body.pointSize)
        #expect(try font("Compare the two readings").fontDescriptor.symbolicTraits.contains(.bold))
        #expect(try font("A single observation").fontDescriptor.symbolicTraits.contains(.italic))
        #expect(try font("tide --station east").fontDescriptor.symbolicTraits.contains(.monoSpace))
        let paragraph = try #require(
            text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        #expect(paragraph.headerLevel == 1)
        let link = try #require(flow.items.first(where: { $0.warning == .graphics }))
        let target = text.attribute(.link, at: link.range.location, effectiveRange: nil)
        #expect(target as? Int == 2)
        let fg = try #require(text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)
        let ink = try #require(fg.usingColorSpace(.sRGB))
        #expect((ink.brightnessComponent > 0.6) == (scheme == .dark))
    }
    owner.close()
    #expect(throws: ReadingError.stale) {
        try NativeTypesetter.render(
            flow, style: ReaderStyle(),
            colors: ReaderStyle.Palette.light.colors(system: .light, increasedContrast: false),
            permit: grant)
    }
}
