import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test @MainActor
func windowLinkRechecksTheDeadlineWithoutAnyNetworkOrReaderActivity() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let session = WindowSession(scope: .ordinary)
    defer { session.close() }
    let item = try await store.saveTestManual(
        .original, response: dates.response("max-age=90, must-revalidate"), permit: session.permit()
    ).item
    try await session.openSaved(item.id, from: store)
    let display = ReadingPresentation(session: session)
    try await display.presentCurrent()
    let server = try await LocalPublisher.start([])
    defer { server.stop() }
    let monitor = WindowLink(display: display, client: LinkedLibrary(store: store, route: server.route)) {
        interval in
        #expect(interval == 90)
        dates.advance(interval)
    }
    let started = try #require(monitor.attach())
    await started.value
    let timeout = ContinuousClock.now.advanced(by: .seconds(3))
    while monitor.item?.reuse != .connectionRequired && ContinuousClock.now < timeout {
        await Task.yield()
    }
    #expect(monitor.status == .ready && monitor.item?.reuse == .connectionRequired)
    #expect(monitor.item?.verifiedAt == item.verifiedAt && monitor.item?.isFresh == false)
    #expect(monitor.host == "manuals.example.com" && server.requests.isEmpty)
    #expect(display.reading?.revision == item.revision)
    #expect(monitor.choices.isEmpty)
}

@Test @MainActor
func windowLinkReconcilesAChangedPolicyAtWakeAndClearsAllMetadataAtLock() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .protected, now: { dates.now })
    let session = WindowSession(scope: .protected, authenticator: StorageOwner())
    defer { session.close() }
    try await session.unlock()
    let grant = try session.permit()
    let a = try await store.saveTestManual(
        .original, response: dates.response("max-age=3600"), permit: grant
    ).item
    try await session.openSaved(a.id, from: store)
    let display = ReadingPresentation(session: session)
    try display.progress.begin(in: store)
    try await display.presentCurrent()
    #expect(await display.progress.flush() == .saved)
    let monitor = WindowLink(display: display, client: LinkedLibrary(store: store))
    let work = try #require(monitor.attach())
    await work.value
    #expect(monitor.item?.isFresh == true && monitor.host == a.host)
    let attempt = try await store.prepareRefresh(a.id, permit: grant)
    _ = try await store.validateFixture(
        attempt, dates: dates, headers: ["Cache-Control": "no-store"])
    let wake = try #require(monitor.inspect())
    #expect(monitor.status == .inspecting && monitor.item == nil)
    await wake.value
    #expect(monitor.item?.reuse == .onlineOnly && display.progress.status == .inactive)
    #expect(display.reading?.revision == a.revision)
    let pending = try #require(monitor.inspect())
    session.lock()
    #expect(monitor.status == .inactive && monitor.host == nil && monitor.item == nil)
    #expect(monitor.choices.isEmpty && monitor.inspect() == nil)
    try await session.unlock()
    await pending.value
    #expect(monitor.status == .inactive && monitor.item == nil && monitor.host == nil)
}

@Test @MainActor
func windowLinkShowsACandidateWithoutChangingTheViewportAndDetachesOnReplacement() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let session = WindowSession(scope: .ordinary)
    defer { session.close() }
    let grant = try session.permit()
    let a = try await store.saveTestManual(
        .original, response: dates.response("public"), permit: grant
    ).item
    try await session.openSaved(a.id, from: store)
    let display = ReadingPresentation(session: session)
    try await display.presentCurrent()
    let monitor = WindowLink(display: display, client: LinkedLibrary(store: store))
    let start = try #require(monitor.attach())
    await start.value
    dates.advance(14)
    _ = try await store.refreshManual(
        a.id, .inserted, response: dates.response("public", etag: "\"b\""), permit: grant)
    let refresh = try #require(monitor.inspect())
    await refresh.value
    let offered = try #require(monitor.choices.first)
    #expect(offered.action == .viewUpdate && offered.id == monitor.item?.publisher)
    #expect(display.reading?.revision == a.revision && monitor.item?.revision == a.revision)
    try await session.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    #expect(monitor.item == nil && monitor.host == nil && monitor.choices.isEmpty)
    #expect(monitor.status == .inactive && monitor.attach() == nil)
}
