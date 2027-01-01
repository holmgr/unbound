import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

extension ImportedManual {
    static let passageA = SourcePosition(page: 1, offset: 334)
    static let passageB = SourcePosition(page: 2, offset: 334)

    /// Seed the existing reader in a disposable profile for comparison before cutover.
    @MainActor
    static func deferInsertedChapter(in store: LibraryStore, dates: TestDates, reader: WindowSession)
        async throws -> (document: UUID, original: UUID, candidate: UUID)
    {
        let permit = try reader.permit()
        let item = try await store.saveTestManual(
            .original, response: dates.response("public"), permit: permit
        ).item
        try await reader.openSaved(item.id, from: store)
        try await reader.showPage(passageA.page, at: passageA)
        try await store.save(reader.captureProgress(.focusedNavigation))
        _ = try await store.refreshManual(
            item.id, .inserted, response: dates.response("public"), permit: permit)
        let offer = try #require(try await reader.revisionChoices(in: store).first)
        try await reader.later(offer, in: store)
        return (item.id, item.revision, offer.id)
    }
}

extension ImportedManualTests {
    @Test(.libraryFixture) @MainActor
    func deferredChapterSurvivesReopenAndOnlyTheConsentingReaderMoves() async throws {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let dates = TestDates()
        let initial = WindowSession(scope: .ordinary)
        let pair = try await ImportedManual.deferInsertedChapter(
            in: LibraryStore(root: space.root, scope: .ordinary, now: { dates.now }),
            dates: dates, reader: initial)
        initial.close()

        let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
        let reader = WindowSession(scope: .ordinary, id: initial.id)
        let peer = WindowSession(scope: .ordinary)
        let fresh = WindowSession(scope: .ordinary)
        defer {
            reader.close()
            peer.close()
            fresh.close()
        }
        let restored = try await reader.openSaved(pair.document, from: store, restoring: true)
        #expect(restored.revision == pair.original && restored.anchor == ImportedManual.passageA)
        try await peer.openSaved(pair.document, from: store)
        try await peer.showPage(3)
        let before = try peer.perform(.inspect)
        let review = try #require(try await reader.revisionChoices(in: store).first)
        #expect(review.id == pair.candidate && review.isDeferred)
        await #expect(throws: ReadingError.stale) { try await peer.activate(review, in: store) }
        #expect(try await reader.activate(review, in: store) == .displayed(pair.candidate))
        #expect(try reader.perform(.inspect).anchor == ImportedManual.passageB)
        let after = try peer.perform(.inspect)
        #expect(after.revision == pair.original && after.anchor == before.anchor)
        #expect(try await fresh.openSaved(pair.document, from: store).revision == pair.candidate)
        let prior = try #require(try await reader.revisionChoices(in: store).first { $0.id == pair.original })
        let result = try await reader.activate(prior, in: store, resolution: .previousPosition)
        #expect(result == .displayed(pair.original))
        #expect(try reader.perform(.inspect).anchor == ImportedManual.passageA)
        #expect(try fresh.perform(.inspect).revision == pair.candidate)
        #expect(try await store.item(pair.document, permit: reader.permit()).revision == pair.original)
    }
}
