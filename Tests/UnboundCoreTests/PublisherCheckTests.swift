import Foundation
import Testing
import UnboundFixtures
import os

@testable import UnboundCore

private final class CheckPause: Sendable {
    private let paused = OSAllocatedUnfairLock(initialState: false)
    private let gate = AsyncStream<Void>.makeStream()
    var waiting: Bool { paused.withLock { $0 } }

    func stop(_ event: TransferProgress) async {
        guard event == .connecting else { return }
        paused.withLock { $0 = true }
        for await _ in gate.stream { break }
    }

    func resume() { gate.continuation.finish() }
}

private func observeCheck(
    at location: SourceLocation = #_sourceLocation, _ ready: @Sendable () async -> Bool
) async throws {
    let end = ContinuousClock.now.advanced(by: .seconds(3))
    while !(await ready()) {
        try Task.checkCancellation()
        guard ContinuousClock.now < end else {
            Issue.record("Publisher check did not reach the expected state", sourceLocation: location)
            throw TransportFailure.timedOut
        }
        try await Task.sleep(for: .milliseconds(5))
    }
}

@Test(.libraryFixture, arguments: [false, true]) @MainActor
func overlappingOrdinaryChecksShareOneResponseAndOneRevision(scheduled: Bool) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let server = try await LocalPublisher.start([
        .manual(.original, etag: "\"a\""), .manual(.inserted, etag: "\"b\""), .init(304),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let one = WindowSession(scope: .ordinary)
    let two = WindowSession(scope: .ordinary)
    defer {
        one.close()
        two.close()
    }
    let opened = try await one.openLink(PublisherURL("https://manuals.example.com/current"), using: client)
        .reading
    let id = opened.document
    try await two.openSaved(id, from: store)
    dates.advance(86_400)
    let pause = CheckPause()
    defer { pause.resume() }
    let seen = OSAllocatedUnfairLock(initialState: [TransferProgress]())
    let a = try one.permit()
    let b = try two.permit()
    let first = Task<RefreshResult?, any Error> {
        if scheduled {
            return try await client.checkIfDue(id, on: .scheduled, permit: a, progress: pause.stop)
        }
        return try await client.check(id, permit: a, progress: pause.stop)
    }
    try await observeCheck { pause.waiting }
    let progress: @Sendable (TransferProgress) async -> Void = { event in
        seen.withLock { $0.append(event) }
    }
    let second = Task<RefreshResult?, any Error> {
        if scheduled { return try await client.checkIfDue(id, on: .scheduled, permit: b, progress: progress) }
        return try await client.check(id, permit: b, progress: progress)
    }
    try await observeCheck {
        if server.requests.count > 1 { return true }
        return await store.checks.subscribers(for: id) == 2
    }
    #expect(server.requests.count == 1)
    pause.resume()
    let firstResult = try? await first.value
    let secondResult = try? await second.value
    let offered = try #require(try await one.revisionChoices(in: store).first)
    #expect(firstResult == .candidate(offered.id) && secondResult == firstResult)
    #expect(try await two.revisionChoices(in: store).first?.id == offered.id)
    #expect(try one.perform(.read).revision == opened.revision)
    #expect(try two.perform(.read).revision == opened.revision)
    #expect(seen.withLock { $0.last } == .verifying)
    #expect(server.requests.count == 2)
    #expect(try await client.check(id, permit: a) == .unchanged)
    #expect(server.requests.map { $0.fields["if-none-match"] } == [nil, "\"a\"", "\"b\""])
    #expect(await store.checks.subscribers(for: id) == 0)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func activePublisherCheckPreservesCrashRecoveryWithoutReportingAPeerFailure(scope: Protection)
    async throws
{
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let id = p.first.id
    let server = try await LocalPublisher.start([.manual(.inserted)])
    defer { server.stop() }
    let client = LinkedLibrary(store: p.store, route: server.route)
    let other = LibraryStore(root: p.space.root, scope: scope, now: { [dates = p.dates] in dates.now })
    let observer = try p.reader.permit()
    let pause = CheckPause()
    let work = Task { try await client.check(id, permit: p.permit, progress: pause.stop) }
    defer {
        pause.resume()
        work.cancel()
    }
    try await observeCheck { pause.waiting }
    let visible = try await p.reader.linkedItem(in: p.store)
    let second = try await other.item(id, permit: observer)
    let entry = try #require(try await other.linkedItems(permit: observer).first)
    let preview = try await other.inspectPreview(entry, permit: observer)
    #expect(visible.isCheckingPublisher && second.isCheckingPublisher && preview.item.isCheckingPublisher)
    #expect(visible.lastFailure == nil && second.lastFailure == nil)
    #expect(preview.item.lastFailure == nil && preview.preview?.pageCount == 4)
    #expect(visible.reuse == .offline && visible.verifiedAt == p.first.verifiedAt)
    let pinned = try await other.pin(id, enabled: true, permit: observer)
    #expect(pinned.isPinned && pinned.isCheckingPublisher && pinned.lastFailure == nil)
    let durable = try await other.storedLink(id, permit: observer)
    #expect(durable.lastFailure == .interrupted && durable.consecutiveFailures == 1)
    #expect(durable.refreshID != nil && durable.refreshID == durable.policyReservation)
    // A cold copy has the same durable attempt ID but no live worker.
    let copy = try ScratchSpace()
    defer { try? copy.remove() }
    let cold = LibraryStore(root: copy.root, scope: scope, now: { [dates = p.dates] in dates.now })
    let folder = await p.store.files.directory
    try FileManager.default.copyItem(at: folder, to: await cold.files.directory)
    let interrupted = try await cold.item(id, permit: observer)
    #expect(!interrupted.isCheckingPublisher && interrupted.lastFailure == .interrupted)
    #expect(interrupted.isPinned)
    #expect(server.requests.isEmpty)
    pause.resume()
    let result = try await work.value
    let finished = try await other.item(id, permit: observer)
    #expect(result == .candidate(finished.publisher) && finished.isPinned)
    #expect(!finished.isCheckingPublisher && finished.lastFailure == nil && server.requests.count == 1)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func revokingTheWorkerLeavesItsUnacknowledgedAttemptInterrupted(scope: Protection) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let id = p.first.id
    let attempt = try await p.store.prepareRefresh(id, permit: p.reader.permit())
    #expect(try await p.store.item(id, permit: p.permit).lastFailure == nil)
    p.reader.close()
    let interrupted = try await p.store.item(id, permit: p.permit)
    #expect(!interrupted.isCheckingPublisher)
    #expect(interrupted.lastFailure == .interrupted && interrupted.revision == p.first.revision)
    withExtendedLifetime(attempt) {}
    p.dates.advance(299)
    #expect(try await p.store.dueDocuments(permit: p.permit).isEmpty)
    p.dates.advance(1)
    #expect(try await p.store.dueDocuments(permit: p.permit) == [id])
}

@Test(.libraryFixture, arguments: [false, true], [false, true]) @MainActor
func cancellingASubscriberAtPublicationKeepsThePublisherResult(success: Bool, lateDelivery: Bool)
    async throws
{
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    let other = WindowSession(scope: .ordinary)
    defer {
        reader.close()
        other.close()
    }
    let policy = lateDelivery ? "max-age=120, must-revalidate" : "public"
    let server = try await LocalPublisher.start([
        .manual(.original, policy: policy, etag: "\"a\""), .init(success ? 304 : 404),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let address = try PublisherURL("https://manuals.example.com/current")
    let opening = try await reader.openLink(address, using: client)
    let itemBefore = try #require(opening.item)
    let id = opening.reading.document
    let grant = try other.permit()
    let display = ReadingPresentation(session: reader)
    try await display.presentCurrent()
    let monitor = WindowLink(display: display, client: client)
    try await #require(monitor.attach()).value
    let observer = CancelOnPublication(
        session: reader, monitor: monitor, expireOnDelivery: lateDelivery ? dates : nil)
    store.changes.observe(observer)
    dates.advance(60)
    let pause = CheckPause()
    let peer = Task { try await client.check(id, permit: grant, progress: pause.stop) }
    defer {
        pause.resume()
        peer.cancel()
    }
    try await observeCheck { pause.waiting }
    let local = try #require(monitor.check())
    defer { monitor.cancelCheck() }
    try await observeCheck { await store.checks.subscribers(for: id) == 2 }
    let checkedAt = dates.now
    pause.resume()
    if success {
        #expect(try await peer.value == .unchanged)
    } else {
        await #expect(throws: TransportFailure.notFound) { try await peer.value }
    }
    await local.value
    try #require(observer.cancelled && local.isCancelled)
    #expect(observer.delivered == lateDelivery)
    #expect(monitor.status == .ready)
    #expect(!monitor.publisherCheckInProgress && monitor.canCheck)
    #expect(await store.checks.subscribers(for: id) == 0)
    #expect(server.requests.map { $0.fields["if-none-match"] } == [nil, "\"a\""])
    let item = try #require(monitor.item)
    #expect(item.lastFailure == (success ? nil : .notFound))
    #expect(item.verifiedAt == (success ? checkedAt : itemBefore.verifiedAt))
    #expect(item.reuse == (lateDelivery ? .connectionRequired : .offline))
    #expect(item.canPin == !lateDelivery)
    #expect(monitor.failure == item.lastFailure)
    #expect(display.reading?.revision == itemBefore.revision)
}

@MainActor private final class CancelOnPublication: LibraryObserver {
    let session: WindowSession
    let monitor: WindowLink
    let expireOnDelivery: TestDates?
    var cancelled = false
    var delivered = false

    init(session: WindowSession, monitor: WindowLink, expireOnDelivery: TestDates?) {
        self.session = session
        self.monitor = monitor
        self.expireOnDelivery = expireOnDelivery
    }

    func linkedDocumentChanged(_ document: UUID, removed: LinkRemoval.Action?) {
        cancelled = monitor.isChecking
        monitor.cancelCheck()
        if let expireOnDelivery {
            afterLinkInspection(of: monitor) { [self] in
                delivered = monitor.isChecking
                // Retaining the withdrawn snapshot would still offer Pin.
                #expect(monitor.item?.canPin == true)
                expireOnDelivery.advance(120)
                monitor.publisherChanged()
            }
        }
    }

    func localFileChanged(_ document: UUID, removed: Bool) {}
    func readingOrderChanged(_ document: UUID) {}
    func bookmarksChanged(_ document: UUID) {}
    func downloadLimitChanged() {}
}

@Test(.libraryFixture, arguments: [false, true]) @MainActor
func cancellingOneCheckUnsubscribesWithoutInterruptingTheOther(cancelLeader: Bool) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let server = try await LocalPublisher.start([.manual(.original, etag: "\"a\""), .init(304)])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let reader = WindowSession(scope: .protected, authenticator: StorageOwner())
    defer { reader.close() }
    try await reader.unlock()
    let grant = try reader.permit()
    var arrivals = PublisherRequests(server)
    defer { arrivals.expectAtLeast(1) }
    let id = try await reader.openLink(PublisherURL("https://manuals.example.com/current"), using: client)
        .reading.document
    let pause = CheckPause()
    defer { pause.resume() }
    let first = Task { try await client.check(id, permit: grant, progress: pause.stop) }
    try await observeCheck { pause.waiting }
    let second = Task { try await client.check(id, permit: grant) }
    try await observeCheck {
        if server.requests.count > 1 { return true }
        return await store.checks.subscribers(for: id) == 2
    }
    let cancelled = cancelLeader ? first : second
    let survivor = cancelLeader ? second : first
    cancelled.cancel()
    try await observeCheck { await store.checks.subscribers(for: id) < 2 }
    let active = try await store.item(id, permit: grant)
    #expect(active.isCheckingPublisher && active.lastFailure == nil)
    pause.resume()
    defer { arrivals.expectAtLeast(2) }
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    #expect(try await survivor.value == .unchanged)
    #expect(server.requests.count == 2)
    #expect(try await store.item(id, permit: grant).lastFailure == nil)
}

@Test(.libraryFixture) @MainActor
func checkingWindowsKeepTheirPrivateGrantsIndependentAndCancelTheLastWaiter() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let owner = StorageOwner()
    let one = WindowSession(scope: .protected, authenticator: owner)
    let two = WindowSession(scope: .protected, authenticator: owner)
    defer {
        one.close()
        two.close()
    }
    try await one.unlock()
    try await two.unlock()
    let a = try one.permit()
    let b = try two.permit()
    let server = try await LocalPublisher.start([
        .manual(.original, etag: "\"a\""), .init(200, hold: true), .init(304), .init(200, hold: true),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route, timeout: 4)
    let first = try await one.openLink(PublisherURL("https://manuals.example.com/current"), using: client)
        .reading
    let id = first.document
    let stalled = Task { try await client.check(id, permit: a) }
    try await server.waitForRequest(2)
    let waiting = Task { try await client.check(id, permit: b) }
    try await observeCheck {
        if server.requests.count > 2 { return true }
        return await store.checks.subscribers(for: id) == 2
    }
    #expect(server.requests.count == 2)
    one.lock()
    await #expect(throws: ReadingError.stale) { try await stalled.value }
    #expect(try await waiting.value == .unchanged)
    #expect(server.requests.count == 3)
    let abandoned = Task { try await client.check(id, permit: b) }
    try await server.waitForRequest(4)
    abandoned.cancel()
    await #expect(throws: CancellationError.self) { try await abandoned.value }
    #expect(await store.checks.subscribers(for: id) == 0)
    #expect(try await store.item(id, permit: b).revision == first.revision)
    #expect(try await store.item(id, permit: b).lastFailure == .interrupted)
}

@Test(.libraryFixture) @MainActor
func checksUseTwoSlotsAndValidateQueuedPreferencesAtDispatch() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let grant = try reader.permit()
    var ids: [UUID] = []
    for _ in 0..<4 {
        let item = try await store.saveTestManual(
            .original, response: dates.response("public"), permit: grant, sentinel: UUID()
        ).item
        ids.append(item.id)
    }
    dates.advance(86_400)
    let server = try await LocalPublisher.start([.manual(.inserted), .manual(.inserted)])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let pause = CheckPause()
    let hold = CheckPause()
    defer {
        pause.resume()
        hold.resume()
    }
    let first = Task { try await client.check(ids[0], permit: grant, progress: pause.stop) }
    let second = Task { try await client.check(ids[1], permit: grant, progress: hold.stop) }
    try await observeCheck { pause.waiting && hold.waiting }
    let skip = ids[2]
    let cancel = ids[3]
    let background = Task { try await client.checkIfDue(skip, on: .scheduled, permit: grant) }
    let abandoned = Task { try await client.check(cancel, permit: grant) }
    try await observeCheck {
        let pending = await store.checks.subscribers(for: skip)
        return await store.checks.subscribers(for: cancel) == 1 && pending == 1
    }
    #expect(server.requests.isEmpty)
    try await store.setUpdates(.manualOnly, for: skip, permit: grant)
    abandoned.cancel()
    await #expect(throws: CancellationError.self) { try await abandoned.value }
    pause.resume()
    hold.resume()
    var arrivals = PublisherRequests(server)
    defer { arrivals.expectAtLeast(2) }
    _ = try await first.value
    _ = try await second.value
    #expect(try await background.value == nil)
    #expect(server.requests.count == 2)
    for id in [skip, cancel] {
        let item = try await store.item(id, permit: grant)
        #expect(item.lastAttempt == item.verifiedAt && item.lastFailure == nil)
        #expect(await store.checks.subscribers(for: id) == 0)
    }
}

@Test(.libraryFixture, arguments: [false, true]) @MainActor
func switchingToManualDuringAJobStopsOnlyAutomaticWork(automatic: Bool) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let grant = try reader.permit()
    let server = try await LocalPublisher.start([
        .manual(.original, etag: "\"a\""), .manual(.inserted, etag: "\"b\""),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let first = try await reader.openLink(
        PublisherURL("https://manuals.example.com/current"), using: client
    ).reading
    let id = first.document
    let pause = CheckPause()
    defer { pause.resume() }
    let pending = Task {
        try await client.check(id, permit: grant, automatic: automatic, progress: pause.stop)
    }
    try await observeCheck { pause.waiting }
    try await store.setUpdates(.manualOnly, for: id, permit: grant)
    pause.resume()
    if automatic {
        await #expect(throws: CancellationError.self) { try await pending.value }
        #expect(server.requests.count == 1)
        #expect(try await reader.revisionChoices(in: store).isEmpty)
    } else {
        let result = try await pending.value
        let offer = try #require(try await reader.revisionChoices(in: store).first)
        #expect(result == .candidate(offer.id))
        #expect(server.requests.count == 2)
    }
    #expect(try await store.item(id, permit: grant).updates == .manualOnly)
    #expect(try reader.perform(.read).revision == first.revision)
}

@Test(.libraryFixture, arguments: [false, true]) @MainActor
func closingTheFirstOrdinaryReaderLeavesOnlyAuthorizedSubscribers(closeBoth: Bool) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let server = try await LocalPublisher.start([.manual(.original, etag: "\"a\""), .init(304)])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let first = WindowSession(scope: .ordinary)
    let second = WindowSession(scope: .ordinary)
    defer {
        first.close()
        second.close()
    }
    let opened = try await first.openLink(PublisherURL("https://manuals.example.com/current"), using: client)
    let id = opened.reading.document
    try await second.openSaved(id, from: store)
    let pause = CheckPause()
    defer { pause.resume() }
    let firstGrant = try first.permit()
    let secondGrant = try second.permit()
    let one = Task { try await client.check(id, permit: firstGrant, progress: pause.stop) }
    try await observeCheck { pause.waiting }
    let two = Task { try await client.check(id, permit: secondGrant) }
    try await observeCheck { await store.checks.subscribers(for: id) == 2 }
    first.close()
    if closeBoth { second.close() }
    pause.resume()
    await #expect(throws: ReadingError.stale) { try await one.value }
    if closeBoth {
        await #expect(throws: ReadingError.stale) { try await two.value }
        #expect(server.requests.count == 1)
    } else {
        #expect(try await two.value == .unchanged)
        #expect(server.requests.count == 2)
        #expect(try await store.item(id, permit: secondGrant).lastFailure == nil)
    }
    #expect(await store.checks.subscribers(for: id) == 0)
}

@Test(.libraryFixture) @MainActor
func scheduledRefreshCannotInvalidateAForegroundValidationBetweenRequestAndPublication() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let server = try await LocalPublisher.start([
        .manual(.original, policy: "no-cache", etag: "\"a\""),
        .init(304), .init(304),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let session = WindowSession(scope: .ordinary)
    let other = WindowSession(scope: .ordinary)
    defer {
        session.close()
        other.close()
    }
    let opened = try await session.openLink(
        PublisherURL("https://manuals.example.com/current"), using: client)
    let document = opened.reading.document
    dates.advance(86_400)
    let pause = CheckPause()
    defer { pause.resume() }
    let user = Task { try await other.openValidated(document, using: client, progress: pause.stop) }
    try await observeCheck { pause.waiting }
    let permit = try session.permit()
    let automatic = Task { try await client.check(document, permit: permit, automatic: true) }
    try await observeCheck {
        if server.requests.count > 1 { return true }
        return await store.checks.subscribers(for: document) == 1
    }
    #expect(server.requests.count == 1)
    pause.resume()
    let reading = try? await user.value
    let refreshed = try? await automatic.value
    #expect(reading?.revision == opened.reading.revision)
    #expect(refreshed == .unchanged && server.requests.count == 3)
    #expect(try other.perform(.inspect).revision == opened.reading.revision)
    #expect(try await store.item(document, permit: permit).reuse == .connectionRequired)
}

@Test(.libraryFixture, arguments: [false, true]) @MainActor
func queuedForegroundValidationNeedsItsOwnResponseAndCanBeRevoked(lock: Bool) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let identity = StorageOwner()
    let first = WindowSession(scope: .protected, authenticator: identity)
    let second = WindowSession(scope: .protected, authenticator: identity)
    defer {
        first.close()
        second.close()
    }
    try await first.unlock()
    try await second.unlock()
    let server = try await LocalPublisher.start([
        .manual(.original, policy: "no-cache", etag: "\"a\""),
        .init(304), .init(304), .init(304),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let a = try await first.openLink(PublisherURL("https://manuals.example.com/current"), using: client)
    let document = a.reading.document
    let grant = try first.permit()
    let pause = CheckPause()
    defer { pause.resume() }
    let background = Task {
        try await client.check(document, permit: grant, automatic: true, progress: pause.stop)
    }
    try await observeCheck { pause.waiting }
    let opening = Task { try await second.openValidated(document, using: client) }
    try await observeCheck {
        if server.requests.count > 1 { return true }
        return await store.checks.waitingReaders(for: document) == 1
    }
    #expect(server.requests.count == 1)
    if lock {
        second.lock()
        try await observeCheck { await store.checks.waitingReaders(for: document) == 0 }
    }
    pause.resume()
    let refreshed = try? await background.value
    let visible = try? await opening.value
    #expect(refreshed == .unchanged)
    if lock {
        #expect(visible == nil && server.requests.count == 2)
        try await second.unlock()
        #expect(throws: ReadingError.empty) { try second.perform(.inspect) }
    } else {
        #expect(visible?.revision == a.reading.revision && server.requests.count == 3)
    }
    #expect(try await client.check(document, permit: grant) == .unchanged)
    #expect(server.requests.count == (lock ? 3 : 4))
}

private enum QueuedView: Sendable, CaseIterable {
    case saved, savedAfterMoving, displayed, reopen, reconnect
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], QueuedView.allCases) @MainActor
private func queuedViewRechecksTheReadersDecisionBeforeContactingThePublisher(
    scope: Protection, view: QueuedView
) async throws {
    var replacements: [LocalPublisher.Reply?] = [nil]
    if view != .savedAfterMoving {
        replacements.append(.manual(.deleted, policy: "public", etag: "\"c\""))
        replacements.append(.manual(.deleted, policy: "no-store", etag: "\"c\""))
    }
    let reopening = view == .reopen || view == .reconnect
    if reopening {
        // The publisher can withdraw storage permission without changing the revision ID.
        replacements.append(.init(304, headers: ["Cache-Control": "no-store"]))
        replacements.append(.manual(.original, policy: "no-store", etag: "\"a\""))
    }
    for replacement in replacements {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let store = LibraryStore(root: space.root, scope: scope)
        let owner = StorageOwner()
        let reader = WindowSession(scope: scope, authenticator: owner)
        let peer = WindowSession(scope: scope, authenticator: owner)
        defer {
            reader.close()
            peer.close()
        }
        if scope == .protected {
            try await reader.unlock()
            try await peer.unlock()
        }
        var responses: [LocalPublisher.Reply] = [
            .manual(.original, policy: reopening ? "no-cache" : "public", etag: "\"a\"")
        ]
        if !reopening { responses.append(.manual(.inserted, policy: "no-cache", etag: "\"b\"")) }
        let initialCount = responses.count
        responses.append(replacement ?? .init(304))
        responses.append(.init(304))
        let server = try await LocalPublisher.start(responses)
        defer { server.stop() }
        var arrivals = PublisherRequests(server)
        var required = 1
        let beforeView = OSAllocatedUnfairLock(initialState: LocalPublisher.Activity?.none)
        let progress: PublisherChecks.Progress = { event in
            guard event == .connecting else { return }
            beforeView.withLock { snapshot in
                if snapshot == nil { snapshot = server.activity }
            }
        }
        defer {
            let snapshot = beforeView.withLock { $0 ?? server.activity }
            arrivals.expectQueuedView(required, initialCount: initialCount, beforeView: snapshot)
        }
        let client = LinkedLibrary(store: store, route: server.route)
        let first = try await reader.openLink(
            PublisherURL("https://manuals.example.com/current"), using: client)
        let document = first.reading.document
        let grant = try peer.permit()
        required = initialCount
        if !reopening { _ = try await client.check(document, permit: grant) }
        let open: @MainActor () async throws -> Void
        switch view {
        case .reopen, .reconnect:
            open = {
                try await peer.openLinked(
                    document, using: client, reconnecting: view == .reconnect, progress: progress)
            }
        case .saved, .savedAfterMoving:
            let offer = try #require(try await peer.reviewSavedUpdate(document, in: store))
            open = {
                try await peer.acceptSavedUpdate(
                    offer, using: client, resolution: .beginning, progress: progress)
            }
        case .displayed:
            let choice = try #require(try await reader.revisionChoices(in: store).first)
            open = {
                try await reader.activate(choice, using: client, resolution: .beginning, progress: progress)
            }
        }
        let permit = try (view == .displayed ? peer : reader).permit()
        let pause = CheckPause()
        defer { pause.resume() }
        let background = Task { try await client.check(document, permit: permit, progress: pause.stop) }
        try await observeCheck { pause.waiting }
        let queued = Task { try await open() }
        try await observeCheck { await store.checks.waitingReaders(for: document) == 1 }
        #expect(server.requests.count == initialCount)
        if view == .savedAfterMoving {
            try await reader.showPage(1, at: SourcePosition(page: 1, offset: 334))
            try await store.save(reader.captureProgress(.focusedNavigation))
        }
        required += 1
        pause.resume()
        _ = try await background.value
        if replacement == nil && view != .savedAfterMoving {
            required += 1
            try await queued.value
            #expect(server.requests.count == initialCount + 2)
        } else {
            await #expect(throws: ReadingError.stale) { try await queued.value }
            #expect(server.requests.count == initialCount + 1)
            #expect(try reader.perform(.inspect).revision == first.reading.revision)
        }
        #expect(try await store.item(document, permit: grant).lastFailure == nil)
    }
}

private enum ViewNavigation: Sendable, CaseIterable, Equatable {
    case queued
    case before(StopPoint)
    case redraw

    static let allCases: [Self] = [
        .queued, .before(.connecting), .before(.resolved), .before(.redirect), .before(.retry), .redraw,
    ]
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], ViewNavigation.allCases) @MainActor
private func navigatingRetiresOnlyTheDisplayedUpdateBeforeItsPublisherRequest(
    scope: Protection, navigation: ViewNavigation
) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: scope)
    let owner = StorageOwner()
    let reader = WindowSession(scope: scope, authenticator: owner)
    let peer = WindowSession(scope: scope, authenticator: owner)
    defer {
        reader.close()
        peer.close()
    }
    if scope == .protected {
        try await reader.unlock()
        try await peer.unlock()
    }
    var replies: [LocalPublisher.Reply] = [
        .manual(.original, policy: "public", etag: "\"a\""),
        .manual(.inserted, policy: "no-cache", etag: "\"b\""), .init(304),
    ]
    if navigation == .before(.redirect) { replies.append(.init(302, headers: ["Location": "/latest"])) }
    if navigation == .before(.retry) { replies.append(.init(304, headers: ["ETag": "\"mismatch\""])) }
    replies.append(.manual(.inserted, policy: "no-cache", etag: "\"b\""))
    let server = try await LocalPublisher.start(replies)
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let first = try await reader.openLink(
        PublisherURL("https://manuals.example.com/current"), using: client
    ).reading
    let document = first.document
    let grant = try peer.permit()
    _ = try await client.check(document, permit: grant)
    let choice = try #require(try await reader.revisionChoices(in: store).first)
    let pause = CheckPause()
    defer { pause.resume() }
    let check = Task { try await client.check(document, permit: grant, progress: pause.stop) }
    defer { check.cancel() }
    try await observeCheck { pause.waiting }
    let stop: StopPoint = if case .before(let point) = navigation { point } else { .connecting }
    let route = ConsentRoute(server.route, at: stop)
    defer { route.pause.resume() }
    let viewer = LinkedLibrary(store: store, route: route)
    let answer = Task {
        try await reader.activate(choice, using: viewer, resolution: .beginning, progress: route.progress)
    }
    defer { answer.cancel() }
    try await observeCheck { await store.checks.waitingReaders(for: document) == 1 }
    if case .before = navigation {
        pause.resume()
        try await observeCheck { route.pause.waiting }
    }
    if navigation == .redraw {
        _ = try reader.perform(.move(revision: first.revision, to: first.anchor))
    } else {
        // An intentional jump can land on the very same character.
        try await reader.showPage(first.anchor.page, at: first.anchor)
    }
    pause.resume()
    route.pause.resume()
    #expect(try await check.value == .unchanged)
    if navigation == .redraw {
        #expect(try await answer.value == .displayed(choice.id))
        #expect(server.requests.count == 4)
    } else {
        await #expect(throws: CancellationError.self) { try await answer.value }
        let hadFirstRequest = navigation == .before(.redirect) || navigation == .before(.retry)
        #expect(server.requests.count == (hadFirstRequest ? 4 : 3))
        #expect(try reader.perform(.inspect).revision == first.revision)
        #expect(try await store.item(document, permit: grant).revision == first.revision)
    }
    // A view still queued behind a peer has no attempt of its own to interrupt.
    let status = try await store.item(document, permit: grant)
    #expect(!status.isCheckingPublisher)
    if case .before = navigation {
        #expect(status.lastFailure == .interrupted)
    } else {
        #expect(status.lastFailure == nil)
    }
}

