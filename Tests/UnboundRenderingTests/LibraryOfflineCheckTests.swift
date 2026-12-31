import Foundation
import Testing
import UnboundFixtures
import os

@testable import UnboundCore
@testable import UnboundRendering

@Test(.readerFixture) @MainActor
func libraryOfflineCheckVerifiesEveryDefaultWithoutChangingReaderState() async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_798_015_320))
    let now: @Sendable () -> Date = { clock.withLock { $0 } }
    let store = LibraryStore(root: root, scope: .ordinary, now: now)
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    func reply(_ policy: String, _ revision: ReferenceManual = .original) -> LocalPublisher.Reply {
        .init(200, headers: ["Cache-Control": policy], body: ReferenceManual.pdf(revision))
    }
    let fresh = "max-age=3600"
    let ordinaryCount = 24
    let policies =
        Array(repeating: fresh, count: ordinaryCount)
        + ["public", "must-revalidate,max-age=60", fresh, fresh, fresh, fresh]
    let server = try await ReaderFixture.publisher(
        policies.map { reply($0) } + [reply(fresh, .inserted), reply(fresh, .deleted)])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let seed = WindowSession(scope: .ordinary)
    defer { seed.close() }
    let permit = try seed.permit()
    var originals: [LibraryItem] = []
    for (index, _) in policies.enumerated() {
        let source = try PublisherURL("https://manuals.example.com/book-\(index)")
        let open = try await seed.openLink(source, using: client, updates: .manualOnly)
        let id = try #require(open.item?.id)
        if index < policies.count - 1 {
            originals.append(try await store.pin(id, enabled: true, permit: permit))
        }
    }

    let stale = originals[ordinaryCount]
    let timed = originals[ordinaryCount + 1]
    let missing = originals[ordinaryCount + 2]
    let unreadable = originals[ordinaryCount + 3]
    let multiple = originals[ordinaryCount + 4]
    _ = try await client.check(multiple.id, permit: permit)
    let offer = try #require(try await seed.reviewSavedUpdate(multiple.id, in: store))
    let revision = try await seed.acceptSavedUpdate(offer, resolution: .beginning)
    try #require(revision == .displayed(offer.id))
    _ = try await client.check(multiple.id, permit: permit)

    let files = await store.files
    func body(_ item: LibraryItem, revision: UUID) throws -> URL {
        try CatalogDatabase.transaction(files, .read, permit: permit) { db in
            let record = try db.document(item.id)
            let receipt = try #require(record.revision(revision).body)
            return files.path(receipt.id, staged: false)
        }
    }

    let session = WindowSession(scope: .ordinary)
    let reader = ReaderWindow(session: session, defaults: defaults, client: client)
    defer { reader.close() }
    let active = originals[0]
    await reader.checkLibrary()
    let saved = try #require(reader.library.linkedItems.first { $0.id == active.id })
    try await #require(reader.openEntry(saved)).value
    reader.checkFocus { true }
    try await reader.display.go(to: 1)
    try reader.setDimming(true)
    try #require(await reader.finishWrites())
    let reading = try #require(reader.display.reading)

    // Missing and damaged current bodies still have requested pins.
    // The damaged default also has a good prior revision and a newer pending one.
    try FileManager.default.removeItem(at: body(missing, revision: missing.revision))
    let blockedBody = try body(unreadable, revision: unreadable.revision)
    try FileManager.default.removeItem(at: blockedBody)
    try FileManager.default.createSymbolicLink(
        at: blockedBody, withDestinationURL: body(active, revision: active.revision))
    try Data([0]).write(to: body(multiple, revision: offer.id))
    let publisher = try await store.item(multiple.id, permit: permit).publisher
    try #require(publisher != offer.id && publisher != multiple.revision)
    #expect(try FileManager.default.fileExists(atPath: body(multiple, revision: publisher).path))

    func records() throws -> [UUID: Data] {
        try CatalogDatabase.transaction(files, .read, permit: permit) { db in
            try Dictionary(
                uniqueKeysWithValues: db.ids(.document).map { id in
                    (id, try #require(try db.read(id)))
                })
        }
    }
    let before = try records()
    let preferences = defaults.persistentDomain(forName: suite) as NSDictionary?
    let requests = server.requests.count
    let routes = server.activity.routed
    await reader.checkLibrary()
    reader.showLibrary()
    let token = try #require(reader.libraryID)
    try #require(reader.browse(.filter(.local), from: token))
    try #require(reader.browse(.search("Nothing matches"), from: token))
    try #require(reader.library.results.isEmpty)

    let check = reader.library.offlineCheck
    let work = try #require(
        check.start(in: reader.library) { checked in
            #expect(check.phase == .checking(checked: checked, total: originals.count))
        })
    #expect(check.phase == .checking(checked: 0, total: originals.count))
    await work.value
    try #require(check.phase == .finished && check.results.count == originals.count)
    let report = Dictionary(uniqueKeysWithValues: check.results.map { ($0.id, $0) })
    #expect(report[active.id]?.item?.isFresh == true)
    #expect(report[stale.id]?.item?.reuse == .offline && report[stale.id]?.item?.isFresh == false)
    #expect(report[timed.id]?.item?.reuse == .offlineUntil(now().addingTimeInterval(60)))
    #expect(report[missing.id]?.item?.reuse == .connectionRequired)
    #expect(report[unreadable.id] != nil && report[unreadable.id]?.item == nil)
    #expect(report[multiple.id]?.item?.revision == offer.id)
    #expect(report[multiple.id]?.item?.reuse == .connectionRequired)
    #expect(try records() == before)
    #expect(defaults.persistentDomain(forName: suite) as NSDictionary? == preferences)
    #expect(
        reader.display.reading?.revision == reading.revision
            && reader.display.reading?.anchor == reading.anchor)
    #expect(reader.library.source == .local && reader.library.query == "Nothing matches")
    #expect(server.requests.count == requests && server.activity.routed == routes)

    let coldStore = LibraryStore(root: root, scope: .ordinary, now: now)
    let cold = WindowSession(scope: .ordinary)
    defer { cold.close() }
    let coldReading = try await cold.openSaved(active.id, from: coldStore)
    #expect(coldReading.revision == reading.revision && coldReading.anchor == reading.anchor)
    #expect(try await cold.openSaved(stale.id, from: coldStore).revision == stale.revision)
    #expect(try await cold.openSaved(timed.id, from: coldStore).revision == timed.revision)
    await #expect(throws: StorageFailure.notFound) { try await cold.openSaved(missing.id, from: coldStore) }
    await #expect(throws: StorageFailure.corrupt) { try await cold.openSaved(multiple.id, from: coldStore) }
    let oldRevision = try #require(try await cold.reviewSavedUpdate(multiple.id, in: coldStore))
    #expect(oldRevision.id == publisher)
    #expect(server.requests.count == requests && server.activity.routed == routes)

    clock.withLock { $0.addTimeInterval(60) }
    #expect(check.phase == .outdated && check.results.isEmpty)
    await check.start(in: reader.library)?.value
    #expect(check.results.first { $0.id == timed.id }?.item?.reuse == .connectionRequired)
    await #expect(throws: ReadingError.restricted) { try await cold.openSaved(timed.id, from: coldStore) }
    #expect(server.requests.count == requests && server.activity.routed == routes)
}

