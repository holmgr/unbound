import Foundation
import PDFKit
import Testing
import UnboundFixtures

@Test func revisionFixturesHaveKnownTextPositionsAndDistinctChanges() throws {
    let a = ReferenceManual.pdf(.original)
    #expect(a == ReferenceManual.pdf(.original))
    for (revision, count, anchors) in [
        (ReferenceManual.original, 4, [1]),
        (.inserted, 5, [2]),
        (.duplicated, 5, [1, 2]),
        (.deleted, 3, []),
    ] {
        let pdf = try #require(PDFDocument(data: ReferenceManual.pdf(revision)))
        #expect(pdf.pageCount == count)
        let occurrences = (0..<pdf.pageCount).filter {
            pdf.page(at: $0)?.string?.contains("Compare the two readings before you leave.") == true
        }
        #expect(occurrences == anchors)
        let mixed = try #require(pdf.page(at: count - 2))
        #expect(mixed.string?.contains("Figure 1. The harbor gauge") == true)
        #expect(pdf.page(at: count - 1)?.string?.contains("tide --station east") == true)
        for index in occurrences {
            let page = try #require(pdf.page(at: index))
            let matches = pdf.findString("Compare the two readings", withOptions: [])
            let selection = try #require(matches.first { $0.pages.first === page })
            let bounds = selection.bounds(for: page)
            #expect((66...78).contains(bounds.minX))
            #expect((420...470).contains(bounds.minY))
        }
    }
}

@Test func protectedFixtureContainsTheEphemeralMarkerOnlyInTheDesignatedVariant() throws {
    let marker = UUID()
    let bytes = ReferenceManual.pdf(.original, sentinel: marker)
    let protected = PDFDocument(data: bytes)
    let ordinary = PDFDocument(data: ReferenceManual.pdf(.original))
    let found = protected?.string?.contains(marker.uuidString) == true
    let isolated = ordinary?.string?.contains(marker.uuidString) == false
    #expect(found && isolated)
}
