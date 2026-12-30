import Foundation
import Observation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture) @MainActor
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
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(monitor.status == .ready && monitor.item?.reuse == .connectionRequired)
    #expect(monitor.item?.verifiedAt == item.verifiedAt && monitor.item?.isFresh == false)
    #expect(monitor.host == "manuals.example.com" && server.requests.isEmpty)
    #expect(display.reading?.revision == item.revision)
    #expect(monitor.choices.isEmpty)
}

@Test(.libraryFixture) @MainActor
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

@Test(.libraryFixture) @MainActor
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

@Test(.libraryFixture) @MainActor
func windowLinkChecksOnDemandAfterAFailureWithoutSwitchingTheDocument() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let session = WindowSession(scope: .ordinary)
    defer { session.close() }
    let server = try await LocalPublisher.start([
        .manual(.original, etag: "\"a\""), .init(404), .manual(.inserted, etag: "\"b\""),
        .init(304), .init(304, headers: ["Cache-Control": "no-store"]),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let display = ReadingPresentation(session: session)
    let monitor = WindowLink(display: display, client: client)
    #expect(!monitor.canCheck && monitor.check() == nil)
    let link = try PublisherURL("https://manuals.example.com/current")
    let first = try await session.openLink(link, using: client, updates: .manualOnly)
    try await display.presentCurrent()
    try await display.go(to: 1)
    let before = try #require(display.reading)
    let focus = try #require(display.focus)
    let start = try #require(monitor.attach())
    await start.value
    #expect(monitor.canCheck && monitor.failure == nil)
    dates.advance(60)
    let missing = try #require(monitor.check())
    #expect(monitor.isChecking && !monitor.canCheck && monitor.check() == nil)
    await missing.value
    #expect(!monitor.isChecking && monitor.failure == .notFound)
    #expect(monitor.item?.verifiedAt == first.item?.verifiedAt && monitor.item?.lastAttempt == dates.now)
    #expect(monitor.item?.reuse == .offline && monitor.choices.isEmpty)
    dates.advance(120)
    let retry = try #require(monitor.check())
    await retry.value
    #expect(monitor.failure == nil && !monitor.isChecking)
    let b = try #require(monitor.choices.first)
    #expect(b.action == .viewUpdate && b.id != before.revision)
    #expect(monitor.item?.publisherVerifiedAt == dates.now && monitor.item?.publisher == b.id)
    dates.advance(90)
    let confirm = try #require(monitor.check())
    await confirm.value
    #expect(monitor.item?.publisherVerifiedAt == dates.now && monitor.choices.first?.id == b.id)
    #expect(monitor.item?.verifiedAt == first.item?.verifiedAt)
    let revoked = try #require(monitor.check())
    await revoked.value
    #expect(monitor.item?.hasOnlineUpdate == true && monitor.choices.isEmpty)
    #expect(monitor.item?.reuse == .offline && monitor.failure == nil)
    #expect(display.reading?.revision == before.revision && display.reading?.anchor == before.anchor)
    #expect(display.focus?.id == focus.id)
    #expect(server.requests.map { $0.fields["if-none-match"] } == [nil, "\"a\"", "\"a\"", "\"b\"", "\"b\""])
}

@Test(.libraryFixture, arguments: [false, true]) @MainActor
func windowLinkRejectsLateChecksAfterCancellationOrLock(lock: Bool) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let session = WindowSession(scope: .protected, authenticator: StorageOwner())
    defer { session.close() }
    try await session.unlock()
    let server = try await LocalPublisher.start([
        .manual(.original, etag: "\"a\""), .init(200, body: Data([1]), hold: true), .init(304),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let first = try await session.openLink(PublisherURL("https://manuals.example.com/current"), using: client)
    let display = ReadingPresentation(session: session)
    try await display.presentCurrent()
    let monitor = WindowLink(display: display, client: client)
    let starting = try #require(monitor.attach())
    await starting.value
    let task = try #require(monitor.check())
    try await server.waitForRequest(2)
    #expect(!monitor.canCheck && monitor.isChecking)
    if lock {
        session.lock()
        #expect(!monitor.isChecking && monitor.check() == nil && monitor.failure == nil)
        try await session.unlock()
        await task.value
        #expect(monitor.status == .inactive && monitor.item == nil && monitor.host == nil)
        #expect(!monitor.canCheck && monitor.check() == nil)
        #expect(server.requests.count == 2)
    } else {
        monitor.cancelCheck()
        await task.value
        #expect(monitor.canCheck && !monitor.isChecking && monitor.failure == .interrupted)
        #expect(display.reading?.revision == first.reading.revision && monitor.item?.reuse == .offline)
        let retry = try #require(monitor.check())
        await retry.value
        #expect(monitor.failure == nil && server.requests.count == 3)
    }
}

/// Observe the start of inspection, then queue delivery as it publishes the
/// item. The next main-actor turn follows its defer, ahead of the awaiting task.
@MainActor func afterLinkInspection(
    of monitor: WindowLink, deliver: @escaping @MainActor @Sendable () -> Void
) {
    withObservationTracking {
        _ = monitor.status
    } onChange: {
        MainActor.assumeIsolated {
            withObservationTracking {
                _ = monitor.item
            } onChange: {
                Task { @MainActor in
                    #expect(monitor.status == .ready && monitor.item != nil)
                    deliver()
                }
            }
        }
    }
}

@Test(.libraryFixture, arguments: [false, true]) @MainActor
func onlyTheCurrentInspectionCanReportAReservationFailure(lateDelivery: Bool) async throws {
    let p = try await HistoryLibrary()
    defer { p.close() }
    let server = try await LocalPublisher.start([])
    defer { server.stop() }
    let display = ReadingPresentation(session: p.reader)
    try await display.presentCurrent()
    let monitor = WindowLink(display: display, client: LinkedLibrary(store: p.store, route: server.route))
    try await #require(monitor.attach()).value
    let attempt = try await p.store.prepareRefresh(p.first.id, permit: p.permit)
    try await p.store.failed(attempt, problem: .notFound)
    try await p.store.setCatalogPressure(true)
    let check = try #require(monitor.check())
    var delivered = false
    if lateDelivery {
        afterLinkInspection(of: monitor) {
            delivered = monitor.isChecking
            monitor.publisherChanged()
            // The superseded error must not flash as Cancel disappears,
            // even if the replacement read will eventually correct it.
            withObservationTracking {
                _ = monitor.isChecking
            } onChange: {
                MainActor.assumeIsolated { #expect(monitor.failure != .outOfSpace) }
            }
        }
    }
    await check.value
    #expect(delivered == lateDelivery)
    #expect(monitor.status == .ready && monitor.canCheck)
    #expect(monitor.item?.lastFailure == .notFound)
    #expect(monitor.failure == (lateDelivery ? .notFound : .outOfSpace))
    #expect(server.requests.isEmpty)
}

@Test(.libraryFixture) @MainActor
func publisherChangeAfterTheSettingInspectionRestoresTheSavedControls() async throws {
    let p = try await HistoryLibrary()
    defer { p.close() }
    let server = try await LocalPublisher.start([])
    defer { server.stop() }
    let display = ReadingPresentation(session: p.reader)
    try await display.presentCurrent()
    let monitor = WindowLink(display: display, client: LinkedLibrary(store: p.store, route: server.route))
    try await #require(monitor.attach()).value
    let original = try #require(monitor.item)
    let setting = try #require(monitor.change(.pin(true), for: original))
    var delivered = false
    afterLinkInspection(of: monitor) {
        delivered = monitor.isSavingSetting
        monitor.publisherChanged()
    }
    await setting.value
    #expect(delivered && !monitor.isSavingSetting)
    #expect(monitor.status == .ready && monitor.canCheck)
    #expect(monitor.item?.isPinned == true && monitor.settingFailure == nil)
    #expect(server.requests.isEmpty)
}

@Test(.libraryFixture, arguments: [false, true]) @MainActor
func leavingASharedCheckDoesNotReportTheOtherReaderAsInterrupted(lateDelivery: Bool) async throws {
    let p = try await HistoryLibrary()
    defer { p.close() }
    let server = try await LocalPublisher.start([.init(200, body: Data([1]), hold: true)])
    defer { server.stop() }
    let client = LinkedLibrary(store: p.store, route: server.route)
    let display = ReadingPresentation(session: p.reader)
    try await display.presentCurrent()
    let monitor = WindowLink(display: display, client: client)
    try await #require(monitor.attach()).value
    let local = try #require(monitor.check())
    defer { monitor.cancelCheck() }
    try await server.waitForRequest(1)
    let id = p.first.id
    let peer = Task { try await client.check(id, permit: p.permit) }
    defer { peer.cancel() }
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    while await p.store.checks.subscribers(for: id) != 2, ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(5))
    }
    try #require(await p.store.checks.subscribers(for: id) == 2)
    var delivered = false
    if lateDelivery {
        _ = try await p.store.pin(id, enabled: true, permit: p.permit)
        afterLinkInspection(of: monitor) {
            delivered = monitor.isChecking && monitor.item?.isCheckingPublisher == true
            monitor.publisherChanged()
        }
    }
    monitor.cancelCheck()
    await local.value
    #expect(delivered == lateDelivery && monitor.status == .ready)
    #expect(monitor.item?.isPinned == lateDelivery)
    #expect(monitor.item?.isCheckingPublisher == true && !monitor.isChecking)
    #expect(monitor.failure == nil && monitor.publisherCheckInProgress)
    #expect(!monitor.canCheck && monitor.check() == nil)
    #expect(await p.store.checks.subscribers(for: id) == 1)
    peer.cancel()
    await #expect(throws: CancellationError.self) { try await peer.value }
    try await #require(monitor.inspect()).value
    #expect(!monitor.publisherCheckInProgress && monitor.canCheck)
    #expect(monitor.failure == .interrupted && server.requests.count == 1)
    #expect(display.reading?.revision == p.first.revision)
}

@Test(.libraryFixture, arguments: [false, true]) @MainActor
func privatePublisherStatusRechecksTheWorkerAfterInspection(extend: Bool) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .protected, now: { dates.now })
    let owner = StorageOwner()
    func window(_ clock: FixtureWindowClock) async throws -> WindowProtection {
        let session = WindowSession(scope: .protected, authenticator: owner)
        let protection = WindowProtection(session: session, clock: clock, visible: { true }, cover: {})
        let controller = try #require(protection)
        await controller.unlock()?.value
        return controller
    }
    let observer = try await window(FixtureWindowClock())
    defer { observer.session.close() }
    let clock = FixtureWindowClock()
    let worker = try await window(clock)
    defer { worker.session.close() }
    let grant = try observer.session.permit()
    let workerGrant = try worker.session.permit()
    let saved = try await store.saveTestManual(
        .original, response: dates.response("max-age=600"), permit: grant
    ).item
    _ = try await store.pin(saved.id, enabled: true, permit: grant)
    try await observer.session.openSaved(saved.id, from: store)
    let display = ReadingPresentation(session: observer.session)
    try await display.presentCurrent()
    let monitor = WindowLink(display: display, client: LinkedLibrary(store: store))

    clock.advance(.seconds(299), deliver: false)
    let attempt = try await store.prepareRefresh(saved.id, permit: workerGrant)
    defer { attempt.activity.finish() }
    let entry = try #require(try await store.linkedItems(permit: grant).first)
    let held = try await store.inspectPreview(entry, permit: grant)
    try await #require(monitor.attach()).value
    try #require(entry.visibleStatus(held.item)?.isCheckingPublisher == true)
    try #require(monitor.publisherCheckInProgress && !monitor.isChecking && !monitor.canCheck)

    // Both surfaces have already inspected the live check. Only the worker's
    // clock moves, without its alarm or the terminal publisher notification.
    if extend { worker.recordActivity() }
    clock.advance(.seconds(1), deliver: false)
    try #require(worker.state == .unlocked)
    try workerGrant.checkRevocation()
    if extend {
        try workerGrant.check()
    } else {
        #expect(throws: ReadingError.stale) { try workerGrant.check() }
    }
    try grant.check()
    let row = try #require(entry.visibleStatus(held.item))
    let reader = try #require(monitor.item)
    let fresh = try await store.item(saved.id, permit: grant)
    let expected: CheckFailure? = extend ? nil : .interrupted
    try #require(fresh.isCheckingPublisher == extend && fresh.lastFailure == expected)
    #expect(row.isCheckingPublisher == extend)
    #expect(row.lastFailure == expected)
    #expect(reader.isCheckingPublisher == extend)
    #expect(reader.lastFailure == expected)
    #expect(monitor.publisherCheckInProgress == extend)
    #expect(monitor.canCheck == !extend)
    #expect(monitor.failure == expected)
    #expect(row.isPinned && reader.isPinned && held.preview?.pageCount == 4)
    #expect(display.reading?.revision == saved.revision)

    if extend {
        dates.advance(1)
        try #require(try await store.validateFixture(attempt, dates: dates) == .unchanged)
        attempt.activity.finish()
        // A successful worker can finish before the observer receives the change.
        #expect(entry.visibleStatus(held.item)?.isCheckingPublisher != true)
        #expect(monitor.item?.isCheckingPublisher != true)
        #expect(entry.visibleStatus(held.item)?.lastFailure == nil)
        #expect(monitor.item?.lastFailure == nil && monitor.failure == nil)
    }
    try await #require(monitor.inspect()).value
    #expect(!monitor.publisherCheckInProgress && monitor.canCheck && monitor.failure == expected)
    #expect(monitor.item?.verifiedAt == (extend ? dates.now : saved.verifiedAt))
}