@Test(.libraryFixture) @MainActor
func removingLinkStopsThisPublishersActiveAndQueuedChecksAndRejectsLateTransfers() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let server = try await LocalPublisher.start(Array(repeating: .manual(.inserted), count: 6))
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let session = WindowSession(scope: .ordinary)
    defer { session.close() }
    let permit = try session.permit()
    let id = try await store.saveTestManual(.original, response: dates.response("public"), permit: permit)
        .item.id
    let other = try await store.saveTestManual(.original, response: dates.response("public"), permit: permit)
        .item.id
    let pause = CheckPause()
    defer { pause.resume() }
    let active = Task { try await client.check(id, permit: permit, progress: pause.stop) }
    try await observeCheck { pause.waiting }
    let queued = Task { try await client.check(id, permit: permit, automatic: true) }
    try await observeCheck { await store.checks.subscribers(for: id) == 2 }
    let maintenance = CheckPause()
    defer { maintenance.resume() }
    let removal = Task {
        try await store.checks.whileRemoving(id, permit: permit) {
            await maintenance.stop(.connecting)
        }
    }
    try await observeCheck { maintenance.waiting }
    pause.resume()
    await #expect(throws: CancellationError.self) { try await active.value }
    await #expect(throws: CancellationError.self) { try await queued.value }
    await #expect(throws: StorageFailure.conflict) { try await client.check(id, permit: permit) }
    let view = PublisherChecks.ViewSlot(checks: store.checks)
    await #expect(throws: StorageFailure.conflict) { try await view.wait(for: id, permit: permit) }
    view.finish()
    await #expect(throws: StorageFailure.conflict) {
        try await store.checks.whileRemoving(id, permit: permit) {}
    }
    #expect(server.requests.isEmpty)
    _ = try await client.check(other, permit: permit)
    #expect(server.requests.count == 1)
    maintenance.resume()
    try await removal.value
    _ = try await client.check(id, permit: permit)
    #expect(server.requests.count == 2)
}

