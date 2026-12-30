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

    // Keep the main actor through both reads, including when a worker is queued.
    func reachDeadline(visible: () -> Bool) throws -> WindowProtection? {
        clock.advance(.seconds(299), deliver: false)
        try #require(visible())
        clock.advance(.seconds(1), deliver: false)
        if protection == nil { #expect(visible()) }
        return protection
    }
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
