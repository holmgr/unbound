import Foundation
import Testing
import UnboundCore
import UnboundFixtures

@Test @MainActor
func scoringRejectsOmissionsReorderingAndBadSourceLinksIndependently() async throws {
    let source = ReferenceManual.pdf(.original)
    let header = Mark("A Field Guide to Tides", 674, kind: .title)
    let step = Mark("1. Find the same mark", 321, kind: .listItem)
    let chapter = Mark("Reading the water", 674)
    let caption = Mark("Figure 1. The harbor gauge", 276)
    let notebook = Mark("tide --station east\n    --time 08:15 --height 1.20", 550, kind: .code)
    func issues(_ first: PageProof, _ third: PageProof) async throws -> Set<QualityIssue> {
        let pages: [PageProof] = [first, .text([chapter]), third, .text([notebook])]
        return try await DocumentProof("controls", source, pages).evaluate().issues
    }
    let complete = PageProof.text([header, step])
    let diagram = PageProof.gap(.graphics, [caption])
    #expect(try await issues(complete, diagram).isEmpty)
    #expect(try await issues(.text([step, header]), diagram).contains(.passage))
    #expect(try await issues(.text([Mark("unwritten", 674)]), diagram).contains(.passage))
    #expect(try await issues(.text([Mark("A Field Guide to Tides", 312)]), diagram).contains(.source))
    #expect(
        try await issues(.text([Mark("A Field Guide to Tides", 674, kind: .code)]), diagram).contains(
            .structure))
    #expect(try await issues(.gap(.noText, []), diagram).contains(.unmarkedGap))
    #expect(try await issues(complete, .text([caption])).contains(.unexpectedFallback))
    #expect(try await issues(complete, .gap(.noText, [caption])).contains(.wrongWarning))
    let incomplete = DocumentProof("missing", source, [complete])
    #expect(try await incomplete.evaluate().issues.contains(.pageCount))
    let misread = DocumentProof(
        "short", source, [complete, .text([chapter]), diagram, .text([notebook])], text: "One word")
    #expect(try await misread.evaluate().issues.contains(.wordAccuracy))
}
