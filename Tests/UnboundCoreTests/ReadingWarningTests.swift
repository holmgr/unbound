import Foundation
import Testing
import UnboundCore
import UnboundFixtures

@MainActor
struct ReadingWarningTests {
    private func reading(
        _ session: WindowSession, request: OpenPDF = OpenPDF(data: ReferenceManual.pdf(.original)),
        finding phrase: String = "two readings"
    ) async throws -> ReadingPresentation {
        let display = ReadingPresentation(session: session)
        try await session.open(request)
        try await display.presentCurrent()
        let hit = try #require(try await session.find(phrase))
        try await display.visit(hit)
        return display
    }

    private func inspectGraphic(in display: ReadingPresentation) async throws -> SourcePosition {
        let origin = try #require(display.focus)
        try await display.inspectOriginal(on: 2, from: origin)
        let reading = try #require(display.reading)
        try #require(reading.mode == .original && reading.anchor.page == 2)
        return reading.anchor
    }

    @Test(arguments: ["the two readings", "painted scale"])
    func onlyAWarningReturnsToTheExactMatch(phrase: String) async throws {
        let owner = WindowSession(scope: .ordinary)
        defer { owner.close() }
        let display = try await reading(owner, finding: phrase)
        let start = try #require(display.focus)
        let diagram = try await inspectGraphic(in: display)
        #expect(display.focus?.selectionLength == 0)
        var style = ReaderStyle()
        style.pointSize = 23
        try display.setStyle(style)
        try await display.setMode(.reader)
        #expect(try owner.perform(.read).anchor == start.position)
        #expect(display.reading?.style == style && display.focus?.position == start.position)
        #expect(display.focus?.selectionLength == phrase.utf16.count)
        #expect(display.focus?.id != start.id)

        try await display.go(to: 2, mode: .original)
        try await display.setMode(.reader)
        #expect(display.reading?.anchor == diagram && display.focus?.selectionLength == 0)
    }