@Test @MainActor
func removingLinkDeclinesAnActiveViewOrInvalidPermitAndReleasesAfterFailure() async throws {
    let checks = PublisherChecks()
    let permit = SessionPermit()
    let id = UUID()
    let view = PublisherChecks.ViewSlot(checks: checks)
    try await view.wait(for: id, permit: permit)
    await #expect(throws: StorageFailure.conflict) { try await checks.whileRemoving(id, permit: permit) {} }
    view.finish()
    let other = UUID()
    await #expect(throws: StorageFailure.outOfSpace) {
        try await checks.whileRemoving(other, permit: permit) { throw StorageFailure.outOfSpace }
    }
    try await checks.whileRemoving(other, permit: permit) {}
    permit.revoke()
    await #expect(throws: ReadingError.stale) { try await checks.whileRemoving(other, permit: permit) {} }
}

private enum StopPoint: Sendable, CaseIterable {
    case connecting, resolved, redirect, retry, verifying, explicit
}

private final class ConsentRoute: PublisherRoute {
    let base: FixtureRoute
    let at: StopPoint
    let pause = CheckPause()
    let lookups = OSAllocatedUnfairLock(initialState: 0)

    init(_ base: FixtureRoute, at: StopPoint) {
        self.base = base
        self.at = at
    }

