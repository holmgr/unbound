import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture, arguments: ["max-age=300", "no-store", "no-cache"]) @MainActor
func returningPublisherReusesTheRetainedRevisionAndAppliesItsNewPolicy(policy: String) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let server = try await LocalPublisher.start([
        .manual(.original, etag: "\"a\""),
        .manual(.inserted, etag: "\"b\""),
        .manual(.original, policy: policy, etag: "\"restored\""),
        .init(304),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    let source = try PublisherURL("https://manuals.example.com/current")
    let first = try await reader.openLink(source, using: client).reading
    let id = first.document
    let point = SourcePosition(page: 1, offset: 334)
    try await reader.showPage(1, at: point)
    try await store.save(reader.captureProgress(.focusedNavigation))
    _ = try await store.pin(id, enabled: true, permit: permit)
    let files = ManagedFiles(root: space.root, scope: .ordinary)
    let original = try CatalogDatabase.transaction(files, .read, permit: permit) { try $0.document(id) }
    let oldRevision = try original.revision(first.revision)
    try #require(original.history?.focused[first.revision]?.passage.quote != nil)
    dates.advance(500)
    let changed = try await client.check(id, permit: permit)
    let deferred = try #require(try await reader.revisionChoices(in: store).first)
    try #require(changed == .candidate(deferred.id))
    try await reader.later(deferred, in: store)
    dates.advance(500)
    let result = try await client.check(id, permit: permit)
    let denied = policy == "no-store"
    let offline = policy == "max-age=300"
    #expect(result == (denied ? .onlineOnly : .unchanged))
    #expect(try reader.perform(.read).anchor == point)
    #expect(try await reader.revisionChoices(in: store).isEmpty)
    await #expect(throws: ReadingError.stale) { try await reader.activate(deferred, in: store) }
    let updated = try CatalogDatabase.transaction(files, .read, permit: permit) { try $0.document(id) }
    #expect(updated.revisions.count == 2 && updated.publisher == first.revision)
    #expect(updated.defaultRevision == first.revision && updated.onlineChange == nil)
    let revision = try updated.revision(first.revision)
    #expect(revision.body?.id == (denied ? nil : oldRevision.body?.id))
    #expect(revision.response.policy.verifiedAt == dates.now)
    #expect((updated.history?.focused[first.revision]?.passage.quote != nil) == offline)
    #expect((updated.history?.windows[reader.id]?.passage.quote != nil) == offline)
    #expect(space.files.filter { $0.pathExtension == "body" }.count == (denied ? 1 : 2))
    #expect(server.requests.map { $0.fields["if-none-match"] } == [nil, "\"a\"", "\"b\""])
    reader.close()
    let cold = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let fresh = WindowSession(scope: .ordinary)
    defer { fresh.close() }
    let status = try await cold.item(id, permit: fresh.permit())
    #expect(status.revision == first.revision && status.publisher == first.revision)
    #expect(status.isPinned == offline && !status.hasOnlineUpdate && status.pinRequested == !denied)
    if offline {
        #expect(try await fresh.openSaved(id, from: cold).anchor == point)
    } else {
        await #expect(throws: ReadingError.restricted) { try await fresh.openSaved(id, from: cold) }
    }
    if denied {
        #expect(status.reuse == .onlineOnly && status.byteCount == 0)
        #expect(try await cold.prepareRefresh(id, permit: fresh.permit()).conditions(for: source).isEmpty)
    } else {
        let next = LinkedLibrary(store: cold, route: server.route)
        #expect(try await fresh.openValidated(id, using: next).anchor == point)
        #expect(server.requests.last?.fields["if-none-match"] == "\"restored\"")
    }
}

@Test(.libraryFixture) @MainActor
func returningPublisherDoesNotRollBackTheAcceptedDefaultOrOtherWindows() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let owner = StorageOwner()
    let store = LibraryStore(root: space.root, scope: .protected, now: { dates.now })
    let first = WindowSession(scope: .protected, authenticator: owner)
    let second = WindowSession(scope: .protected, authenticator: owner)
    defer {
        first.close()
        second.close()
    }
    try await first.unlock()
    try await second.unlock()
    let permit = try first.permit()
    let a = try await store.saveTestManual(.original, response: dates.response("public"), permit: permit).item
    try await first.openSaved(a.id, from: store)
    try await second.openSaved(a.id, from: store)
    let point = SourcePosition(page: 1, offset: 334)
    try await first.showPage(1, at: point)
    try await store.save(first.captureProgress(.focusedNavigation))
    try await second.showPage(2)
    try await store.save(second.captureProgress(.restoreWindow))
    dates.advance(500)
    _ = try await store.refreshManual(a.id, .inserted, response: dates.response("public"), permit: permit)
    let b = try #require(try await first.revisionChoices(in: store).first)
    try #require(try await first.activate(b, in: store) == .displayed(b.id))
    dates.advance(500)
    let result = try await store.refreshManual(
        a.id, .original, response: dates.response("public"), permit: permit)
    #expect(result == .candidate(a.revision))
    #expect(try first.perform(.read).revision == b.id)
    #expect(try second.perform(.read).revision == a.revision)
    #expect(try await second.revisionChoices(in: store).allSatisfy { $0.action != .viewUpdate })
    let restored = try #require(try await first.revisionChoices(in: store).first)
    #expect(restored.id == a.revision && restored.action == .viewUpdate && restored.hasPreviousPosition)
    #expect(space.files.filter { $0.pathExtension == "body" }.count == 2)
    let cold = LibraryStore(root: space.root, scope: .protected, now: { dates.now })
    let fresh = WindowSession(scope: .protected, authenticator: owner)
    defer { fresh.close() }
    try await fresh.unlock()
    let opening = try await fresh.openSaved(a.id, from: cold)
    #expect(opening.revision == b.id && opening.anchor.page == 2)
    #expect(
        try await first.activate(restored, in: store, resolution: .previousPosition) == .displayed(a.revision)
    )
    #expect(try first.perform(.read).anchor == point)
    #expect(try second.perform(.read).anchor.page == 2)
    #expect(try fresh.perform(.read).revision == b.id)
}

