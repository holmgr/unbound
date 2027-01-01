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

@Test(.readerFixture, arguments: [false, true]) @MainActor
func privatePresentationWithholdsOwnPublisherStatusAtIdleDeadline(pending: Bool) async throws {
    let response: LocalPublisher.Reply = pending ? .init(200, body: Data([1]), hold: true) : .init(404)
    let fixture = try await SavedReader([response], scope: .protected, policy: "public")
    defer { fixture.close() }
    let (reader, protection, clock) = try await openPrivateManual(fixture)
    defer { reader.close() }
    let grant = try reader.session.permit()
    clock.advance(.seconds(299), deliver: false)
    let check = try #require(reader.link.check())
    if pending {
        try await fixture.server.waitForRequest(2)
        try #require(reader.link.publisherCheckInProgress && reader.link.isChecking)
    } else {
        await check.value
        try #require(reader.link.failure == .notFound && !reader.link.isChecking)
    }

    // Only the protected owner expires. Cleanup must still cancel its subscription.
    clock.advance(.seconds(1), deliver: false)
    let expired = (try? grant.check()) == nil
    let showsChecking = reader.link.publisherCheckInProgress
    let showsCancel = reader.link.isChecking
    let showsFailure = reader.link.failure != nil
    let showsItem = reader.link.item != nil
    let active = reader.link.status != .inactive || reader.link.canCheck
    try #require(expired && protection.state == .unlocked)
    #expect(!active)
    #expect(!showsItem)
    #expect(!showsChecking)
    #expect(!showsCancel)
    #expect(!showsFailure)

    protection.lock()
    await check.value
    #expect(!reader.link.isChecking && !reader.link.publisherCheckInProgress && reader.link.failure == nil)
    #expect(fixture.server.requests.count == 2)
}

@Test(.readerFixture, arguments: [false, true]) @MainActor
func privatePublisherSettingHidesFeedbackWhileKeepingPendingWork(pending: Bool) async throws {
    let fixture = try await SavedReader([], scope: .protected, policy: "public")
    defer { fixture.close() }
    let (reader, protection, clock) = try await openPrivateManual(fixture)
    defer { reader.close() }
    let item = try #require(reader.link.item)
    try #require(item.pinRequested)
    if !pending {
        // A separate store changed the choice without notifying this window.
        let writer = LibraryStore(root: fixture.root, scope: .protected)
        _ = try await writer.pin(item.id, enabled: false, permit: reader.session.permit())
    }
    clock.advance(.seconds(299), deliver: false)
    let edit = try #require(reader.link.change(.pin(false), for: item))
    if pending {
        try #require(reader.link.isSavingSetting && reader.hasPendingWrites)
    } else {
        await edit.value
        try #require(reader.link.settingFailure == .changed && !reader.hasPendingWrites)
    }
    clock.advance(.seconds(1), deliver: false)
    let showsProgress = reader.link.isSavingSetting
    let showsFailure = reader.link.settingFailure != nil
    let offersRetry = reader.needsLinkRetry
    let isActive = reader.link.status != .inactive
    #expect(!showsProgress)
    #expect(!showsFailure)
    #expect(!offersRetry)
    #expect(!isActive)
    #expect(protection.state == .unlocked && !reader.session.isLocked)
    #expect(reader.hasPendingWrites == pending)
    #expect(reader.link.change(.pin(false), for: item) == nil)
    protection.lock()
    await edit.value
    await protection.unlock()?.value
    #expect(!reader.hasPendingWrites && reader.link.status == .inactive)
    #expect(reader.link.settingFailure == nil && reader.link.change(.pin(false), for: item) == nil)
    let cold = LibraryStore(root: fixture.root, scope: .protected)
    let stored = try await cold.item(item.id, permit: reader.session.permit())
    #expect(stored.pinRequested == pending)
    #expect(fixture.server.requests.count == 1)
}
