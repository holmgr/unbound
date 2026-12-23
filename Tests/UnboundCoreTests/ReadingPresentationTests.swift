import Foundation
import Testing
import UnboundCore
import UnboundFixtures

@Test(.libraryFixture) @MainActor
func displayedLocalFileStaysBoundUntilReplacedOrClosed() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let file = space.root.appending(component: "Reading sample.pdf")
    let data = ReferenceManual.pdf(.original)
    try data.write(to: file)
    let owner = WindowSession(scope: .ordinary)
    let window = ReadingPresentation(session: owner)
    let files = LocalFiles()
    await #expect(throws: ReadingError.empty) { try await window.presentCurrent() }
    try await owner.openFile(file, using: files)
    try await window.presentCurrent()
    #expect(window.reading?.mode == .reader)
    #expect(window.fileName == "Reading sample.pdf")
    #expect(window.slice?.pages == 0..<4)
    #expect(window.focus?.position == window.reading?.anchor)
    #expect(!window.isExpanding)
    let current = try #require(window.reading)
    await #expect(throws: PDFReadError.invalid) { try await owner.open(OpenPDF(data: Data())) }
    #expect(window.reading?.revision == current.revision)
    #expect(try Data(contentsOf: file) == data)
    try await owner.open(OpenPDF(data: ReferenceManual.pdf(.inserted), mode: .original))
    #expect(window.reading == nil && window.slice == nil && window.focus == nil && window.fileName == nil)
    try await window.presentCurrent()
    #expect(window.reading?.mode == .original)
    #expect(window.slice == nil)
    owner.close()
    #expect(window.reading == nil && window.focus == nil)
}

@Test(.libraryFixture) @MainActor
func visiblePrivateStateClearsSynchronouslyOnLockAndCannotBeRebound() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let file = space.root.appending(component: UUID().uuidString + ".pdf")
    try ReferenceManual.pdf(.original, sentinel: UUID()).write(to: file)
    let privateSession = WindowSession(scope: .protected, authenticator: StorageOwner())
    let window = ReadingPresentation(session: privateSession)
    try await privateSession.unlock()
    try await privateSession.openFile(file, using: LocalFiles())
    try await window.presentCurrent()
    #expect(window.fileName == nil)
    #expect(window.slice != nil && window.reading != nil && window.focus != nil)
    privateSession.lock()
    #expect(window.reading == nil && window.slice == nil && window.focus == nil && window.fileName == nil)
    #expect(!window.isExpanding)
    await #expect(throws: ReadingError.locked) { try await window.presentCurrent() }
}

@Test @MainActor
func intentionalNavigationAndLiveScrollingUseDifferentFocusBehavior() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    let opened = try await owner.open(OpenPDF(data: ScaleManual.text()))
    try await display.presentCurrent()
    let initial = try #require(display.focus)
    let position = SourcePosition(page: 3, offset: 0)
    try await display.follow(position, from: initial)
    #expect(display.reading?.anchor == position)
    #expect(display.focus?.id == initial.id)
    #expect(display.slice?.pages == 0..<7)
    try await display.go(to: 170)
    #expect(display.reading?.anchor.page == 170)
    #expect(display.focus?.id != initial.id)
    #expect(display.slice?.pages == 167..<174)
    await #expect(throws: ReadingError.stale) { try await display.follow(position, from: initial) }
    #expect(try owner.perform(.read).anchor == display.reading?.anchor)
    await #expect(throws: PDFReadError.pageOutOfBounds) { try await display.go(to: 300) }
    #expect(display.reading?.revision == opened.revision)
    #expect(display.reading?.anchor.page == 170)
}

@Test @MainActor
func aPresentationRetainsTheExactPassageThroughStyleAndModeChanges() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    try await display.presentCurrent()
    let match = try #require(try await owner.find("Compare the two readings"))
    try await display.visit(match)
    #expect(display.focus?.selectionLength == match.utf16Count)
    #expect(display.focus?.position == match.position)
    let prior = try #require(display.focus)
    var style = ReaderStyle()
    style.pointSize = 25
    try display.setStyle(style)
    #expect(display.reading?.style == style)
    #expect(display.focus?.id == prior.id)
    try await display.setMode(.original)
    #expect(display.reading?.mode == .original)
    #expect(display.slice == nil)
    #expect(display.reading?.anchor == match.position)
    try await display.setMode(.reader)
    #expect(display.reading?.mode == .reader)
    #expect(display.slice?.pages == 0..<4)
    #expect(display.focus?.position == match.position)
    try await display.go(to: 2, mode: .original)
    #expect(display.reading?.anchor.page == 2 && display.reading?.mode == .original)
    owner.close()
    #expect(throws: ReadingError.closed) { try display.setStyle(style) }
    await #expect(throws: ReadingError.closed) { try await display.setMode(.reader) }
    await #expect(throws: ReadingError.closed) { try await display.follow(match.position, from: prior) }
}

@Test @MainActor
func cancelledAndOutdatedViewportChangesCannotAlterTheCommittedPage() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    let opened = try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    try await display.presentCurrent()
    let focus = try #require(display.focus)
    let withinPage = try #require(opened.page.blocks.last?.id)
    #expect(withinPage != opened.anchor)
    let cancelled = Task { @MainActor in
        withUnsafeCurrentTask { $0?.cancel() }
        try await display.follow(withinPage, from: focus)
    }
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    #expect(try owner.perform(.read).anchor == opened.anchor)
    #expect(display.reading?.anchor == opened.anchor)
    try await display.setMode(.original)
    let original = try #require(display.focus)
    await #expect(throws: ReadingError.stale) { try await display.follow(withinPage, from: focus) }
    try await display.follow(SourcePosition(page: 2, offset: 0), from: original)
    #expect(try owner.perform(.read).page.index == 2)
    #expect(display.reading?.anchor.page == 2)
    try await display.setMode(.reader)
    let latest = try #require(display.focus)
    await #expect(throws: ReadingError.invalidPosition) {
        try await display.follow(SourcePosition(page: 3, offset: Int.max), from: latest)
    }
    #expect(try owner.perform(.read).anchor.page == 2)
    #expect(display.reading?.anchor.page == 2)
}

@Test @MainActor
func cancellingPreparationAfterAnOpenCommitKeepsTheAuthorizedPageVisible() async throws {
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    try await owner.unlock()
    let page = try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    let interrupted = Task { @MainActor in
        withUnsafeCurrentTask { $0?.cancel() }
        try await display.presentCurrent()
    }
    await #expect(throws: CancellationError.self) { try await interrupted.value }
    #expect(display.reading?.revision == page.revision)
    #expect(!display.isExpanding)
    let active = display.slice
    let available = try #require(active)
    #expect(available.pages == 0..<1)
    #expect(try owner.read(available).text.contains("A Field Guide to Tides"))
    owner.lock()
    #expect(display.slice == nil)
    #expect(throws: ReadingError.locked) { try owner.read(available) }
}