@Test(.libraryFixture) @MainActor
func returningPublisherKeepsARestrictedRedirectSeparateFromTheEarlierEffectiveURL() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    let a = try await store.saveTestManual(.original, response: dates.response("public"), permit: permit).item
    _ = try await store.pin(a.id, enabled: true, permit: permit)
    dates.advance(500)
    _ = try await store.refreshManual(a.id, .inserted, response: dates.response("public"), permit: permit)
    let marker = UUID()
    let other = try PublisherURL("https://other.example.com/" + marker.uuidString)
    let response = Representation(
        effective: other, headers: ["Cache-Control": "no-store"], requested: dates.now, received: dates.now)
    let attempt = try await store.prepareRefresh(a.id, permit: permit)
    #expect(attempt.conditions(for: other).isEmpty)
    _ = try await store.finishOnlineCheck(attempt, response: response, bytes: ReferenceManual.pdf(.original))
    let cold = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let status = try await cold.item(a.id, permit: permit)
    #expect(status.hasOnlineUpdate && status.publisher == attempt.publisher && status.isPinned)
    #expect(try await reader.openSaved(a.id, from: cold).revision == a.revision)
    #expect(try !MarkerCheck(marker).detectsFiles(in: space.root))
}

@Test(.libraryFixture) @MainActor
func returningPublisherCanValidateTheDefaultAfterAnUnacceptedNoCacheCandidate() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let server = try await LocalPublisher.start([
        .manual(.original, policy: "no-cache", etag: "\"a\""),
        .manual(.inserted, policy: "no-cache", etag: "\"b\""),
        .manual(.original, policy: "no-cache", etag: "\"a2\""),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let reader = WindowSession(scope: .ordinary)
    let source = try PublisherURL("https://manuals.example.com/current")
    let first = try await reader.openLink(source, using: client).reading
    let point = SourcePosition(page: 1, offset: 334)
    try await reader.showPage(1, at: point)
    try await store.save(reader.captureProgress(.focusedNavigation))
    _ = try await client.check(first.document, permit: reader.permit())
    reader.close()
    let fresh = WindowSession(scope: .ordinary)
    defer { fresh.close() }
    let reading = try await fresh.openValidated(first.document, using: client)
    #expect(reading.anchor == point && reading.revision == first.revision)
    #expect(server.requests.map { $0.fields["if-none-match"] } == [nil, "\"a\"", "\"b\""])
    await #expect(throws: ReadingError.restricted) { try await fresh.openSaved(first.document, from: store) }
}

@Test(.libraryFixture, arguments: [false, true], ["no-store", "no-cache"]) @MainActor
func returningPublisherRevocationPurgesMatchingCopiesInAnEarlierCatalog(use304: Bool, policy: String)
    async throws
{
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    let first = try await store.saveTestManual(.original, response: dates.response("public"), permit: permit)
        .item
    try await reader.openSaved(first.id, from: store)
    try await store.save(reader.captureProgress(.focusedNavigation))
    _ = try await store.pin(first.id, enabled: true, permit: permit)
    dates.advance(500)
    let extra = try await store.saveTestManual(.original, response: dates.response("public"), permit: permit)
        .item
    let files = ManagedFiles(root: space.root, scope: .ordinary)
    // Reproduce two immutable copies of the same publisher representation.
    try CatalogDatabase.transaction(files, .write, permit: permit) { db in
        var record = try db.document(first.id)
        record.revisions[extra.revision] = try db.document(extra.id).revision(extra.revision)
        record.publisher = extra.revision
        try db.remove(extra.id)
        try db.save(record)
    }
    try #require(space.files.filter { $0.pathExtension == "body" }.count == 2)
    let attempt = try await store.prepareRefresh(first.id, permit: permit)
    if use304 {
        _ = try await store.validateFixture(attempt, dates: dates, headers: ["Cache-Control": policy])
    } else if policy == "no-cache" {
        let transfer = try await store.startResponse(attempt, response: dates.response(policy))
        try await store.append(ReferenceManual.pdf(.original), to: transfer.ticket)
        _ = try await store.finishResponse(transfer)
    } else {
        _ = try await store.finishOnlineCheck(
            attempt, response: dates.response(policy), bytes: ReferenceManual.pdf(.original))
    }
    let cold = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let status = try await cold.item(first.id, permit: permit)
    let denied = policy == "no-store"
    #expect(!status.isPinned && status.reuse == (denied ? .onlineOnly : .connectionRequired))
    #expect(!status.hasOnlineUpdate && status.publisher == first.revision)
    #expect(space.files.filter { $0.pathExtension == "body" }.count == (denied ? 0 : 2))
    let record = try CatalogDatabase.transaction(files, .read, permit: permit) { try $0.document(first.id) }
    #expect(record.history?.focused[first.revision]?.passage.quote == nil)
    #expect(
        record.revisions.values.allSatisfy {
            ($0.body == nil) == denied && $0.title == nil && !$0.response.policy.allowsQuotedAnchors
        })
    await #expect(throws: ReadingError.restricted) { try await reader.openSaved(first.id, from: cold) }
}