    @Test
    func aWarningUsesTheScrolledPositionAndSurvivesACancelledReturn() async throws {
        let owner = WindowSession(scope: .ordinary)
        defer { owner.close() }
        let display = try await reading(owner)
        let prior = try #require(display.focus)
        let line = try #require(try await owner.find("upward arrow")).position
        try await display.follow(line, from: prior)
        await #expect(throws: ReadingError.stale) { try await display.inspectOriginal(on: 1, from: prior) }
        let diagram = try await inspectGraphic(in: display)
        let original = try #require(display.focus)
        try await display.follow(diagram, from: original)
        await #expect(throws: ReadingError.stale) { try await display.follow(prior.position, from: prior) }
        await #expect(throws: PDFReadError.pageOutOfBounds) { try await display.go(to: 4) }
        let cancelled = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            try await display.setMode(.reader)
        }
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        #expect(display.reading?.mode == .original && display.reading?.anchor == diagram)
        #expect(try owner.perform(.read).anchor == diagram)
        try await display.setMode(.reader)
        #expect(display.reading?.anchor == line && display.focus?.selectionLength == 0)
        #expect(display.focus?.id != prior.id)
        await #expect(throws: ReadingError.stale) { try await display.follow(diagram, from: original) }
    }

    @Test(arguments: ["painted scale", "station log"])
    func movingInOriginalSupersedesTheWarningReturn(phrase: String) async throws {
        let owner = WindowSession(scope: .ordinary)
        defer { owner.close() }
        let display = try await reading(owner)
        _ = try await inspectGraphic(in: display)
        let original = try #require(display.focus)
        let destination = try #require(try await owner.find(phrase)).position
        try await display.follow(destination, from: original)
        try await display.setMode(.reader)
        #expect(display.reading?.anchor == destination && display.focus?.selectionLength == 0)
    }

    @Test
    func aCancelledOrStalePDFSelectionCannotReplaceThePassage() async throws {
        let owner = WindowSession(scope: .ordinary)
        defer { owner.close() }
        let display = try await reading(owner)
        let start = try #require(display.focus)
        let diagram = try await inspectGraphic(in: display)
        let original = try #require(display.focus)
        let choice = try #require(try await owner.find("painted scale"))
        let cancelled = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            _ = try display.selectInOriginal(choice.position, from: original)
        }
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        #expect(display.reading?.anchor == diagram && display.focus?.id == original.id)
        try await display.setMode(.reader)
        #expect(
            display.reading?.anchor == start.position
                && display.focus?.selectionLength == start.selectionLength)

        _ = try await inspectGraphic(in: display)
        let current = try #require(display.focus)
        let selected = try display.selectInOriginal(choice.position, from: current)
        #expect(throws: ReadingError.stale) {
            _ = try display.selectInOriginal(diagram, from: original)
        }
        await #expect(throws: ReadingError.stale) { try await display.follow(diagram, from: current) }
        #expect(display.focus?.id == selected.id && display.reading?.anchor == choice.position)
    }

    @Test
    func choosingTheSamePageOrAnotherFindHitReplacesTheWarningReturn() async throws {
        let owner = WindowSession(scope: .ordinary)
        defer { owner.close() }
        let display = try await reading(owner)
        let diagram = try await inspectGraphic(in: display)
        try await display.go(to: 2)
        try await display.setMode(.reader)
        #expect(display.reading?.anchor == diagram && display.focus?.selectionLength == 0)

        try await display.go(to: 1)
        _ = try await inspectGraphic(in: display)
        let next = try #require(try await owner.find("painted scale"))
        try await display.visit(next)
        try await display.setMode(.reader)
        #expect(display.reading?.anchor == next.position && display.focus?.selectionLength == next.utf16Count)
    }

    @Test
    func aWarningReturnIsLocalToOneOpeningAndClearedOnLock() async throws {
        let privateWindow = WindowSession(scope: .protected, authenticator: StorageOwner())
        let peer = WindowSession(scope: .ordinary)
        defer {
            privateWindow.close()
            peer.close()
        }
        let request = OpenPDF(data: ReferenceManual.pdf(.original))
        try await privateWindow.unlock()
        let display = try await reading(privateWindow, request: request)
        let other = try await reading(peer, request: request, finding: "station log")
        let beforeLock = try #require(display.focus)
        await #expect(throws: ReadingError.stale) { try await other.inspectOriginal(on: 2, from: beforeLock) }
        let diagram = try await inspectGraphic(in: display)
        let original = try #require(display.focus)
        let peerHit = try #require(other.focus)
        _ = try await inspectGraphic(in: other)

        privateWindow.lock()
        #expect(display.reading == nil && display.focus == nil && display.slice == nil)
        #expect(throws: ReadingError.locked) { _ = try display.selectInOriginal(diagram, from: original) }
        await #expect(throws: ReadingError.locked) { try await display.setMode(.reader) }
        try await privateWindow.unlock()
        try await privateWindow.open(
            OpenPDF(
                data: request.data, document: request.document, revision: request.revision,
                position: diagram, mode: .original))
        try await display.presentCurrent()
        #expect(throws: ReadingError.stale) { _ = try display.selectInOriginal(diagram, from: original) }
        try await display.setMode(.reader)
        #expect(display.reading?.anchor == diagram && display.focus?.selectionLength == 0)
        await #expect(throws: ReadingError.stale) {
            try await display.inspectOriginal(on: 2, from: beforeLock)
        }
        try await other.setMode(.reader)
        #expect(
            other.reading?.anchor == peerHit.position
                && other.focus?.selectionLength == peerHit.selectionLength)
    }

    @Test
    func replacingTheRevisionDropsTheWarningReturn() async throws {
        let owner = WindowSession(scope: .ordinary)
        defer { owner.close() }
        let display = try await reading(owner)
        let initial = try #require(display.reading)
        _ = try await inspectGraphic(in: display)
        let prior = try #require(display.focus)
        let replacement = try await owner.open(
            OpenPDF(data: ReferenceManual.pdf(.inserted), document: initial.document, mode: .original))
        try await display.presentCurrent()
        #expect(throws: ReadingError.stale) {
            _ = try display.selectInOriginal(replacement.anchor, from: prior)
        }
        try await display.setMode(.reader)
        #expect(display.reading?.revision == replacement.revision)
        #expect(display.reading?.anchor == replacement.anchor && display.focus?.selectionLength == 0)
    }

    @Test(.libraryFixture)
    func restoringASavedWindowKeepsTheDisplayedDiagramWithoutAWarningReturn() async throws {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let file = space.root.appending(component: "Book.pdf")
        try ReferenceManual.pdf(.original).write(to: file)
        let root = space.root.appending(component: "library")
        let store = LibraryStore(root: root, scope: .ordinary)
        let owner = WindowSession(scope: .ordinary)
        let first = ReadingPresentation(session: owner)
        let files = LocalFiles()
        try await owner.openFile(file, using: files)
        try await first.presentCurrent()
        let document = try await owner.rememberLocal(in: store, using: files)
        try first.progress.begin(in: store)
        let hit = try #require(try await owner.find("two readings"))
        try await first.visit(hit)
        let diagram = try await inspectGraphic(in: first)
        try #require(await first.progress.flush() == .saved)
        owner.close()

        let next = WindowSession(scope: .ordinary, id: owner.id)
        defer { next.close() }
        let restored = ReadingPresentation(session: next)
        let current = try await next.reopenLocal(
            document, from: LibraryStore(root: root, scope: .ordinary), using: LocalFiles(), restoring: true)
        try #require(current.mode == .original && current.anchor == diagram)
        try await restored.presentCurrent()
        try await restored.setMode(.reader)
        #expect(restored.reading?.anchor == diagram && restored.focus?.selectionLength == 0)
    }
}