@MainActor private final class OfflinePause {
    let arrival = AsyncStream<Void>.makeStream()
    private var resume: CheckedContinuation<Void, Never>?

    func suspend() async {
        await withCheckedContinuation {
            resume = $0
            arrival.continuation.yield()
        }
    }

    func release() {
        resume?.resume()
        resume = nil
        arrival.continuation.finish()
    }
}

private enum OfflineInterruption: CaseIterable, Sendable {
    case cancel, dismiss, lock, policy, revision, removal, wake
}

@Test(.readerFixture, arguments: OfflineInterruption.allCases) @MainActor
private func libraryOfflineCheckRejectsLateInspections(_ action: OfflineInterruption) async throws {
    let fixture = try await SavedReader(
        [.init(200, headers: ["Cache-Control": "public"], body: ReferenceManual.pdf(.inserted))],
        scope: action == .lock ? .protected : .ordinary, policy: "max-age=3600")
    defer { fixture.close() }
    let saved = try await fixture.save()
    let reader = try await fixture.cold()
    defer { reader.close() }
    let library = reader.library
    let check = library.offlineCheck
    let store = try #require(library.store)
    let writer = reader.session
    let permit = try writer.permit()
    _ = try await store.pin(saved.document, enabled: true, permit: permit)
    let client = LinkedLibrary(store: store, route: fixture.server.route)
    if action == .revision { _ = try await client.check(saved.document, permit: permit) }
    await reader.checkLibrary()
    reader.showLibrary()
    let token = try #require(reader.libraryID)
    let pause = OfflinePause()
    let scan = try #require(check.start(in: library) { _ in await pause.suspend() })
    defer { pause.release() }
    var events = pause.arrival.stream.makeAsyncIterator()
    _ = await events.next()
    #expect(check.phase == .checking(checked: 0, total: 1))

    let before = fixture.server.requests.count
    switch action {
    case .cancel:
        #expect(reader.closeOfflineCheck(from: token))
        // A new check in this same presentation can finish first.
        await check.start(in: library)?.value
    case .dismiss:
        #expect(reader.dismissLibrary(token))
        #expect(!reader.startOfflineCheck(from: token))
    case .lock:
        writer.lock()
    case .policy:
        try await store.setUpdates(.automatic, for: saved.document, permit: permit)
    case .revision:
        let offer = try #require(try await writer.reviewSavedUpdate(saved.document, in: store))
        #expect(try await writer.acceptSavedUpdate(offer, resolution: .beginning) == .displayed(offer.id))
    case .removal:
        let entry = try #require(library.pinnedLinks.first)
        let removal = try await writer.reviewRemoval(.link, of: entry, in: store)
        try await writer.confirmRemoval(removal)
    case .wake:
        reader.invalidateOfflineCheck(from: token)
    }
    pause.release()
    await scan.value
    switch action {
    case .cancel:
        #expect(check.phase == .finished && check.results.count == 1)
    case .dismiss, .lock:
        #expect(check.phase == .idle && check.results.isEmpty)
    default:
        #expect(check.phase == .outdated && check.results.isEmpty)
    }
    #expect(fixture.server.requests.count == before)
}

