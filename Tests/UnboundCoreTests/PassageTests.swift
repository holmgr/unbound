import Foundation
import Testing
import UnboundCore
import UnboundFixtures

@Test @MainActor
func preserveOffsetsAndRequireUniqueContextAcrossPairedRevisions() async throws {
    let owner = WindowSession(scope: .ordinary)
    let grant = try owner.permit()
    func source(_ revision: ReferenceManual) -> SourcePDF {
        SourcePDF(data: ReferenceManual.pdf(revision), permit: grant)
    }
    let page = try await source(.original).readingPage(at: 1)
    let position = SourcePosition(page: 1, offset: 334)
    let passage = try page.passage(at: position)
    #expect(passage.position == position)
    #expect(passage.block == SourcePosition(page: 1, offset: 322))
    #expect(passage.quote == "Compare the two readings before you leave.")
    #expect(passage.section == "A second observation")
    #expect(passage.bounds?.contains(CGPoint(x: 80, y: 446)) == true)
    #expect(try JSONDecoder().decode(Passage.self, from: JSONEncoder().encode(passage)) == passage)
    let next = SourcePosition(page: 2, offset: 334)
    #expect(try await source(.original).resolve(passage) == .exact(position))
    #expect(try await source(.inserted).resolve(passage) == .exact(next))
    #expect(try await source(.duplicated).resolve(passage) == .ambiguous([position, next]))
    #expect(try await source(.deleted).resolve(passage) == .missing(section: nil))
    #expect(throws: ReadingError.invalidPosition) {
        try page.passage(at: SourcePosition(page: 3, offset: 334))
    }
    owner.close()
    await #expect(throws: ReadingError.stale) { try await source(.original).resolve(passage) }
}

@Test @MainActor
func opaqueCoordinatesNeverSilentlyAttachToTextInAnotherRevision() async throws {
    let owner = WindowSession(scope: .ordinary)
    let grant = try owner.permit()
    let source = SourcePDF(data: ReferenceManual.pdf(.original), permit: grant)
    let page = try await source.readingPage(at: 1)
    let original = try page.passage(at: SourcePosition(page: 1, offset: 322))
    let safe = original.coordinatesOnly()
    #expect(safe.quote == nil && safe.section == nil)
    #expect(safe.position == original.position)
    #expect(safe.bounds == original.bounds)
    let data = try JSONEncoder().encode(safe)
    for word in ["water", "second", "Compare", "mark", "readings"] {
        #expect(data.range(of: Data(word.utf8)) == nil)
    }
    #expect(try await source.resolve(safe) == .missing(section: nil))
    let cancelled = Task { @MainActor in try await source.resolve(original) }
    cancelled.cancel()
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    owner.close()
}
