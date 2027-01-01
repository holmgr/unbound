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

extension LibraryPositionTests {
    @Test(.libraryFixture)
    func relaunchUsesOnlyTheAuthorizedWindowAndExactRevision() async throws {
        let original = WindowSession(scope: .ordinary)
        let pdf = OpenPDF(data: ReferenceManual.pdf(.original))
        try await original.open(pdf)
        try await original.showPage(1, at: ImportedManual.passageA)
        try original.perform(.mode(.original))
        let edit = try original.libraryProgress(.focusedNavigation, for: original.libraryOpening())
        let handle = original.libraryWindowHandle
        original.close()

        let window = try #require(WindowSession.libraryWindowID(from: handle))
        let reader = WindowSession(scope: .ordinary, id: window)
        defer { reader.close() }
        for invalid in [window.uuidString, "library-v2/\(window)", handle + "/extra", "library-v1/\(UUID())"]
        {
            await #expect(throws: ReadingError.stale) {
                try await reader.restoreLibraryWindow(invalid) { _, _ in
                    Issue.record("Unexpected lookup")
                    throw StorageFailure.notFound
                }
            }
        }
        func resolve(_ id: UUID, _ permit: SessionPermit, revision: UUID, document: UUID? = nil)
            -> LibraryRestoration
        {
            LibraryRestoration(
                context: RevisionContext(
                    permit: permit, window: id, document: document ?? edit.document, displayed: revision),
                position: (original.scope, edit.window, edit.document, edit.record), bytes: pdf.data)
        }
        await #expect(throws: ReadingError.stale) {
            try await reader.restoreLibraryWindow(handle) { id, grant in
                resolve(id, grant, revision: UUID())
            }
        }
        await #expect(throws: ReadingError.stale) {
            try await reader.restoreLibraryWindow(handle) { id, _ in
                resolve(id, edit.permit, revision: pdf.revision)
            }
        }
        await #expect(throws: ReadingError.stale) {
            try await reader.restoreLibraryWindow(handle) { id, grant in
                resolve(id, grant, revision: pdf.revision, document: UUID())
            }
        }
        let reading = try await reader.restoreLibraryWindow(handle) { id, grant in
            resolve(id, grant, revision: pdf.revision)
        }
        #expect(reading.document == pdf.document && reading.revision == pdf.revision)
        #expect(reading.anchor == ImportedManual.passageA && reading.mode == .original)
    }

    @Test(.libraryFixture)
    func privateRestorationNeverLooksUpWhileLockedOrPublishesAfterRelock() async throws {
        let reader = WindowSession(scope: .protected, authenticator: StorageOwner())
        defer { reader.close() }
        let handle = reader.libraryWindowHandle
        await #expect(throws: ReadingError.locked) {
            try await reader.restoreLibraryWindow(handle) { _, _ in
                Issue.record("Locked lookup")
                throw StorageFailure.notFound
            }
        }
        try await reader.unlock()
        let pdf = OpenPDF(data: ReferenceManual.pdf(.original))
        try await reader.open(pdf)
        let edit = try reader.libraryProgress(.focusedNavigation, for: reader.libraryOpening())
        try await reader.returnToLibrary(reader.libraryOpening()) { _ in }
        await #expect(throws: ReadingError.stale) {
            try await reader.restoreLibraryWindow(handle) { id, grant in
                reader.lock()
                try await reader.unlock()
                return LibraryRestoration(
                    context: RevisionContext(
                        permit: grant, window: id, document: pdf.document, displayed: pdf.revision),
                    position: (reader.scope, edit.window, edit.document, edit.record), bytes: pdf.data)
            }
        }
        #expect(reader.installedOpening == nil)
    }
}

extension LibraryPositionTests {
    @Test(.libraryFixture)
    func delayedJumpKeepsItsInputOrderAcrossWindows() async throws {
        let first = WindowSession(scope: .ordinary)
        let second = WindowSession(scope: .ordinary)
        defer {
            first.close()
            second.close()
        }
        let pdf = OpenPDF(data: ReferenceManual.pdf(.original))
        try await first.open(pdf)
        try await second.open(pdf)
        let opening = try first.libraryOpening()
        let input = InputOrder(.focusedNavigation, revision: pdf.revision)
        let latest = try await second.showPage(3)
        var history = ReadingHistory()
        history.record(
            try second.libraryProgress(.focusedNavigation, for: second.libraryOpening()), allowText: true)
        let earlier = try await first.showPage(1)
        let delayed = try first.libraryProgress(.focusedNavigation, for: opening, order: input)
        #expect(delayed.record.order.focusedOrder == input.focusedOrder)
        history.record(delayed, allowText: true)
        #expect(history.focused[pdf.revision]?.passage.position == latest.anchor)
        #expect(history.windows[first.id]?.passage.position == earlier.anchor)
        #expect(history.windows[second.id]?.passage.position == latest.anchor)
    }
}

extension LibraryPositionTests {
    @Test(.libraryFixture)
    func lateRestorationCannotCancelAnExplicitOpen() async throws {
        let session = WindowSession(scope: .ordinary)
        defer { session.close() }
        let ticket = try session.beginOpen()
        await #expect(throws: ReadingError.stale) {
            try await session.restoreLibraryWindow(session.libraryWindowHandle) { _, _ in
                Issue.record("Looked up a stale restoration")
                throw StorageFailure.notFound
            }
        }
        let pdf = OpenPDF(data: ReferenceManual.pdf(.original))
        let reading = try await session.open(pdf, ticket: ticket)
        #expect(reading.document == pdf.document)
    }
}
