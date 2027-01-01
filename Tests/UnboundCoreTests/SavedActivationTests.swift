import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture, arguments: ["no-cache", "max-age=5, must-revalidate"]) @MainActor
func savedActivationValidatesOnlyTheConsentAndKeepsTheOldCoordinates(policy: String) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let server = try await LocalPublisher.start([
        .manual(.original, policy: policy, etag: "\"a\""),
        .manual(.inserted, policy: "no-cache", etag: "\"b\""),
        .init(304), .init(304),
    ])
    defer { server.stop() }
    let setup = WindowSession(scope: .ordinary)
    var arrivals = PublisherRequests(server)
    defer { arrivals.expectAtLeast(1) }
    let opened = try await setup.openLink(
        PublisherURL("https://manuals.example.com/current"),
        using: LinkedLibrary(store: store, route: server.route)
    ).reading
    let id = opened.document
    let point = SourcePosition(page: 1, offset: 334)
    try await setup.showPage(1, at: point)
    try setup.perform(.mode(.original))
    var style = ReaderStyle()
    style.pointSize = 23
    try setup.perform(.style(style))
    try await store.save(setup.captureProgress(.focusedNavigation))
    setup.close()
    dates.advance(500)
    let cold = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let client = LinkedLibrary(store: cold, route: server.route)
    let reader = WindowSession(scope: .ordinary, id: setup.id)
    defer { reader.close() }
    defer { arrivals.expectAtLeast(2) }
    await #expect(throws: ReadingError.stale) {
        try await reader.openValidated(id, using: client, restoring: true)
    }
    let review = try #require(try await reader.reviewSavedUpdate(id, in: cold, restoring: true))
    #expect(review.savedPage == 1 && !review.hasTextContext)
    #expect(try await reader.acceptSavedUpdate(review, using: client) == .needsChoice(.missing(section: nil)))
    #expect(server.requests.count == 2)
    #expect(throws: ReadingError.empty) { try reader.perform(.read) }
    #expect(try await cold.item(id, permit: reader.permit()).revision == opened.revision)
    await #expect(throws: ReadingError.restricted) {
        try await reader.acceptSavedUpdate(review, resolution: .samePage)
    }
    defer { arrivals.expectAtLeast(3) }
    #expect(
        try await reader.acceptSavedUpdate(review, using: client, resolution: .samePage)
            == .displayed(review.id))
    let reading = try reader.perform(.read)
    #expect(reading.origin == .linked && reading.revision == review.id && reading.anchor.page == 1)
    #expect(reading.style == style && reading.mode == .original)
    #expect(reading.anchor == reading.page.start)
    #expect(try await cold.item(id, permit: reader.permit()).revision == review.id)
    let files = ManagedFiles(root: space.root, scope: .ordinary)
    let saved = try CatalogDatabase.transaction(files, .read, permit: reader.permit()) { try $0.document(id) }
    #expect(saved.history?.departures?[reader.id]?[opened.revision] == point)
    #expect(saved.history?.focused[review.id]?.passage.quote == nil)
    #expect(saved.history?.focused[review.id]?.passage.position == reading.anchor)
    await #expect(throws: ReadingError.stale) {
        try await reader.acceptSavedUpdate(review, using: client, resolution: .beginning)
    }
    let fresh = WindowSession(scope: .ordinary)
    defer { fresh.close() }
    await #expect(throws: ReadingError.restricted) { try await fresh.openSaved(id, from: cold) }
    defer { arrivals.expectAtLeast(4) }
    let validated = try await fresh.openValidated(id, using: client)
    #expect(
        validated.revision == review.id && validated.anchor == reading.anchor && validated.mode == .original)
    #expect(server.requests.map { $0.fields["if-none-match"] } == [nil, "\"a\"", "\"b\"", "\"b\""])
}

