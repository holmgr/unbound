import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@MainActor
struct LibraryPositionTests {
    @Test(.libraryFixture)
    func lateReturnPreservesEachWindowAndTheLastFocusedPassage() async throws {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let dates = TestDates()
        let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
        let first = WindowSession(scope: .ordinary)
        let second = WindowSession(scope: .ordinary)
        let pair = try await ImportedManual.deferInsertedChapter(in: store, dates: dates, reader: first)
        let late = try first.captureProgress(.restoreWindow)
        try await second.openSaved(pair.document, from: store)
        let moved = try await second.showPage(3)
        try await store.save(second.captureProgress(.focusedNavigation))
        try await store.save(late)
        first.close()
        second.close()

        let reopened = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
        for (window, expected) in [
            (first.id, ImportedManual.passageA), (second.id, moved.anchor),
            (UUID(), moved.anchor),
        ] {
            let session = WindowSession(scope: .ordinary, id: window)
            defer { session.close() }
            let reading = try await session.openSaved(pair.document, from: reopened, restoring: true)
            #expect(reading.revision == pair.original)
            #expect(reading.anchor == expected)
        }
    }
}
