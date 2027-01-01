import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture) @MainActor
func windowLinkSettingsPersistOnlyAcknowledgedChangesAndRejectReplayedControls() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .protected, now: { dates.now })
    let identity = StorageOwner()
    let reader = WindowSession(scope: .protected, authenticator: identity)
    defer { reader.close() }
    try await reader.unlock()
    let initial = try await store.saveTestManual(
        .original, response: dates.response("must-revalidate, max-age=60"), permit: reader.permit()
    ).item
    try await reader.openSaved(initial.id, from: store)
    let display = ReadingPresentation(session: reader)
    try await display.presentCurrent()
    let server = try await LocalPublisher.start([])
    defer { server.stop() }
    let link = WindowLink(display: display, client: LinkedLibrary(store: store, route: server.route))
    await link.attach()?.value
    let before = try #require(link.item)
    #expect(before.canPin && !before.pinRequested && !link.isSavingSetting)
    let pin = try #require(link.change(.pin(true), for: before))
    #expect(link.isSavingSetting && link.item?.isPinned != true)
    #expect(link.change(.pin(false), for: before) == nil)
    await pin.value
    let pinned = try #require(link.item)
    #expect(pinned.isPinned && pinned.pinRequested && pinned.updates == .automatic)
    #expect(!link.isSavingSetting && link.settingFailure == nil)
    #expect(link.change(.updates(.manualOnly), for: before) == nil)
    let update = try #require(link.change(.updates(.manualOnly), for: pinned))
    await update.value
    #expect(link.item?.updates == .manualOnly && !link.isSavingSetting)
    let old = try #require(link.item)
    reader.lock()
    #expect(link.change(.pin(false), for: old) == nil && !link.isSavingSetting)
    try await reader.unlock()
    try await reader.openSaved(initial.id, from: store)
    try await display.presentCurrent()
    await link.attach()?.value
    #expect(link.change(.updates(.automatic), for: old) == nil)
    #expect(link.change(.pin(false), for: old) == nil)
    let fresh = LibraryStore(root: space.root, scope: .protected, now: { dates.now })
    let stored = try await fresh.item(initial.id, permit: reader.permit())
    #expect(stored.isPinned && stored.updates == .manualOnly)
    dates.advance(60)
    await link.inspect()?.value
    let expired = try #require(link.item)
    #expect(!expired.canPin && !expired.isPinned && expired.pinRequested)
    let unpin = try #require(link.change(.pin(false), for: expired))
    await unpin.value
    let item = try #require(link.item)
    #expect(!item.pinRequested && !item.canPin)
    #expect(link.change(.pin(true), for: item) == nil)
    #expect(server.requests.isEmpty)
}

@Test(.libraryFixture, arguments: [false, true]) @MainActor
func windowLinkSettingsShowAConcurrentPolicyChangeBeforeAllowingAnotherPin(sameStore: Bool) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let grant = try reader.permit()
    let initial = try await store.saveTestManual(
        .original, response: dates.response("public"), permit: grant
    ).item
    try await reader.openSaved(initial.id, from: store)
    let display = ReadingPresentation(session: reader)
    try await display.presentCurrent()
    let link = WindowLink(display: display, client: LinkedLibrary(store: store))
    await link.attach()?.value
    let first = try #require(link.item)
    // A separate store shares the catalog but cannot signal the window.
    // Keep the storage-level stale-control check independent of observation.
    let writer = sameStore ? store : LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let attempt = try await writer.prepareRefresh(initial.id, permit: grant)
    _ = try await writer.validateFixture(
        attempt, dates: dates, headers: ["Cache-Control": "must-revalidate, max-age=120"])
    if sameStore {
        #expect(link.status == .inspecting && link.item == nil && !link.canCheck)
        #expect(link.change(.pin(true), for: first) == nil)
        try await #require(link.inspect()).value
    } else {
        let action = try #require(link.change(.pin(true), for: first))
        await action.value
        #expect(link.settingFailure == .changed)
    }
    let revised = try #require(link.item)
    #expect(!revised.pinRequested)
    #expect(revised.reuse == .offlineUntil(dates.now.addingTimeInterval(120)))
    let retry = try #require(link.change(.pin(true), for: revised))
    await retry.value
    #expect(link.item?.isPinned == true && link.settingFailure == nil)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], [false, true]) @MainActor
func aScheduleChangeMustStillReferToAStoredCopy(scope: Protection, withdraw: Bool) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    try await p.store.setUpdates(.manualOnly, for: p.first.id, permit: p.permit)
    let display = ReadingPresentation(session: p.reader)
    try await display.presentCurrent()
    let server = try await LocalPublisher.start([])
    defer { server.stop() }
    let monitor = WindowLink(display: display, client: LinkedLibrary(store: p.store, route: server.route))
    try await #require(monitor.attach()).value
    let original = try #require(monitor.item)
    try #require(original.updates == .manualOnly)
    // A second store cannot notify this window. A queued setting must
    // observe the durable restriction when it reaches the write transaction.
    let peer = LibraryStore(root: p.space.root, scope: scope, now: { [dates = p.dates] in dates.now })
    let attempt = try await peer.prepareRefresh(original.id, permit: p.permit)
    defer { attempt.activity.finish() }
    let result = try await peer.validateFixture(
        attempt, dates: p.dates, headers: ["Cache-Control": withdraw ? "no-store" : "no-cache"])
    try #require(result == (withdraw ? .onlineOnly : .unchanged))
    let task = try #require(monitor.change(.updates(.automatic), for: original))
    await task.value
    let saved = try await peer.item(original.id, permit: p.permit)
    #expect(saved.updates == (withdraw ? .manualOnly : .automatic))
    #expect(monitor.settingFailure == (withdraw ? .changed : nil))
    #expect(monitor.item?.reuse == (withdraw ? .onlineOnly : .connectionRequired))
    #expect(display.reading?.revision == original.revision && server.requests.isEmpty)
}