@Test(.readerFixture) @MainActor
func libraryOfflineCheckDistinguishesFailedListingsFromAnEmptyPinList() async throws {
    let fixture = try await SavedReader([], policy: "public")
    defer { fixture.close() }
    _ = try await fixture.save()
    let reader = try await fixture.cold()
    defer { reader.close() }
    let store = try #require(reader.library.store)
    let files = await store.files
    let permit = try reader.session.permit()
    let check = reader.library.offlineCheck
    await reader.checkLibrary()
    reader.showLibrary()
    let token = try #require(reader.libraryID)
    #expect(reader.startOfflineCheck(from: token) && check.phase == .noPins)

    let fault = UUID()
    try CatalogDatabase.transaction(files, .write, permit: permit) { try $0.put(Data([0]), id: fault) }
    await reader.checkLibrary()
    #expect(reader.library.linksUnavailable && !reader.library.filesUnavailable)
    #expect(reader.startOfflineCheck(from: token) && check.phase == .listingUnavailable)
    #expect(check.results.isEmpty)
    try CatalogDatabase.transaction(files, .write, permit: permit) { try $0.remove(fault) }
    try CatalogDatabase.transaction(files, .write, permit: permit) {
        try $0.put(Data([0]), id: fault, kind: .local)
    }
    await reader.checkLibrary()
    #expect(!reader.library.linksUnavailable && reader.library.filesUnavailable)
    #expect(reader.startOfflineCheck(from: token) && check.phase == .noPins)
    #expect(fixture.server.requests.count == 1)
}

@Test(.readerFixture, arguments: [false, true]) @MainActor
func libraryOfflineCheckCanWaitForARefreshingLinkedListing(cancel: Bool) async throws {
    let fixture = try await SavedReader([], policy: "public")
    defer { fixture.close() }
    let saved = try await fixture.save()
    let reader = try await fixture.cold()
    defer { reader.close() }
    let library = reader.library
    let store = try #require(library.store)
    _ = try await store.pin(saved.document, enabled: true, permit: reader.session.permit())
    await reader.checkLibrary()
    reader.showLibrary()
    let token = try #require(reader.libraryID)
    let pause = OfflinePause()
    let listing = Task {
        await library.loadRecentFiles { await pause.suspend() }
    }
    defer { pause.release() }
    var events = pause.arrival.stream.makeAsyncIterator()
    _ = await events.next()
    #expect(reader.startOfflineCheck(from: token) && library.offlineCheck.phase == .listingPending)
    let request = try #require(library.offlineCheck.presentationID)
    if cancel { #expect(reader.closeOfflineCheck(from: token)) }
    pause.release()
    await listing.value
    if cancel {
        #expect(library.offlineCheck.phase == .idle)
    } else {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while library.offlineCheck.phase != .finished {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(16))
        }
        #expect(library.offlineCheck.presentationID == request)
        #expect(library.offlineCheck.results.first?.id == saved.document)
    }
    #expect(fixture.server.requests.count == 1)
}

