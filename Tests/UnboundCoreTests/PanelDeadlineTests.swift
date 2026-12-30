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