@Test(.libraryFixture) @MainActor
func windowLinkWithholdsPrivateStatusBeforeTheIdleAlarmIsDelivered() async throws {
    let p = try await HistoryLibrary(.protected)
    defer { p.close() }
    let pending = try await p.publish(.inserted, accept: false)
    let session = WindowSession(scope: .protected, authenticator: p.owner)
    defer { session.close() }
    let clock = FixtureWindowClock()
    let protection = WindowProtection(session: session, clock: clock, visible: { true }, cover: {})
    let owner = try #require(protection)
    await owner.unlock()?.value
    try await session.openSaved(p.first.id, from: p.store)
    let display = ReadingPresentation(session: session)
    try await display.presentCurrent()
    let monitor = WindowLink(display: display, client: LinkedLibrary(store: p.store))
    await monitor.attach()?.value
    clock.advance(.seconds(299), deliver: false)
    try #require(monitor.item?.isFresh == false && monitor.host != nil && monitor.allowsBookmarkStorage)
    try #require(monitor.choices.first?.id == pending)
    clock.advance(.seconds(1), deliver: false)
    try #require(owner.state == .unlocked)
    #expect(monitor.item == nil)
    #expect(monitor.host == nil)
    #expect(monitor.choices.isEmpty)
    #expect(!monitor.allowsBookmarkStorage)
    #expect(try await p.reader.linkedItem(in: p.store).id == p.first.id)
    owner.lock()
    #expect(monitor.status == .inactive)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func windowLinkRechecksCurrentAndOfferedCopiesBeforeThePublisherTimer(scope: Protection) async throws {
    let p = try await HistoryLibrary(scope, policy: "max-age=120, must-revalidate")
    defer { p.close() }
    _ = try await p.store.pin(p.first.id, enabled: true, permit: p.permit)
    p.dates.advance(30)
    _ = try await p.store.refreshManual(
        p.first.id, .inserted, response: p.dates.response("max-age=60, must-revalidate", etag: "\"b\""),
        permit: p.permit)
    let display = ReadingPresentation(session: p.reader)
    try await display.presentCurrent()
    let monitor = WindowLink(display: display, client: LinkedLibrary(store: p.store)) { _ in
        try await Task.sleep(for: .seconds(300))
    }
    await monitor.attach()?.value
    let choice = try #require(monitor.choices.first)
    try #require(choice.reuse == .offlineUntil(p.dates.now.addingTimeInterval(60)))
    let pinned = try #require(monitor.item)
    try #require(pinned.isFresh && pinned.isPinned && pinned.pinRequested)

    p.dates.advance(60)
    #expect(monitor.choices.first?.reuse != choice.reuse)
    #expect(monitor.item?.isPinned == true)
    p.dates.advance(30)
    #expect(monitor.item?.isPinned != true && monitor.item?.isFresh != true)
    let edit = monitor.change(.pin(false), for: pinned)
    #expect(edit == nil)
    await edit?.value
    await monitor.inspect()?.value
    #expect(monitor.item?.reuse == .connectionRequired && monitor.item?.pinRequested == true)
    #expect(monitor.choices.first?.reuse == .connectionRequired)
    #expect(display.reading?.revision == p.first.revision)
}