@Test(.libraryFixture, arguments: [false, true]) @MainActor
func savedActivationMapsAStoredPassageAfterTheOldBodyGoesMissing(restoring: Bool) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let owner = StorageOwner()
    let store = LibraryStore(root: space.root, scope: .protected, now: { dates.now })
    let setup = WindowSession(scope: .protected, authenticator: owner)
    let peer = WindowSession(scope: .protected, authenticator: owner)
    defer { peer.close() }
    try await setup.unlock()
    try await peer.unlock()
    let first = try await store.saveTestManual(
        .original, response: dates.response("public"), permit: setup.permit()
    ).item
    try await setup.openSaved(first.id, from: store)
    try await peer.openSaved(first.id, from: store)
    let preferred = SourcePosition(page: 1, offset: 334)
    try await setup.showPage(1, at: preferred)
    try await store.save(setup.captureProgress(.focusedNavigation))
    try await setup.showPage(3)
    let passive = try setup.perform(.inspect).anchor
    try await store.save(setup.captureProgress(.restoreWindow))
    setup.close()
    let body = try #require(space.files.first { $0.pathExtension == "body" })
    try FileManager.default.removeItem(at: body)
    _ = try await store.refreshManual(
        first.id, .inserted, response: dates.response("public"), permit: peer.permit())
    let cold = LibraryStore(root: space.root, scope: .protected, now: { dates.now })
    let reader = WindowSession(scope: .protected, id: setup.id, authenticator: owner)
    defer { reader.close() }
    try await reader.unlock()
    await #expect(throws: StorageFailure.notFound) {
        try await reader.openSaved(first.id, from: cold, restoring: restoring)
    }
    let review = try #require(try await reader.reviewSavedUpdate(first.id, in: cold, restoring: restoring))
    let source = restoring ? passive : preferred
    #expect(review.hasTextContext && review.savedPage == source.page)
    #expect(try await reader.acceptSavedUpdate(review) == .displayed(review.id))
    #expect(
        try reader.perform(.inspect).anchor == SourcePosition(page: source.page + 1, offset: source.offset))
    #expect(try peer.perform(.inspect).revision == first.revision)
    #expect(try await reader.destination(in: cold) == .linked(first.id))
    #expect(try await store.item(first.id, permit: peer.permit()).revision == review.id)
}

@Test(.libraryFixture) @MainActor
func savedActivationRejectsSupersessionLockAndAnotherWindowBeforeUsingTheNetwork() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let owner = StorageOwner()
    let server = try await LocalPublisher.start([
        .manual(.original, policy: "no-cache", etag: "\"a\""),
        .manual(.inserted, policy: "no-cache", etag: "\"b\""),
        .manual(.deleted, policy: "no-cache", etag: "\"c\""),
        .init(304, headers: ["Cache-Control": "no-store"]),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let one = WindowSession(scope: .protected, authenticator: owner)
    let two = WindowSession(scope: .protected, authenticator: owner)
    defer {
        one.close()
        two.close()
    }
    try await one.unlock()
    try await two.unlock()
    let first = try await one.openLink(PublisherURL("https://manuals.example.com/current"), using: client)
        .reading
    let id = first.document
    _ = try await client.check(id, permit: one.permit())
    let pending = try #require(try await two.reviewSavedUpdate(id, in: store))
    let other = LinkedLibrary(store: LibraryStore(root: space.root, scope: .protected), route: server.route)
    await #expect(throws: ReadingError.stale) { try await one.acceptSavedUpdate(pending, using: client) }
    await #expect(throws: ReadingError.stale) { try await two.acceptSavedUpdate(pending, using: other) }
    two.lock()
    try await two.unlock()
    await #expect(throws: ReadingError.stale) { try await two.acceptSavedUpdate(pending, using: client) }
    let superseded = try #require(try await two.reviewSavedUpdate(id, in: store))
    let prior = try await two.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    await #expect(throws: ReadingError.stale) { try await two.acceptSavedUpdate(superseded, using: client) }
    #expect(server.requests.count == 2)
    let b = try #require(try await two.reviewSavedUpdate(id, in: store))
    #expect(b.savedPage == nil)
    await #expect(throws: ReadingError.stale) { try await two.acceptSavedUpdate(b, using: client) }
    #expect(try two.perform(.read).revision == prior.revision)
    let c = try #require(try await two.reviewSavedUpdate(id, in: store))
    #expect(b.id != c.id)
    await #expect(throws: ReadingError.restricted) { try await two.acceptSavedUpdate(c, using: client) }
    #expect(try two.perform(.read).revision == prior.revision)
    #expect(try await store.item(id, permit: one.permit()).revision == first.revision)
    #expect(try await two.reviewSavedUpdate(id, in: store) == nil)
    #expect(server.requests.count == 4)
}

@Test(.libraryFixture) @MainActor
func savedActivationHonorsFreshProgressAndAnExplicitAmbiguousChoice() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let original = WindowSession(scope: .ordinary)
    let fresh = WindowSession(scope: .ordinary)
    defer {
        original.close()
        fresh.close()
    }
    let grant = try original.permit()
    let item = try await store.saveTestManual(.original, response: dates.response("public"), permit: grant)
        .item
    try await original.openSaved(item.id, from: store)
    _ = try await store.refreshManual(
        item.id, .duplicated, response: dates.response("public"), permit: grant)
    let empty = try #require(try await fresh.reviewSavedUpdate(item.id, in: store))
    let point = SourcePosition(page: 1, offset: 334)
    let second = SourcePosition(page: 2, offset: 334)
    try await original.showPage(1, at: point)
    try await store.save(original.captureProgress(.focusedNavigation))
    await #expect(throws: ReadingError.stale) { try await fresh.acceptSavedUpdate(empty) }
    let offer = try #require(try await fresh.reviewSavedUpdate(item.id, in: store))
    #expect(try await fresh.acceptSavedUpdate(offer) == .needsChoice(.ambiguous([point, second])))
    #expect(throws: ReadingError.empty) { try fresh.perform(.read) }
    #expect(try await store.item(item.id, permit: grant).revision == item.revision)
    await #expect(throws: ReadingError.invalidPosition) {
        try await fresh.acceptSavedUpdate(offer, resolution: .match(.init(page: 0, offset: 0)))
    }
    #expect(try await fresh.acceptSavedUpdate(offer, resolution: .match(second)) == .displayed(offer.id))
    #expect(try fresh.perform(.read).anchor == second)
    #expect(try original.perform(.read).anchor == point)
}

