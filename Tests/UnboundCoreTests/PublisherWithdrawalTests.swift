import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

private func cachedRow(in store: LibraryStore, permit: SessionPermit) async throws
    -> (RememberedLink, LibraryItem, LibraryPreview)
{
    let row = try #require(try await store.linkedItems(permit: permit).first)
    let inspection = try await store.inspectPreview(row, permit: permit)
    let cover = try #require(inspection.preview)
    let ready =
        cover.image != nil && cover.pageCount == 4 && row.title != nil
        && row.position(verifiedBy: inspection.item) != nil
    try #require(ready)
    return (row, inspection.item, cover)
}

@MainActor private func displayedLink(in session: WindowSession, using client: LinkedLibrary) async throws
    -> (ReadingPresentation, WindowLink, LibraryItem)
{
    let display = ReadingPresentation(session: session)
    try await display.presentCurrent()
    let link = WindowLink(display: display, client: client)
    try await #require(link.attach()).value
    let item = try #require(link.item)
    let ready =
        link.status == .ready && item.reuse == .offline && item.revision == display.reading?.revision
        && display.slice?.revision == item.revision
    try #require(ready)
    return (display, link, item)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], ["no-store", "no-cache"]) @MainActor
func restrictingADifferentRevisionLeavesTheReadableDefaultAvailable(scope: Protection, policy: String)
    async throws
{
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let update = try await p.publish(.inserted, accept: false)
    let (row, item, cover) = try await cachedRow(in: p.store, permit: p.permit)
    try #require(row.revision == p.first.revision && row.revision != update)
    let server = try await LocalPublisher.start([])
    defer { server.stop() }
    let client = LinkedLibrary(store: p.store, route: server.route)
    let (display, monitor, original) = try await displayedLink(in: p.reader, using: client)
    let offered = try #require(monitor.choices.first)
    try #require(offered.id == update && offered.action == .viewUpdate && offered.reuse == .offline)
    let attempt = try await p.store.prepareRefresh(row.id, permit: p.reader.permit())
    defer { attempt.activity.finish() }
    let result = try await p.store.validateFixture(
        attempt, dates: p.dates, headers: ["Cache-Control": policy])
    try #require(result == (policy == "no-store" ? .onlineOnly : .unchanged))
    let unchanged =
        cover.image != nil && cover.pageCount == 4 && row.title != nil
        && row.position(verifiedBy: item) != nil
    #expect(unchanged)
    #expect(try await p.store.item(row.id, permit: p.permit).reuse == .offline)
    #expect(monitor.status == .ready && monitor.item?.reuse == .offline)
    #expect(display.reading?.revision == original.revision && monitor.choices.isEmpty)
    try await #require(monitor.inspect()).value
    if policy == "no-store" {
        #expect(monitor.choices.isEmpty && monitor.onlineUpdate != nil)
    } else {
        #expect(monitor.choices.first?.id == update && monitor.choices.first?.reuse == .connectionRequired)
    }
    #expect(server.requests.isEmpty)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], [304, 200]) @MainActor
func noStoreRevokesCachedRowsBeforePublisherNotification(scope: Protection, status: Int) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let recorded = AsyncStream<StorageCheckpoint>.makeStream()
    let resume = DispatchSemaphore(value: 0)
    let store = LibraryStore(
        root: space.root, scope: scope, now: { dates.now },
        checkpoint: { point in
            guard point == .journaledWithdrawal || point == .recordedOnlinePolicy else { return }
            recorded.continuation.yield(point)
            #expect(resume.wait(timeout: .now() + 5) == .success)
        })
    let owner = StorageOwner()
    let reader = WindowSession(scope: scope, authenticator: owner)
    let peer = WindowSession(scope: scope, authenticator: owner)
    let other = WindowSession(scope: scope, authenticator: owner)
    defer {
        reader.close()
        peer.close()
        other.close()
    }
    if scope == .protected {
        try await reader.unlock()
        try await peer.unlock()
        try await other.unlock()
    }
    let server = try await LocalPublisher.start([
        .manual(.original, policy: "max-age=600", etag: "\"a\""),
        status == 304
            ? .init(304, headers: ["Cache-Control": "no-store"])
            : .manual(.original, policy: "no-store"),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let link = try PublisherURL("https://manuals.example.com/current")
    let opened = try await reader.openLink(link, using: client).reading
    try await store.save(reader.captureProgress(.focusedNavigation))
    let observer = try peer.permit()
    _ = try await store.pin(opened.document, enabled: true, permit: observer)
    let (row, item, cover) = try await cachedRow(in: store, permit: observer)
    try await peer.openSaved(opened.document, from: store)
    let position = SourcePosition(page: 1, offset: 334)
    try await peer.showPage(1, at: position)
    let (display, monitor, pinned) = try await displayedLink(in: peer, using: client)
    let (_, source, original) = try await displayedLink(in: reader, using: client)
    try #require(pinned.isFresh && pinned.lastFailure == nil && pinned.isPinned && pinned.canPin)
    try #require(pinned.revision == opened.revision && pinned.updates == .automatic && original.isPinned)
    let extra = try await store.saveTestManual(
        .original, response: dates.response("max-age=600"), permit: other.permit()
    ).item
    try await other.openSaved(extra.id, from: store)
    let (_, unrelated, _) = try await displayedLink(in: other, using: client)

    let check = Task {
        defer { recorded.continuation.finish() }
        return try await client.check(opened.document, permit: reader.permit())
    }
    defer { check.cancel() }
    var observed: [StorageCheckpoint] = []
    for await point in recorded.stream {
        defer { resume.signal() }
        observed.append(point)
        // The journal already governs new reads, even if the catalog write fails.
        // The store is still busy. Do not await storage or trigger another inspection.
        try peer.validate(observer)
        let showsImage = cover.image != nil
        let showsCount = cover.pageCount != nil
        let showsTitle = row.title != nil
        let showsPosition = row.position(verifiedBy: item) != nil
        #expect(!showsImage)
        #expect(!showsCount)
        #expect(!showsTitle)
        #expect(!showsPosition)
        let current = try peer.perform(.read)
        #expect(current.revision == opened.revision && current.anchor == position)
        #expect(display.slice?.revision == opened.revision && display.reading?.anchor == position)
        #expect(unrelated.status == .ready && unrelated.item?.revision == extra.revision)
        #expect(unrelated.item?.reuse == .offline && unrelated.item?.canPin == true)
        let visible = monitor.item
        let withdrawn = visible == nil || visible?.reuse == .onlineOnly
        let offersPin = visible?.isPinned == true || visible?.canPin == true
        let canCheck = monitor.canCheck
        #expect(monitor.status == .inspecting)
        #expect(withdrawn)
        #expect(!offersPin)
        #expect(!canCheck)
        if point == .recordedOnlinePolicy {
            // Separate windows so one pending setting cannot mask acceptance of the other.
            let acceptedPin = source.change(.pin(false), for: original) != nil
            let acceptedSchedule = monitor.change(.updates(.manualOnly), for: pinned) != nil
            #expect(!acceptedPin)
            #expect(!acceptedSchedule)
        }
    }
    #expect(try await check.value == .onlineOnly)
    #expect(observed == [.journaledWithdrawal, .recordedOnlinePolicy])
    _ = await source.finishSetting()
    _ = await monitor.finishSetting()
    try await #require(monitor.inspect()).value
    #expect(monitor.status == .ready && monitor.item?.reuse == .onlineOnly)
    #expect(try peer.perform(.read).anchor == position && display.reading?.revision == opened.revision)
    let matched = server.requests.count == 2 && server.requests.last?.fields["if-none-match"] == "\"a\""
    #expect(matched)
    let withdrawn = cover.image == nil && cover.pageCount == nil && row.title == nil && row.position == nil
    #expect(withdrawn)
    let unchanged = try reader.perform(.read).revision == opened.revision
    #expect(unchanged)
    let stored = try await store.item(opened.document, permit: observer)
    #expect(stored.reuse == .onlineOnly && !stored.pinRequested)
    #expect(stored.updates == .automatic)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func noStoreWithdrawsTheDisplayedOlderCopyWithoutUnpinningTheNewDefault(scope: Protection) async throws {
    let p = try await HistoryLibrary(scope, policy: "max-age=600")
    defer { p.close() }
    let prior = try await p.manager.openSaved(p.first.id, from: p.store)
    let newer = try await p.publish(.inserted)
    _ = try await p.store.pin(p.first.id, enabled: true, permit: p.permit)
    let server = try await LocalPublisher.start([
        .init(302, headers: ["Location": "https://cdn.example.com/guide.pdf"]),
        .manual(.original, policy: "no-store"),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: p.store, route: server.route)
    let (display, older, saved) = try await displayedLink(in: p.manager, using: client)
    let (_, latest, pinned) = try await displayedLink(in: p.reader, using: client)
    try #require(saved.revision == prior.revision && saved.defaultRevision == newer && !saved.isPinned)
    try #require(pinned.revision == newer && pinned.isPinned && saved.updates == .automatic)
    let rollback = try #require(latest.choices.first)
    try #require(rollback.id == prior.revision && rollback.action == .rollback && rollback.reuse == .offline)
    let attempt = try await p.store.prepareRefresh(p.first.id, permit: p.reader.permit())
    defer { attempt.activity.finish() }
    // The policy has committed, but check() has not delivered the change to either reader.
    let delivery = try await client.request(attempt, conditional: true, automatic: false, progress: { _ in })
    try #require(delivery.result == .onlineOnly)
    let withdrawn = older.item == nil || older.item?.reuse == .onlineOnly
    #expect(withdrawn)
    #expect(latest.status == .ready && latest.item?.revision == newer)
    #expect(latest.item?.isPinned == true && latest.item?.reuse == .offline)
    #expect(latest.choices.isEmpty)
    #expect(try p.manager.perform(.read).revision == prior.revision)
    #expect(display.slice?.revision == prior.revision && display.reading?.anchor == prior.anchor)
    let acceptedSchedule = older.change(.updates(.manualOnly), for: saved) != nil
    #expect(!acceptedSchedule)
    _ = await older.finishSetting()
    try await #require(older.inspect()).value
    #expect(older.item?.reuse == .onlineOnly && older.item?.revision == prior.revision)
    let current = try await p.store.item(p.first.id, permit: p.permit)
    #expect(current.isPinned && current.revision == newer)
    #expect(current.updates == .automatic)
    #expect(server.requests.map { $0.fields["if-none-match"] } == [nil, "\"v1\""])
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], [304, 200]) @MainActor
func revalidationRevokesCachedRowsBeforePublisherNotification(scope: Protection, status: Int) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let (row, item, cover) = try await cachedRow(in: p.store, permit: p.permit)

    let server = try await LocalPublisher.start([
        .init(302, headers: ["Location": "https://cdn.example.com/guide.pdf"]),
        status == 304
            ? .init(304, headers: ["Cache-Control": "no-cache"])
            : .manual(.original, policy: "max-age=0, must-revalidate"),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: p.store, route: server.route)
    let (display, monitor, original) = try await displayedLink(in: p.reader, using: client)
    try #require(original.canPin && monitor.canCheck)
    let attempt = try await p.store.prepareRefresh(row.id, permit: p.reader.permit())
    defer { attempt.activity.finish() }
    // Stop exactly where check() regains control, before it notifies the main actor.
    let delivery = try await client.request(attempt, conditional: true, automatic: false, progress: { _ in })
    try #require(delivery.result == .unchanged)
    try p.manager.validate(p.permit)
    let artworkHidden = cover.image == nil && cover.pageCount == nil
    let metadataHidden = row.title == nil && row.position(verifiedBy: item) == nil
    #expect(artworkHidden)
    #expect(metadataHidden)
    #expect(monitor.status == .inspecting && monitor.item == nil && !monitor.canCheck)
    #expect(display.reading?.revision == original.revision && display.reading?.anchor.page == 1)
    try await #require(monitor.inspect()).value
    #expect(monitor.status == .ready && monitor.item?.reuse == .connectionRequired)
    #expect(monitor.item?.canPin == false && server.requests.count == 2)
    let latest = try #require(try await p.store.linkedItems(permit: p.permit).first)
    let fresh = try await p.store.inspectPreview(latest, permit: p.permit)
    let restricted =
        fresh.item.reuse == .connectionRequired && fresh.preview == nil
        && latest.title == nil && latest.position == nil
    #expect(restricted)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], [false, true]) @MainActor
func withdrawnOnlineEditionIsAnUpdateOnlyForTheOtherReader(scope: Protection, rollback: Bool)
    async throws
{
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let id = p.first.id
    try await p.manager.openSaved(id, from: p.store)
    let b = try await p.publish(.inserted)
    if rollback {
        let peer = WindowSession(scope: scope, authenticator: p.owner)
        defer { peer.close() }
        if scope == .protected { try await peer.unlock() }
        try await peer.openSaved(id, from: p.store)
        let choices = try await peer.revisionChoices(in: p.store)
        let previous = try #require(choices.first { $0.action == .rollback })
        let accepted = try await peer.activate(previous, in: p.store, resolution: .beginning)
        try #require(accepted == .displayed(p.first.revision))
    }

    // One window still displays the edition the publisher is about to withdraw.
    let same = rollback ? p.reader : p.manager
    let other = rollback ? p.manager : p.reader
    try await same.showPage(1)
    try await p.store.save(same.captureProgress(.focusedNavigation))
    let visible = try same.perform(.read)
    try #require(visible.revision == (rollback ? b : p.first.revision))
    let server = try await LocalPublisher.start([])
    defer { server.stop() }
    let client = LinkedLibrary(store: p.store, route: server.route)
    let (display, link, _) = try await displayedLink(in: same, using: client)
    let (_, alternate, _) = try await displayedLink(in: other, using: client)
    let attempt = try await p.store.prepareRefresh(id, permit: p.permit)
    defer { attempt.activity.finish() }
    let response = try p.dates.response("no-store")
    if rollback {
        _ = try await p.store.validateFixture(attempt, dates: p.dates, headers: ["Cache-Control": "no-store"])
    } else {
        _ = try await p.store.finishOnlineCheck(
            attempt, response: response, bytes: ReferenceManual.pdf(.original))
    }
    await link.inspect()?.value
    await alternate.inspect()?.value
    try #require(link.item?.reuse == .onlineOnly && alternate.item?.reuse == .offline)
    #expect(display.reading?.revision == visible.revision && display.reading?.anchor == visible.anchor)
    #expect(link.item?.hasOnlineUpdate == false && link.onlineUpdate == nil)
    #expect(alternate.item?.hasOnlineUpdate == true && alternate.onlineUpdate != nil)

    // The permission for a fresh online fetch does not authorize Later.
    let request = try #require(try await same.reviewOnlineUpdate(id, in: p.store))
    await #expect(throws: ReadingError.stale) { try await same.later(request) }
    try await other.later(#require(alternate.onlineUpdate))
    let cold = LibraryStore(root: p.space.root, scope: scope, now: { [dates = p.dates] in dates.now })
    #expect(try await !same.linkedItem(in: cold).hasOnlineUpdate)
    let saved = try await cold.item(id, permit: p.permit, restoring: same.id)
    #expect(saved.revision == visible.revision && saved.hasOnlineUpdate)
    #expect(try await same.reviewOnlineUpdate(id, in: cold)?.isDeferred == false)
    #expect(try await other.reviewOnlineUpdate(id, in: cold)?.isDeferred == true)

    // A peer fetches the same edition again after the first withdrawal
    // removed its receipt. Only the displayed copy can establish identity.
    let repeatView = try await p.store.prepareRefresh(id, permit: other.permit())
    defer { repeatView.activity.finish() }
    let identical = try same.originalBytes(for: visible.revision)
    _ = try await p.store.finishOnlineCheck(repeatView, response: response, bytes: identical)
    await link.inspect()?.value
    await alternate.inspect()?.value
    #expect(link.item?.hasOnlineUpdate == false && link.onlineUpdate == nil)
    #expect(alternate.item?.hasOnlineUpdate == true && alternate.onlineUpdate != nil)
    let repeated = try #require(try await same.reviewOnlineUpdate(id, in: cold))
    await #expect(throws: ReadingError.stale) { try await same.later(repeated) }
    #expect(try await same.reviewOnlineUpdate(id, in: cold)?.isDeferred == false)
    #expect(try await other.reviewOnlineUpdate(id, in: cold)?.isDeferred == false)

    // A different response at exactly the same instant still belongs to both readers.
    let next = try await p.store.prepareRefresh(id, permit: p.permit)
    defer { next.activity.finish() }
    let marker = UUID()
    _ = try await p.store.finishOnlineCheck(
        next, response: response, bytes: ReferenceManual.pdf(.deleted, sentinel: marker))
    #expect(try await same.linkedItem(in: cold).hasOnlineUpdate)
    #expect(try await other.linkedItem(in: cold).hasOnlineUpdate)
    #expect(try await other.reviewOnlineUpdate(id, in: cold)?.isDeferred == false)
    #expect(try !MarkerCheck(marker).detectsFiles(in: p.space.root))

    // The next online request returns the peer's default. Its withdrawal
    // changes the offer for the reader still on the opposite edition.
    let active = try other.perform(.read)
    let previous = try #require(try await other.reviewOnlineUpdate(id, in: p.store))
    let fresh = try await p.store.prepareRefresh(id, permit: other.permit())
    defer { fresh.activity.finish() }
    let current = try other.originalBytes(for: active.revision)
    _ = try await p.store.finishOnlineCheck(fresh, response: response, bytes: current)
    await link.inspect()?.value
    await alternate.inspect()?.value
    #expect(try await !cold.item(id, permit: p.permit).hasOnlineUpdate)
    #expect(alternate.item?.hasOnlineUpdate == false && alternate.onlineUpdate == nil)
    #expect(link.item?.hasOnlineUpdate == true && link.onlineUpdate != nil)
    #expect(try same.perform(.read).anchor == visible.anchor)
    #expect(try other.perform(.read).anchor == active.anchor)
    await #expect(throws: ReadingError.stale) { try await other.later(previous) }
    let otherOffer = try #require(try await other.reviewOnlineUpdate(id, in: p.store))
    await #expect(throws: ReadingError.stale) { try await other.later(otherOffer) }
    try await same.later(#require(link.onlineUpdate))
    #expect(try await same.reviewOnlineUpdate(id, in: cold)?.isDeferred == true)
    #expect(try await other.reviewOnlineUpdate(id, in: cold)?.isDeferred == false)
    #expect(server.requests.isEmpty)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], [false, true]) @MainActor
func repeatedWithdrawalRequiresALiveReadingInTheSameStore(scope: Protection, otherStore: Bool) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let id = p.first.id
    let bytes = try p.reader.originalBytes(for: p.first.revision)
    let response = try p.dates.response("no-store")
    let first = try await p.store.prepareRefresh(id, permit: p.permit)
    defer { first.activity.finish() }
    _ = try await p.store.finishOnlineCheck(first, response: response, bytes: bytes)
    if !otherStore {
        if scope == .protected { p.reader.lock() } else { p.reader.close() }
    }
    let store = otherStore ? LibraryStore(root: p.space.root, scope: scope) : p.store
    let next = try await store.prepareRefresh(id, permit: p.permit)
    defer { next.activity.finish() }
    _ = try await store.finishOnlineCheck(next, response: response, bytes: bytes)
    let after = try await store.storedLink(id, permit: p.permit)
    #expect(after.onlineMatches == nil && after.onlineChange != nil)
    let revision = try after.revision(p.first.revision)
    #expect(revision.body == nil && revision.detached == nil && revision.title == nil)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func anInterruptedDisplayComparisonCannotIdentifyWithdrawnBytes(scope: Protection) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let id = p.first.id
    let bytes = try p.reader.originalBytes(for: p.first.revision)
    let first = try await p.store.prepareRefresh(id, permit: p.permit)
    defer { first.activity.finish() }
    _ = try await p.store.finishOnlineCheck(first, response: p.dates.response("no-store"), bytes: bytes)
    let next = try await p.store.prepareRefresh(id, permit: p.permit)
    defer { next.activity.finish() }
    let before = try await p.store.changes.displayedMatches(next, comparing: .response(bytes), in: p.store)
    try #require(before.compactMap(\.currentRevision) == [p.first.revision])
    let compare: Task<[DisplayMatch], any Error>
    do {
        SourcePDF.workQueue.suspend()
        defer { SourcePDF.workQueue.resume() }
        compare = Task {
            try await p.store.changes.displayedMatches(next, comparing: .response(bytes), in: p.store)
        }
        await Task {
            if scope == .protected { p.reader.lock() } else { p.reader.close() }
        }.value
    }
    #expect(try await compare.value.isEmpty)
    #expect(try p.manager.permit() === p.permit)
}

@Test(.libraryFixture, arguments: [false, true]) @MainActor
func onlineChangeRemembersOnlyPositiveMatchesAcrossDuplicateAndLegacyRecords(matchesDefault: Bool)
    async throws
{
    let p = try await HistoryLibrary()
    defer { p.close() }
    let b = try await p.publish(.inserted, accept: !matchesDefault)
    var record = try await p.store.storedLink(p.first.id, permit: p.permit)
    if matchesDefault {
        // A window on already withdrawn B has no Check for Changes action.
        _ = try record.withdraw([b], verified: p.dates.now, generation: UUID(), scope: .ordinary)
    }
    let a = try record.revision(p.first.revision)
    let alias = UUID()
    record.revisions[alias] = StoredRevision(
        id: alias, title: nil, response: a.response, body: a.body, detached: nil)
    let receipt = try #require(a.body)
    let matches = try record.matchingBodies(
        at: a.response.effective, digest: receipt.digest, byteCount: receipt.byteCount)
    try #require(Set(matches.map(\.id)) == [a.id, alias])
    _ = try record.withdraw(matches.map(\.id), verified: p.dates.now, generation: UUID(), scope: .ordinary)

    let bytes = try JSONEncoder().encode(record)
    let restored = try JSONDecoder().decode(StoredDocument.self, from: bytes)
    #expect((restored.onlineChange == nil) == matchesDefault)
    for id in [a.id, alias] {
        let copy = try restored.revision(id)
        #expect(copy.body == nil && copy.detached == nil && copy.title == nil)
        #expect(!restored.hasOnlineUpdate(for: id))
    }
    #expect(restored.hasOnlineUpdate(for: b))

    // Older catalogs have no match evidence. Never infer identity from the
    // last publisher pointer and hide a possible new online edition.
    var legacy = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
    legacy.removeValue(forKey: "onlineMatches")
    let prior = try JSONDecoder().decode(
        StoredDocument.self, from: JSONSerialization.data(withJSONObject: legacy))
    #expect(prior.hasOnlineUpdate(for: prior.publisher) && prior.hasOnlineUpdate(for: b))
}