    func socket(for source: PublisherURL, automatic: Bool, permit: SessionPermit) async throws
        -> PublisherSocket
    {
        let index = lookups.withLock { count in
            count += 1
            return count
        }
        let socket = try await base.socket(for: source, automatic: automatic, permit: permit)
        if (at == .resolved && index == 1) || (at == .redirect && index == 2) {
            await pause.stop(.connecting)
        }
        return socket
    }

    func checkPeer(_ address: String?) throws { try base.checkPeer(address) }

    func progress(_ event: TransferProgress) async {
        switch (at, event) {
        case (.connecting, .connecting), (.explicit, .connecting), (.verifying, .verifying):
            await pause.stop(.connecting)
        case (.retry, .connecting) where lookups.withLock({ $0 }) == 1:
            await pause.stop(.connecting)
        default: break
        }
    }
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], StopPoint.allCases) @MainActor
private func crossStoreOptOutStopsAnAutomaticCheckAtEveryDispatchBoundary(scope: Protection, point: StopPoint)
    async throws
{
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: scope)
    let peer = LibraryStore(root: space.root, scope: scope)
    let owner = StorageOwner()
    let reader = WindowSession(scope: scope, authenticator: owner)
    let other = WindowSession(scope: scope, authenticator: owner)
    defer {
        reader.close()
        other.close()
    }
    if scope == .protected {
        try await reader.unlock()
        try await other.unlock()
    }
    let permit = try reader.permit()
    var replies: [LocalPublisher.Reply] = [.manual(.original, etag: "\"a\"")]
    if point == .redirect { replies.append(.init(302, headers: ["Location": "/latest"])) }
    if point == .retry { replies.append(.init(304, headers: ["ETag": "\"mismatch\""])) }
    replies.append(.manual(.inserted, etag: "\"b\""))
    let server = try await LocalPublisher.start(replies)
    defer { server.stop() }
    let source = try PublisherURL("https://manuals.example.com/current")
    let first = try await reader.openLink(source, using: LinkedLibrary(store: store, route: server.route))
        .reading
    let route = ConsentRoute(server.route, at: point)
    defer { route.pause.resume() }
    let client = LinkedLibrary(store: store, route: route)
    let pending = Task {
        try await client.check(
            first.document, permit: permit, automatic: point != .explicit, progress: route.progress)
    }
    defer { pending.cancel() }
    try await observeCheck { route.pause.waiting }
    try await peer.setUpdates(.manualOnly, for: first.document, permit: other.permit())
    if point == .retry || point == .resolved {
        try await peer.setUpdates(.automatic, for: first.document, permit: other.permit())
    }
    route.pause.resume()
    if point == .explicit {
        let result = try await pending.value
        let offer = try #require(try await reader.revisionChoices(in: store).first)
        #expect(result == .candidate(offer.id))
        #expect(server.requests.count == 2)
    } else {
        await #expect(throws: CancellationError.self) { try await pending.value }
        let allowed = (point == .resolved || point == .connecting) ? 1 : 2
        #expect(server.requests.count == allowed)
        if point == .connecting { #expect(route.lookups.withLock { $0 } == 0) }
        if point == .retry { #expect(route.lookups.withLock { $0 } == 1) }
        #expect(try await reader.revisionChoices(in: store).isEmpty)
        #expect(!space.files.contains { $0.pathExtension == "partial" || $0.pathExtension == "policy" })
    }
    #expect(try reader.perform(.read).revision == first.revision)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func switchingOffAutomaticUpdatesInAnotherStoreInterruptsAnIdleConnection(scope: Protection) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let id = p.first.id
    let body = ReferenceManual.pdf(.inserted)
    let server = try await LocalPublisher.start([
        .init(200, headers: ["Content-Type": "application/pdf"], body: body, hold: true),
        .manual(.inserted, etag: "\"b\""),
    ])
    defer { server.stop() }
    let store = p.store
    let client = LinkedLibrary(store: store, route: server.route, timeout: 25)
    let peer = LibraryStore(root: p.space.root, scope: scope, now: { [dates = p.dates] in dates.now })
    let received = OSAllocatedUnfairLock(initialState: false)
    var arrivals = PublisherRequests(server)
    let download = Task {
        try await client.check(id, permit: p.permit, automatic: true) { event in
            if case .receiving(let bytes, _) = event, bytes == body.count { received.withLock { $0 = true } }
        }
    }
    defer { download.cancel() }
    let arrived: Void? = try? await observeCheck { received.withLock { $0 } }
    arrivals.expectAtLeast(1)
    #expect(server.requests.count == 1)
    try #require(arrived != nil, "The fixture must deliver the PDF before stalling")
    try await peer.setUpdates(.manualOnly, for: id, permit: p.reader.permit())
    let stopped: Void? = try? await observeCheck { await store.checks.subscribers(for: id) == 0 }
    try #require(stopped != nil, "The check must stop without waiting for another response byte")
    await #expect(throws: CancellationError.self) { try await download.value }
    #expect(server.requests.count == 1)
    #expect(try await p.reader.revisionChoices(in: peer).isEmpty)
    #expect(!p.space.files.contains { $0.pathExtension == "partial" || $0.pathExtension == "policy" })
    defer { arrivals.expectAtLeast(2) }
    let explicit = try await client.check(id, permit: p.permit)
    let offer = try #require(try await p.reader.revisionChoices(in: peer).first)
    #expect(explicit == .candidate(offer.id) && server.requests.count == 2)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], [false, true]) @MainActor
func removingADownloadInvalidatesAnOlderForegroundRequestWaitingInAnotherStore(
    scope: Protection, joining: Bool
) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: scope)
    let peer = LibraryStore(root: space.root, scope: scope)
    let owner = StorageOwner()
    let a = WindowSession(scope: scope, authenticator: owner)
    let b = WindowSession(scope: scope, authenticator: owner)
    let manager = WindowSession(scope: scope, authenticator: owner)
    defer {
        a.close()
        b.close()
        manager.close()
    }
    if scope == .protected {
        try await a.unlock()
        try await b.unlock()
        try await manager.unlock()
    }
    let server = try await LocalPublisher.start([
        .manual(.original, policy: "no-cache", etag: "\"a\""),
        .manual(.original, policy: "public", etag: "\"b\""),
    ])
    defer { server.stop() }
    let origin = LinkedLibrary(store: store, route: server.route)
    let client = LinkedLibrary(store: peer, route: server.route)
    let input = "https://manuals.example.com/current"
    let one = try LinkDraft(in: a, text: input).submit()
    let two = try LinkDraft(in: b, text: input).submit()
    let first = PublisherChecks.ViewSlot(checks: peer.checks)
    let second = PublisherChecks.ViewSlot(checks: peer.checks)
    try await first.wait(for: UUID(), permit: b.permit())
    defer { first.finish() }
    try await second.wait(for: UUID(), permit: b.permit())
    defer { second.finish() }
    let pause = CheckPause()
    defer { pause.resume() }
    let pending: Task<ReadingSnapshot, any Error>
    let original: ReadingSnapshot
    var arrivals = PublisherRequests(server)
    defer { arrivals.expectAtLeast(1) }
    if joining {
        pending = Task { try await b.openApproved(two, using: client, progress: pause.stop) }
        try await observeCheck { pause.waiting }
        original = try await a.openApproved(one, using: origin)
        pause.resume()
    } else {
        original = try await a.openApproved(one, using: origin)
        pending = Task { try await b.openLinked(original.document, using: client) }
    }
    defer { pending.cancel() }
    let id = original.document
    try await observeCheck { await peer.checks.waitingReaders(for: id) == 1 }
    a.close()
    let entry = try #require(try await store.linkedItems(permit: manager.permit()).first)
    try await manager.confirmRemoval(manager.reviewRemoval(.download, of: entry, in: store))
    first.finish()
    await #expect(throws: ReadingError.stale) { try await pending.value }
    #expect(server.requests.count == 1)
    #expect(!space.files.contains { $0.pathExtension == "body" })
    let detached = try await peer.item(id, permit: b.permit())
    #expect(detached.reuse == .connectionRequired && detached.updates == .manualOnly)
    // Approval given after removal can explicitly restore the same identity.
    defer { arrivals.expectAtLeast(2) }
    let restored = try await b.openLinked(id, using: client)
    #expect(restored.revision == original.revision && server.requests.count == 2)
    #expect(try await peer.item(id, permit: b.permit()).updates == .manualOnly)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], [true, false]) @MainActor
func removingADownloadInvalidatesChecksQueuedInAnotherStore(scope: Protection, automatic: Bool) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let id = p.first.id
    p.reader.close()
    let server = try await LocalPublisher.start([
        .init(302, headers: ["Location": "https://cdn.example.com/guide.pdf"]),
        .manual(.original, etag: "\"restored\""), .manual(.inserted),
    ])
    defer { server.stop() }
    let peer = LibraryStore(root: p.space.root, scope: scope, now: { [dates = p.dates] in dates.now })
    let client = LinkedLibrary(store: peer, route: server.route)
    let held = PublisherChecks.ViewSlot(checks: peer.checks)
    try await held.wait(for: id, permit: p.permit)
    defer { held.finish() }
    let pending = Task { try await client.check(id, permit: p.permit, automatic: automatic) }
    defer { pending.cancel() }
    try await observeCheck { await peer.checks.subscribers(for: id) == 1 }
    let entry = try #require(try await p.store.linkedItems(permit: p.permit).first)
    try await p.manager.confirmRemoval(p.manager.reviewRemoval(.download, of: entry, in: p.store))
    if automatic {
        try await p.store.setUpdates(.automatic, for: id, permit: p.permit)
    }
    let renewed = Task { try await client.check(id, permit: p.permit, automatic: automatic) }
    defer { renewed.cancel() }
    try await observeCheck { await peer.checks.subscribers(for: id) == 2 }
    held.finish()
    var arrivals = PublisherRequests(server)
    defer { arrivals.expectAtLeast(2) }
    await #expect(throws: ReadingError.stale) { try await pending.value }
    #expect(try await renewed.value == .unchanged)
    #expect(server.requests.count == 2 && server.requests.last?.fields["if-none-match"] == nil)
    #expect(try await peer.item(id, permit: p.permit).reuse == .offline)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], [LinkRemoval.Action.download, .link])
@MainActor
func removingALinkOrDownloadCancelsAManualCheckBeforeTheNextRequest(
    scope: Protection, action: LinkRemoval.Action
) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let id = p.first.id
    p.reader.close()
    let server = try await LocalPublisher.start([
        .init(302, headers: ["Location": "/latest"]), .manual(.inserted),
    ])
    defer { server.stop() }
    let peer = LibraryStore(root: p.space.root, scope: scope, now: { [dates = p.dates] in dates.now })
    let route = ConsentRoute(server.route, at: action == .link ? .connecting : .redirect)
    defer { route.pause.resume() }
    let client = LinkedLibrary(store: peer, route: route)
    var arrivals = PublisherRequests(server)
    defer { arrivals.expectAtLeast(action == .link ? 0 : 1) }
    let pending = Task { try await client.check(id, permit: p.permit, progress: route.progress) }
    defer { pending.cancel() }
    try await observeCheck { route.pause.waiting }
    let entry = try #require(try await p.store.linkedItems(permit: p.permit).first)
    try await p.manager.confirmRemoval(p.manager.reviewRemoval(action, of: entry, in: p.store))
    route.pause.resume()
    await #expect(throws: CancellationError.self) { try await pending.value }
    #expect(server.requests.count == (action == .link ? 0 : 1))
    if action == .link { #expect(route.lookups.withLock { $0 == 0 }) }
    #expect(!p.space.files.contains { ["body", "partial", "policy"].contains($0.pathExtension) })
}

@Test(.libraryFixture, arguments: [false, true]) @MainActor
func failedNameLookupIsRecordedAsOffline(automatic: Bool) async throws {
    let p = try await HistoryLibrary()
    defer { p.close() }
    let route = PublicRoute { _, _ in throw LinkFailure.resolutionFailed }
    let client = LinkedLibrary(store: p.store, route: route)
    await #expect(throws: LinkFailure.resolutionFailed) {
        try await client.check(p.first.id, permit: p.permit, automatic: automatic)
    }
    #expect(try await p.store.item(p.first.id, permit: p.permit).lastFailure == .offline)
    #expect(CheckFailure(LinkFailure.nonpublic) == .policy)
}