@Test(.libraryFixture, arguments: [false, true]) @MainActor
func savedActivationDoesNotInventProgressOrClampASavedPage(hasPrior: Bool) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let grant = try reader.permit()
    let item = try await store.saveTestManual(.original, response: dates.response("public"), permit: grant)
        .item
    if hasPrior {
        let writer = WindowSession(scope: .ordinary)
        defer { writer.close() }
        try await writer.openSaved(item.id, from: store)
        try await writer.showPage(3)
        try await store.save(writer.captureProgress(.focusedNavigation))
    }
    _ = try await store.refreshManual(item.id, .deleted, response: dates.response("public"), permit: grant)
    let review = try #require(try await reader.reviewSavedUpdate(item.id, in: store))
    #expect(review.savedPage == (hasPrior ? 3 : nil))
    await #expect(throws: ReadingError.invalidPosition) {
        try await reader.acceptSavedUpdate(review, resolution: .samePage)
    }
    #expect(try await store.item(item.id, permit: grant).revision == item.revision)
    let result = try await reader.acceptSavedUpdate(review, resolution: hasPrior ? .beginning : .automatic)
    #expect(result == .displayed(review.id))
    let reading = try reader.perform(.read)
    #expect(reading.anchor.page == 0 && reading.anchor == reading.page.start)
    let files = ManagedFiles(root: space.root, scope: .ordinary)
    let saved = try CatalogDatabase.transaction(files, .read, permit: grant) { try $0.document(item.id) }
    #expect(saved.history?.departures?[reader.id]?[item.revision]?.page == (hasPrior ? 3 : nil))
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], [true, false]) @MainActor
func removingADownloadInvalidatesSavedAcceptanceAndDeferral(scope: Protection, deferUpdate: Bool) async throws
{
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: scope)
    let peer = LibraryStore(root: space.root, scope: scope)
    let owner = StorageOwner()
    let setup = WindowSession(scope: scope, authenticator: owner)
    let manager = WindowSession(scope: scope, authenticator: owner)
    let reader = WindowSession(scope: scope, id: setup.id, authenticator: owner)
    defer {
        setup.close()
        manager.close()
        reader.close()
    }
    if scope == .protected {
        try await setup.unlock()
        try await manager.unlock()
        try await reader.unlock()
    }
    let server = try await LocalPublisher.start([
        .manual(.original, policy: "no-cache", etag: "\"a\""),
        .manual(.inserted, policy: "no-cache", etag: "\"b\""),
        .manual(.inserted, policy: "no-cache", etag: "\"b\""),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let old = try await setup.openLink(PublisherURL("https://manuals.example.com/current"), using: client)
        .reading
    let id = old.document
    try await setup.showPage(1, at: SourcePosition(page: 1, offset: 334))
    try await store.save(setup.captureProgress(.focusedNavigation))
    setup.close()
    let grant = try manager.permit()
    _ = try await client.check(id, permit: grant)
    let stale = try #require(try await reader.reviewSavedUpdate(id, in: store, restoring: true))
    try #require(stale.savedPage == 1 && !stale.hasTextContext && stale.reuse == .connectionRequired)
    let entry = try #require(try await peer.linkedItems(permit: grant).first)
    try await manager.confirmRemoval(manager.reviewRemoval(.download, of: entry, in: peer))
    if deferUpdate {
        await #expect(throws: ReadingError.stale) { try await reader.later(stale) }
    } else {
        await #expect(throws: ReadingError.stale) {
            try await reader.acceptSavedUpdate(stale, using: client, resolution: .samePage)
        }
    }
    #expect(server.requests.count == 2)
    #expect(!space.files.contains { $0.pathExtension == "body" })
    #expect(try await store.item(id, permit: grant).defaultRevision == old.revision)
    let fresh = try #require(try await reader.reviewSavedUpdate(id, in: store, restoring: true))
    #expect(fresh.id == stale.id && !fresh.isDeferred)
    #expect(
        try await reader.acceptSavedUpdate(fresh, using: client, resolution: .samePage)
            == .displayed(fresh.id))
    #expect(try reader.perform(.read).anchor.page == 1)
    #expect(server.requests.count == 3 && server.requests.last?.fields["if-none-match"] == nil)
}
