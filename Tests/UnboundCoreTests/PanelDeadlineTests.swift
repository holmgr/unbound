import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@MainActor private struct PanelWindow {
    let clock = FixtureWindowClock()
    let session: WindowSession
    let protection: WindowProtection?
    let display: ReadingPresentation

    init(_ scope: Protection, owner: StorageOwner = StorageOwner()) async throws {
        session = WindowSession(scope: scope, authenticator: owner)
        display = ReadingPresentation(session: session)
        if scope == .protected {
            let controller = WindowProtection(session: session, clock: clock, visible: { true }, cover: {})
            let policy = try #require(controller)
            protection = policy
            await policy.unlock()?.value
        } else {
            protection = nil
        }
    }

    func openManual() async throws {
        try await session.open(OpenPDF(data: ReferenceManual.pdf(.original)))
        try await display.presentCurrent()
    }

    func openSaved(_ library: HistoryLibrary) async throws {
        try await session.openSaved(library.first.id, from: library.store)
        try await display.presentCurrent()
    }

    // Keep the main actor through both reads, including when a worker is queued.
    func reachDeadline(visible: () -> Bool) throws -> WindowProtection? {
        clock.advance(.seconds(299), deliver: false)
        try #require(visible())
        clock.advance(.seconds(1), deliver: false)
        if protection == nil { #expect(visible()) }
        return protection
    }
}

@Test(arguments: [Protection.protected, .ordinary], [ReadingMode.reader, .original]) @MainActor
func readingPresentationWithholdsTheViewportBeforeTheIdleAlarm(scope: Protection, mode: ReadingMode)
    async throws
{
    let window = try await PanelWindow(scope)
    defer { window.session.close() }
    let display = window.display
    try await window.session.open(OpenPDF(data: ReferenceManual.pdf(.inserted), mode: mode))
    try await display.presentCurrent()
    let focus = try #require(display.focus)
    let center = SourcePosition(page: 3, offset: 0)
    if mode == .reader {
        try #require(try display.observeReaderViewport(center, from: focus) != nil)
    } else {
        display.observeOriginalPage(center, from: focus) { Issue.record("Unexpected turn failure") }
    }
    let protection = try window.reachDeadline {
        display.reading?.mode == mode && display.focus?.id == focus.id && display.visiblePage == center.page
            && (display.slice != nil) == (mode == .reader) && display.isExpanding == (mode == .reader)
    }
    guard let protection else { return }
    // Sample all projections before an input or the queued turn can revoke access.
    let hiddenReading = display.reading == nil
    let hiddenFocus = display.focus == nil && display.visiblePage == nil
    let hiddenSlice = display.slice == nil && !display.isExpanding
    #expect(hiddenReading)
    #expect(hiddenFocus)
    #expect(hiddenSlice)
    #expect(protection.state == .unlocked && !window.session.isLocked)
    #expect(throws: ReadingError.locked) { _ = try window.session.perform(.read) }
    await protection.unlock()?.value
    await display.waitForOriginalPosition()
    #expect(display.reading == nil && display.focus == nil && display.slice == nil)
    #expect(!display.isExpanding && display.visiblePage == nil)
    try await window.openManual()
    #expect(display.focus?.id != focus.id && display.visiblePage == 0)
}

@MainActor private final class FindEditorProbe: ReadingSurface {
    var cleared = false
    func clearReading() { cleared = true }
}

@Test(arguments: [Protection.protected, .ordinary], [true, false]) @MainActor
func findPanelWithholdsSearchAndMatchesBeforeTheIdleAlarm(scope: Protection, searching: Bool) async throws {
    let window = try await PanelWindow(scope)
    defer { window.session.close() }
    try await window.openManual()
    let finder = WindowFind(display: window.display)
    try finder.begin()
    let editor = FindEditorProbe()
    if scope == .protected { try finder.bindEditor(editor) }
    let focus = try #require(finder.focus)
    let query = "Compare the two readings"
    try finder.edit(query)
    let search = try finder.search()
    if !searching { await search.value }
    let expected: WindowFind.State =
        searching ? .searching(checked: 0, total: 4) : .found(page: 1, wrapped: false)
    let protection = try window.reachDeadline {
        finder.focus == focus && finder.query == query && finder.canSearch
            && finder.state == expected && finder.isSearching == searching
    }
    guard let protection else {
        await search.value
        return
    }
    let showsQuery = !finder.query.isEmpty
    let showsProgress = finder.isSearching
    let allowsSearch = finder.canSearch
    #expect(finder.focus == nil)
    #expect(!showsQuery)
    #expect(finder.state == .ready)
    #expect(!showsProgress)
    #expect(!allowsSearch)
    #expect(protection.state == .unlocked && !window.session.isLocked && !editor.cleared)
    #expect(throws: ReadingError.locked) { _ = try finder.search() }
    #expect(editor.cleared)
    await protection.unlock()?.value
    await search.value
    #expect(finder.focus == nil && finder.query.isEmpty && finder.state == .ready)
    #expect(throws: ReadingError.stale) { try finder.edit(query) }
}

private enum ContentsPhase: CaseIterable, Sendable {
    case loading, loaded, failed
}

@Test(arguments: [Protection.protected, .ordinary], ContentsPhase.allCases) @MainActor
private func contentsPanelWithholdsHeadingsAndPageInputBeforeTheIdleAlarm(
    scope: Protection, phase: ContentsPhase
) async throws {
    let window = try await PanelWindow(scope)
    defer { window.session.close() }
    try await window.openManual()
    let pages = WindowContents(display: window.display)
    let job = try pages.show()
    if phase == .failed { job.cancel() }
    if phase != .loading { await job.value }
    try pages.edit("5")
    try #require(try pages.submit() == nil)
    let chapter = pages.contents?.chapters.first
    let protection = try window.reachDeadline {
        guard pages.isPresented, pages.count == 4, pages.input == "5", pages.invalidPage,
            pages.isLoading == (phase == .loading), pages.failed == (phase == .failed)
        else { return false }
        if phase != .loaded { return pages.contents == nil }
        return pages.checked == 4 && pages.contents?.chapters.count == 6
            && pages.contents?.chapters.first?.title.isEmpty == false
    }
    guard let protection else {
        await job.value
        return
    }
    let presented = pages.isPresented
    let hasInput = !pages.input.isEmpty
    let showsError = pages.invalidPage
    let hasContents = pages.contents != nil
    let loading = pages.isLoading
    let failed = pages.failed
    #expect(!presented)
    #expect(!hasInput)
    #expect(!showsError)
    #expect(!hasContents)
    #expect(!loading)
    #expect(!failed)
    #expect(pages.count == 0)
    #expect(pages.checked == 0)
    #expect(protection.state == .unlocked && !window.session.isLocked)
    #expect(throws: ReadingError.locked) { _ = try pages.submit() }
    await protection.unlock()?.value
    await job.value
    #expect(!pages.isPresented && pages.contents == nil && pages.input.isEmpty)
    #expect(throws: ReadingError.stale) { _ = try pages.submit() }
    if let chapter {
        try await window.openManual()
        await #expect(throws: ReadingError.stale) { try await window.session.visit(chapter) }
    }
}

@Test(.libraryFixture, arguments: [Protection.protected, .ordinary], [true, false]) @MainActor
func bookmarkPanelWithholdsChoicesAndExcerptsBeforeTheIdleAlarm(
    scope: Protection, resolving: Bool
) async throws {
    let library = try await HistoryLibrary(scope)
    defer { library.close() }
    try await library.reader.addBookmark(in: library.store)
    if resolving { try await library.publish(.duplicated) }
    let window = try await PanelWindow(scope, owner: library.owner)
    defer { window.session.close() }
    try await window.openSaved(library)
    let panel = WindowBookmarks(display: window.display, store: library.store)
    await panel.begin(adding: false)?.value
    let token = try #require(panel.id)
    let entry = try #require(panel.entries.first)
    let answer: () -> Task<Void, Never>?
    if resolving {
        await panel.visit(entry, from: token)?.value
        guard case .choose(.ambiguous(let matches)) = panel.state, matches.count == 2 else {
            Issue.record("Missing passage choice")
            return
        }
        answer = { panel.visit(entry, from: token, resolution: .match(matches[1])) }
    } else {
        try #require(panel.requestRemoval(entry, from: token))
        guard case .confirmRemoval(let question) = panel.state else {
            Issue.record("Missing removal confirmation")
            return
        }
        answer = { panel.confirmRemoval(question, from: token) }
    }
    let question = panel.state
    let protection = try window.reachDeadline {
        panel.id == token && panel.state == question && panel.entries.count == 1
            && panel.target?.id == entry.id && panel.excerpt(for: entry)?.isEmpty == false
            && entry.position != nil && entry.savedAt != nil && entry.isCurrentVersion == !resolving
    }
    guard let protection else { return }
    let idle = panel.state == .idle
    let hasRows = !panel.entries.isEmpty
    let hasTarget = panel.target != nil
    let hasExcerpt = panel.excerpt(for: entry) != nil
    let retainedDetails = entry.position != nil || entry.savedAt != nil || entry.isCurrentVersion
    #expect(panel.id == nil)
    #expect(idle)
    #expect(!hasRows)
    #expect(!hasTarget)
    #expect(!hasExcerpt)
    #expect(!retainedDetails)
    #expect(protection.state == .unlocked && !window.session.isLocked)
    #expect(answer() == nil)
    #expect(window.session.isLocked)
    await protection.unlock()?.value
    #expect(panel.id == nil && panel.entries.isEmpty && panel.target == nil && panel.state == .idle)
    try await window.openSaved(library)
    await panel.begin(adding: false)?.value
    let fresh = try #require(panel.id)
    #expect(fresh != token && panel.entries.count == 1)
    #expect(answer() == nil)
    #expect(panel.visit(entry, from: fresh) == nil)
    #expect(panel.excerpt(for: entry) == nil)
}

@Test(.libraryFixture, arguments: [Protection.protected, .ordinary], [true, false]) @MainActor
func bookmarkPanelWithholdsFeedbackWithoutLosingPendingWritesBeforeTheIdleAlarm(
    scope: Protection, saving: Bool
) async throws {
    let library = try await HistoryLibrary(scope)
    defer { library.close() }
    let window = try await PanelWindow(scope, owner: library.owner)
    defer { window.session.close() }
    try await window.openSaved(library)
    let panel = WindowBookmarks(display: window.display, store: library.store)
    let job = try #require(panel.begin(adding: true))
    if !saving { await job.value }
    let protection = try window.reachDeadline {
        panel.id == nil && panel.state == (saving ? .saving : .idle)
            && (panel.feedback != nil) == !saving && panel.hasPendingWrites == saving
    }
    guard let protection else {
        await job.value
        return
    }
    #expect(panel.state == .idle)
    #expect(panel.feedback == nil)
    #expect(panel.hasPendingWrites == saving)
    #expect(protection.state == .unlocked && !window.session.isLocked)
    protection.lock()
    await job.value
    await protection.unlock()?.value
    #expect(panel.feedback == nil && !panel.hasPendingWrites && panel.state == .idle)
    let warning = try await window.session.interruptions(in: library.store)
    #expect((warning != nil) == saving)
    if let warning { try await window.session.acknowledge(warning) }
    let count = try await library.reader.bookmarks(in: library.store).count
    #expect(count == (saving ? 0 : 1))
}
