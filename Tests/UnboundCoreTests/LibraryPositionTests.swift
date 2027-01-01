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

extension LibraryPositionTests {
    @Test(.libraryFixture)
    func returnWaitsForSaveAndClearsOnlyTheCurrentOpening() async throws {
        let session = WindowSession(scope: .ordinary)
        defer { session.close() }
        let request = OpenPDF(data: ReferenceManual.pdf(.original))
        try await session.open(request)
        let opening = try session.libraryOpening()
        let display = ReadingPresentation(session: session)
        try await display.presentCurrent()
        let contents = WindowContents(display: display)
        try await contents.show().value
        try contents.edit("3")
        await #expect(throws: StorageFailure.corrupt) {
            try await session.returnToLibrary(opening) { _ in throw StorageFailure.corrupt }
        }
        #expect(contents.input == "3" && display.reading != nil)
        await #expect(throws: ReadingError.stale) {
            try await session.returnToLibrary(opening) { _ in
                try await session.showPage(2)
            }
        }
        #expect(try session.perform(.inspect).anchor.page == 2)
        await #expect(throws: CancellationError.self) {
            try await session.returnToLibrary(opening) { _ in throw CancellationError() }
        }
        #expect(session.installedOpening != nil)
        try await session.returnToLibrary(opening) { edit in
            #expect(edit.document == request.document && edit.record.revision == request.revision)
            #expect(edit.record.passage.position.page == 2 && edit.intent == .restoreWindow)
            #expect(edit.file == nil)
        }
        #expect(contents.input.isEmpty && !contents.isPresented && display.reading == nil)
        #expect(throws: ReadingError.empty) { try session.perform(.inspect) }
        try await session.open(request)
        await #expect(throws: ReadingError.stale) {
            try await session.returnToLibrary(opening) { _ in Issue.record("Saved a different opening") }
        }
        #expect(session.installedOpening != nil)
    }

    @Test(.libraryFixture)
    func lockDuringReturnRetiresTheGrantAndDisplay() async throws {
        let reader = WindowSession(scope: .protected, authenticator: StorageOwner())
        defer { reader.close() }
        try await reader.unlock()
        let request = OpenPDF(data: ReferenceManual.pdf(.original))
        try await reader.open(request)
        let opening = try reader.libraryOpening()
        let display = ReadingPresentation(session: reader)
        try await display.presentCurrent()
        await #expect(throws: ReadingError.locked) {
            try await reader.returnToLibrary(opening) { edit in
                reader.lock()
                #expect(throws: ReadingError.stale) { try edit.permit.check() }
            }
        }
        #expect(display.reading == nil && reader.installedOpening == nil)
        try await reader.unlock()
        try await reader.open(request)
        #expect(throws: ReadingError.stale) {
            try reader.libraryProgress(.focusedNavigation, for: opening)
        }
    }
}
