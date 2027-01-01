import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test @MainActor
func passageHistoryRestoresExactOffsetsInTheActiveModeAndBranchesOnlyOnSuccess() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    try await display.presentCurrent()
    let middle = try #require(try await owner.find("the two readings")).position
    try await display.follow(middle, from: #require(display.focus))
    let chapter = try #require(
        try await owner.contents().chapters.first { $0.title == "A second observation" })
    try #require(chapter.page == middle.page)
    #expect(!display.canNavigate(.back))
    try await display.visit(chapter)
    let heading = try #require(display.reading?.anchor)
    try #require(heading != middle)
    var style = ReaderStyle()
    style.pointSize = 25
    try display.setStyle(style)
    try await display.navigate(.back)
    #expect(display.focus?.position == middle && display.reading?.style == style)
    #expect(!display.canNavigate(.back) && display.canNavigate(.forward))
    try await display.setMode(.original)
    try await display.navigate(.forward)
    #expect(display.focus?.position == heading && display.reading?.mode == .original)
    try await display.navigate(.back)
    await #expect(throws: PDFReadError.pageOutOfBounds) { try await display.go(to: 99) }
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        try await display.navigate(.forward)
    }
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    #expect(display.canNavigate(.forward) && !display.canNavigate(.back))
    try await display.go(to: 3)
    #expect(!display.canNavigate(.forward))
    try await display.navigate(.back)
    #expect(display.reading?.anchor == middle && display.reading?.mode == .original)
    #expect(!display.canNavigate(.back))
}

@Test @MainActor
func passageHistoryGroupsSuccessiveFindMatchesUntilDismissal() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    let find = WindowFind(display: display)
    let opened = try await owner.open(OpenPDF(data: ReferenceManual.pdf(.duplicated)))
    try await display.presentCurrent()
    try find.begin()
    try find.edit("no such phrase")
    try await find.search().value
    #expect(!display.canNavigate(.back))
    try find.edit("the two readings")
    try await find.search().value
    try #require(display.reading?.anchor.page == 1)
    try find.begin()
    try await find.search().value
    let final = try #require(display.reading?.anchor)
    try #require(final.page == 2)
    find.dismiss()
    try find.begin()
    try find.edit("station log")
    try await find.search().value
    try #require(display.reading?.anchor != final)
    try await display.navigate(.back)
    #expect(display.reading?.anchor == final)
    try await display.navigate(.back)
    #expect(display.reading?.anchor == opened.anchor && !display.canNavigate(.back))
    try await display.navigate(.forward)
    #expect(display.reading?.anchor == final)
}

@Test @MainActor
func passageHistoryIsLocalToOneOpeningAndClearedOnRevocation() async throws {
    let first = WindowSession(scope: .protected, authenticator: StorageOwner())
    let second = WindowSession(scope: .ordinary)
    defer {
        first.close()
        second.close()
    }
    let display = ReadingPresentation(session: first)
    let other = ReadingPresentation(session: second)
    let request = OpenPDF(data: ReferenceManual.pdf(.original))
    try await first.unlock()
    try await second.open(request)
    try await other.presentCurrent()
    for replacement in [request, OpenPDF(data: ReferenceManual.pdf(.inserted), document: request.document)] {
        try await first.open(request)
        try await display.presentCurrent()
        try await display.go(to: 2)
        #expect(display.canNavigate(.back) && !other.canNavigate(.back))
        try await first.open(replacement)
        try await display.presentCurrent()
        #expect(!display.canNavigate(.back) && !display.canNavigate(.forward))
    }
    try await display.go(to: 1)
    first.lock()
    #expect(!display.canNavigate(.back))
    await #expect(throws: ReadingError.locked) { try await display.navigate(.back) }
    try await first.unlock()
    try await first.open(request)
    try await display.presentCurrent()
    #expect(!display.canNavigate(.back))
    try await other.go(to: 1)
    second.close()
    #expect(!other.canNavigate(.back))
}

@Test(.libraryFixture) @MainActor
func passageHistoryOnlyPromotesFocusedReturns() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let file = space.root.appending(component: "History.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let store = LibraryStore(root: space.root.appending(component: "library"), scope: .ordinary)
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    let files = LocalFiles()
    let opened = try await owner.openFile(file, using: files)
    try await display.presentCurrent()
    let document = try await owner.rememberLocal(in: store, using: files)
    try display.progress.begin(in: store)
    display.isFocused = { true }
    try await display.go(to: 2)
    let destination = try #require(display.reading?.anchor)
    try await display.navigate(.back)
    display.isFocused = { false }
    try await display.navigate(.forward)
    try #require(await display.progress.flush() == .saved)
    let saved = try await store.localFile(document, permit: owner.permit())
    #expect(saved.history.focused[opened.revision]?.passage.position == opened.anchor)
    #expect(saved.history.windows[owner.id]?.passage.position == destination)
}

@Test @MainActor
func passageHistoryRejectsAnInFlightReturnAfterLock() async throws {
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    try await owner.unlock()
    let request = OpenPDF(data: ReferenceManual.pdf(.original))
    try await owner.open(request)
    try await display.presentCurrent()
    try await display.go(to: 2)
    let ticket = owner.navigation
    let pending: Task<Void, Error>
    do {
        SourcePDF.workQueue.suspend()
        defer { SourcePDF.workQueue.resume() }
        pending = Task { try await display.navigate(.back) }
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while owner.navigation == ticket {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }
        owner.lock()
    }
    do {
        try await pending.value
        Issue.record("A revoked return committed")
    } catch {}
    try await owner.unlock()
    try await owner.open(request)
    try await display.presentCurrent()
    #expect(!display.canNavigate(.back) && !display.canNavigate(.forward))
}

@Test
func passageHistoryEvictsTheOldestPositionsAndSkipsTheCurrentPassage() {
    var history = PassageHistory()
    for page in 0..<120 {
        history.record(
            from: .init(SourcePosition(page: page, offset: 10)),
            to: .init(SourcePosition(page: page + 1, offset: 10)))
    }
    var cursor = SourcePosition(page: 119, offset: 10)
    for page in (20...118).reversed() {
        let target = SourcePosition(page: page, offset: 10)
        #expect(history.destination(.back, from: .init(cursor))?.position == target)
        #expect(history.traverse(.back, from: .init(cursor))?.position == target)
        cursor = target
    }
    #expect(history.destination(.back, from: .init(cursor)) == nil)
}