@Test(.readerFixture) @MainActor
func libraryOfflineCheckWithholdsACompletedReportBeforeTheProtectedIdleAlarm() async throws {
    let fixture = try await SavedReader([], scope: .protected, policy: "max-age=3600")
    defer { fixture.close() }
    let saved = try await fixture.save()
    let reader = try await fixture.cold()
    defer { reader.close() }
    let session = reader.session
    session.lock()
    let clock = FixtureWindowClock()
    let protection = WindowProtection(session: session, clock: clock, visible: { true }, cover: {})
    let controller = try #require(protection)
    await controller.unlock()?.value
    let store = try #require(reader.library.store)
    _ = try await store.pin(saved.document, enabled: true, permit: session.permit())
    await reader.checkLibrary()
    let check = reader.library.offlineCheck
    await check.start(in: reader.library)?.value
    let retained = try #require(check.results.first)
    #expect(check.phase == .finished && retained.item != nil)
    clock.advance(.seconds(300), deliver: false)
    #expect(controller.state == .unlocked && !session.isLocked)
    #expect(check.phase == .idle && check.results.isEmpty)
    #expect(retained.item == nil && retained.entry.title == nil && retained.entry.host == nil)
    #expect(fixture.server.requests.count == 1)
}

@Test(
    .readerFixture,
    arguments: [
        (LocalPublisher.Reply(404), CheckFailure.notFound),
        (.init(200, headers: ["Content-Length": "100000"], body: Data("%PDF-1.7".utf8)), .interrupted),
        (.init(200, headers: ["Content-Type": "text/html"], body: Data("login".utf8)), .invalidPDF),
    ])
@MainActor
func libraryOfflineCheckKeepsTheVerifiedPinThroughPublisherFailureAndRetry(
    reply: LocalPublisher.Reply, failure: CheckFailure
) async throws {
    let fixture = try await SavedReader([reply, .init(304)], policy: "public")
    defer { fixture.close() }
    let start = Date(timeIntervalSince1970: 1_798_015_320)
    fixture.clock.withLock { $0 = start }
    let saved = try await fixture.save()
    let reader = try await fixture.cold()
    defer { reader.close() }
    let store = try #require(reader.library.store)
    _ = try await store.pin(saved.document, enabled: true, permit: reader.session.permit())
    await reader.restoreWindow(fixture.window)?.value
    await reader.link.inspect()?.value
    try #require(reader.link.item?.isPinned == true && fixture.server.requests.count == 1)

    fixture.clock.withLock { $0 = start.addingTimeInterval(60) }
    try await #require(reader.link.check()).value
    #expect(reader.link.failure == failure && reader.link.canCheck)
    #expect(reader.link.item?.verifiedAt == start)
    await reader.checkLibrary()
    reader.showLibrary()
    let token = try #require(reader.libraryID)
    let check = reader.library.offlineCheck
    try await #require(check.start(in: reader.library)).value
    let item = try #require(check.results.first?.item)
    #expect(item.isPinned && item.reuse == .offline && item.revision == saved.revision)
    #expect(item.lastFailure == failure && item.verifiedAt == start)
    #expect(fixture.server.requests.count == 2)
    try #require(reader.dismissLibrary(token))
    #expect(
        reader.display.reading?.revision == saved.revision && reader.display.reading?.anchor == saved.anchor)

    let retry = start.addingTimeInterval(120)
    fixture.clock.withLock { $0 = retry }
    try await #require(reader.link.check()).value
    #expect(reader.link.failure == nil && reader.link.item?.verifiedAt == retry)
    #expect(
        reader.display.reading?.revision == saved.revision && reader.display.reading?.anchor == saved.anchor)
    #expect(fixture.server.requests.count == 3)
    #expect(fixture.server.requests.dropFirst().allSatisfy { $0.fields["if-none-match"] == "\"a\"" })
}