@Test(.libraryFixture) @MainActor
func returningPublisherKeepsAnyCacheDirectivesOmittedFromThe304OnEachCopy() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    let first = try await store.saveTestManual(
        .original, response: dates.response("no-cache"), permit: permit
    ).item
    let extra = try await store.saveTestManual(.original, response: dates.response("public"), permit: permit)
        .item
    let files = ManagedFiles(root: space.root, scope: .ordinary)
    try CatalogDatabase.transaction(files, .write, permit: permit) { db in
        var record = try db.document(first.id)
        record.revisions[extra.revision] = try db.document(extra.id).revision(extra.revision)
        record.publisher = extra.revision
        try db.remove(extra.id)
        try db.save(record)
    }
    dates.advance(500)
    let attempt = try await store.prepareRefresh(first.id, permit: permit)
    _ = try await store.validateFixture(attempt, dates: dates)
    let record = try CatalogDatabase.transaction(files, .read, permit: permit) { try $0.document(first.id) }
    #expect(try record.revision(first.revision).response.policy.reuse(at: dates.now) == .connectionRequired)
    #expect(try record.revision(extra.revision).response.policy.reuse(at: dates.now) == .offline)
    await #expect(throws: ReadingError.restricted) { try await reader.openSaved(first.id, from: store) }
}
