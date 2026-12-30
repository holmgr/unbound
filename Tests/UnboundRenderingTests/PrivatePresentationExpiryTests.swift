import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore
@testable import UnboundRendering

@MainActor private func openPrivateManual(_ fixture: SavedReader) async throws
    -> (ReaderWindow, WindowProtection, FixtureWindowClock)
{
    let saved = try await fixture.save()
    let reader = try await fixture.cold()
    reader.session.lock()
    let clock = FixtureWindowClock()
    let controller = WindowProtection(session: reader.session, clock: clock, visible: { true }, cover: {})
    let protection = try #require(controller)
    await protection.unlock()?.value
    let store = try #require(reader.library.store)
    let grant = try reader.session.permit()
    _ = try await store.pin(saved.document, enabled: true, permit: grant)
    try await reader.session.openSaved(saved.document, from: store)
    try await reader.display.presentCurrent()
    await reader.link.attach()?.value
    return (reader, protection, clock)
}

@Test(.readerFixture, arguments: [false, true]) @MainActor
func privatePresentationWithholdsContentAtIdleDeadline(library: Bool) async throws {
    let fixture = try await SavedReader([], scope: .protected, policy: "public")
    defer { fixture.close() }
    let (reader, protection, clock) = try await openPrivateManual(fixture)
    defer { reader.close() }
    let grant = try reader.session.permit()
    await reader.checkLibrary()
    let row = try #require(reader.library.pinnedLinks.first)
    let status = LibraryDownload()
    await status.inspect(row, in: reader.library)
    if library {
        reader.showLibrary()
        let token = try #require(reader.libraryID)
        try #require(reader.browse(.search("Tides"), from: token))
        try #require(reader.manageLink(row, from: token) != nil)
    } else {
        try reader.finder.begin()
        try reader.finder.edit("Tides")
    }

    clock.advance(.seconds(299), deliver: false)
    let hasText = reader.display.reading?.page.blocks.first?.text.isEmpty == false
    let hasTitle = reader.display.reading?.summary.title != nil
    let hasQuery = (library ? reader.library.query : reader.finder.query) == "Tides"
    let hasManagement =
        reader.management.entry?.pinRequested == true
        && reader.management.entry?.updates == .manualOnly && reader.management.entry?.lastChecked != nil
    try #require(hasText && hasTitle && hasQuery && hasManagement == library)
    try #require(reader.library.count(.pinned) == 1 && row.host != nil && status.item != nil)
    try #require(reader.link.host != nil)

    // Sample all fields synchronously. A command or the alarm would clear the window.
    clock.advance(.seconds(1), deliver: false)
    let expired = (try? grant.check()) == nil
    let showsTitle = reader.display.reading?.summary.title != nil
    let showsText = reader.display.reading?.page.blocks.first?.text.isEmpty == false
    let showsQuery = !(library ? reader.library.query : reader.finder.query).isEmpty
    let showsPinnedCount = reader.library.count(.pinned) != 0
    let showsCheckDate = reader.management.entry?.lastChecked != nil
    let showsSchedule = reader.management.entry?.updates != nil
    let showsPin = reader.management.entry?.pinRequested == true
    let showsHostOrStatus = reader.link.host != nil || row.host != nil || status.item != nil
    try #require(expired && protection.state == .unlocked)
    #expect(!showsHostOrStatus)
    #expect(!showsTitle)
    #expect(!showsText)
    #expect(!showsQuery)
    #expect(!showsPinnedCount)
    #expect(!showsCheckDate)
    #expect(!showsSchedule)
    #expect(!showsPin)

    let rejected = (try? reader.session.perform(.read)) == nil
    #expect(rejected && protection.state != .unlocked)
    #expect(reader.display.reading == nil && reader.management.entry == nil)
    #expect(reader.finder.query.isEmpty && reader.library.query.isEmpty)
    #expect(fixture.server.requests.count == 1)
}
