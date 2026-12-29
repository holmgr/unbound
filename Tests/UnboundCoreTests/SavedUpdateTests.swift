import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture, arguments: ["no-cache", "max-age=5, must-revalidate"]) @MainActor
func savedUpdateReviewAfterRestartNeverNeedsToDisplayTheExpiredPDF(policy: String) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let server = try await LocalPublisher.start([
        .manual(.original, policy: policy, etag: "\"a\""),
        .manual(.inserted, policy: "no-cache", etag: "\"b\""),
        .init(304),
    ])
    defer { server.stop() }
    let setup = WindowSession(scope: .ordinary)
    let opened = try await setup.openLink(
        PublisherURL("https://manuals.example.com/current"),
        using: LinkedLibrary(store: store, route: server.route)
    ).reading
    let id = opened.document
    try await setup.showPage(1, at: SourcePosition(page: 1, offset: 334))
    try await store.save(setup.captureProgress(.focusedNavigation))
    setup.close()
    dates.advance(500)
    let cold = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let client = LinkedLibrary(store: cold, route: server.route)
    let reader = WindowSession(scope: .ordinary, id: setup.id)
    defer { reader.close() }
    await #expect(throws: ReadingError.restricted) {
        try await reader.openSaved(id, from: cold, restoring: true)
    }
    await #expect(throws: ReadingError.stale) {
        try await reader.openValidated(id, using: client, restoring: true)
    }
    #expect(throws: ReadingError.empty) { try reader.perform(.read) }
    let status = try await cold.item(id, permit: reader.permit())
    #expect(status.revision == opened.revision && status.publisher != opened.revision)
    let pending = try #require(try await reader.reviewSavedUpdate(id, in: cold, restoring: true))
    #expect(pending.id == status.publisher && pending.document == id && !pending.isDeferred)
    #expect(pending.savedPage == 1 && !pending.hasTextContext && !pending.hasPreviousPosition)
    #expect(pending.reuse == .connectionRequired && pending.verifiedAt == dates.now)
    #expect(server.requests.count == 2)
    try await reader.later(pending)
    await #expect(throws: ReadingError.stale) { try await reader.later(pending) }
    #expect(throws: ReadingError.empty) { try reader.perform(.copy) }
    reader.close()
    let restored = WindowSession(scope: .ordinary, id: reader.id)
    defer { restored.close() }
    await #expect(throws: ReadingError.stale) {
        try await restored.openValidated(id, using: client, restoring: true)
    }
    let review = try #require(try await restored.reviewSavedUpdate(id, in: cold, restoring: true))
    #expect(review.id == pending.id && review.isDeferred && review.savedPage == 1)
    #expect(throws: ReadingError.empty) { try restored.perform(.inspect) }
    #expect(try await cold.item(id, permit: restored.permit()).revision == opened.revision)
    #expect(server.requests.map { $0.fields["if-none-match"] } == [nil, "\"a\"", "\"b\""])
}

@Test(.libraryFixture) @MainActor
func savedUpdateReviewIsBoundToOneOpenGrantAndReadingOrder() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let owner = StorageOwner()
    let store = LibraryStore(root: space.root, scope: .protected, now: { dates.now })
    let one = WindowSession(scope: .protected, authenticator: owner)
    let two = WindowSession(scope: .protected, authenticator: owner)
    defer {
        one.close()
        two.close()
    }
    try await one.unlock()
    try await two.unlock()
    let permit = try one.permit()
    let item = try await store.saveTestManual(.original, response: dates.response("public"), permit: permit)
        .item
    let id = item.id
    #expect(try await one.reviewSavedUpdate(id, in: store) == nil)
    try await two.openSaved(id, from: store)
    try await two.showPage(1)
    try await store.save(two.captureProgress(.focusedNavigation))
    _ = try await store.refreshManual(id, .inserted, response: dates.response("public"), permit: permit)
    let first = try #require(try await one.reviewSavedUpdate(id, in: store))
    #expect(first.savedPage == 1 && first.hasTextContext)
    await #expect(throws: ReadingError.stale) { try await two.later(first) }
    try two.perform(.mode(.original))
    try await store.save(two.captureProgress(.focusedPreferences))
    await #expect(throws: ReadingError.stale) { try await one.later(first) }
    let second = try #require(try await one.reviewSavedUpdate(id, in: store))
    try await two.showPage(2)
    try await store.save(two.captureProgress(.focusedNavigation))
    await #expect(throws: ReadingError.stale) { try await one.later(second) }
    let abandoned = try #require(try await one.reviewSavedUpdate(id, in: store))
    #expect(abandoned.savedPage == 2 && !abandoned.isDeferred)
    one.cancelOpen()
    await #expect(throws: ReadingError.stale) { try await one.later(abandoned) }
    let revoked = try #require(try await one.reviewSavedUpdate(id, in: store))
    one.lock()
    try await one.unlock()
    await #expect(throws: ReadingError.stale) { try await one.later(revoked) }
    let current = try #require(try await one.reviewSavedUpdate(id, in: store))
    _ = try await store.refreshManual(id, .deleted, response: dates.response("public"), permit: one.permit())
    await #expect(throws: ReadingError.stale) { try await one.later(current) }
    let replacement = try #require(try await one.reviewSavedUpdate(id, in: store))
    #expect(replacement.id != current.id && !replacement.isDeferred)
    #expect(try two.perform(.read).revision == item.revision)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func offlineReviewOffersSeparateUpdateAndRollbackActionsUntilADecision(scope: Protection) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let id = p.first.id
    _ = try await p.store.refreshManual(
        id, .inserted, response: p.dates.response("max-age=20, must-revalidate"), permit: p.permit)
    let change = try #require(try await p.reader.revisionChoices(in: p.store).first)
    try await p.reader.activate(change, in: p.store, resolution: .beginning)
    let latest = try await p.store.refreshManual(
        id, .deleted, response: p.dates.response("no-cache"), permit: p.permit)
    p.reader.close()
    let reader = WindowSession(scope: scope, id: p.reader.id, authenticator: p.owner)
    defer { reader.close() }
    if scope == .protected { try await reader.unlock() }
    func review() async throws -> SavedUpdate {
        try #require(
            try await reader.reviewSavedUpdate(id, in: p.store, restoring: true, includingPrevious: true))
    }

    let fresh = try await review()
    #expect(fresh.previousVersion == nil && latest == .candidate(fresh.id))
    p.dates.advance(30)
    let pending = try await review()
    let previous = try #require(pending.previousVersion)
    #expect(!pending.isPreviousVersion && pending.reuse == .connectionRequired)
    #expect(previous.id == p.first.revision && previous.isPreviousVersion && previous.reuse == .offline)
    #expect(previous.previousVersion == nil && previous.inspection != pending.inspection)
    #expect(try await p.store.item(id, permit: p.permit).revision == change.id)
    #expect(throws: ReadingError.empty) { try reader.perform(.read) }
    await #expect(throws: ReadingError.stale) { try await p.manager.acceptSavedUpdate(previous) }
    await #expect(throws: ReadingError.stale) { try await reader.later(previous) }
    try await reader.later(pending)
    await #expect(throws: ReadingError.stale) { try await reader.acceptSavedUpdate(previous) }
    let deferred = try await review()
    #expect(deferred.isDeferred && deferred.previousVersion?.isDeferred == false)
    let abandoned = try #require(deferred.previousVersion)
    if scope == .protected {
        reader.lock()
        try await reader.unlock()
    } else {
        reader.cancelOpen()
    }
    await #expect(throws: ReadingError.stale) { try await reader.acceptSavedUpdate(abandoned) }
    let current = try await review()
    let choice = try #require(current.previousVersion)
    let result = try await reader.acceptSavedUpdate(choice, resolution: .beginning)
    #expect(result == .displayed(p.first.revision))
    await #expect(throws: ReadingError.stale) { try await reader.acceptSavedUpdate(current) }
    let status = try await p.store.item(id, permit: p.permit)
    #expect(status.revision == p.first.revision && status.publisher == pending.id)
    let remaining = try #require(try await reader.revisionChoices(in: p.store).first)
    #expect(remaining.id == pending.id && remaining.isDeferred)
    try await p.manager.openSaved(id, from: p.store)
    #expect(try await p.manager.revisionChoices(in: p.store).first?.isDeferred == false)
    _ = try await p.store.refreshManual(
        id, .duplicated, response: p.dates.response("public", etag: "\"d\""), permit: p.permit)
    let superseding = try #require(try await reader.revisionChoices(in: p.store).first)
    #expect(superseding.id != pending.id && !superseding.isDeferred)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func savedReviewChecksForAnAlternativeWhenTheCurrentCopyExpiresDuringVerification(scope: Protection)
    async throws
{
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let id = p.first.id
    _ = try await p.store.refreshManual(
        id, .inserted, response: p.dates.response("max-age=5, must-revalidate"), permit: p.permit)
    let update = try #require(try await p.reader.revisionChoices(in: p.store).first)
    try await p.reader.activate(update, in: p.store, resolution: .beginning)
    let saved = try await p.store.item(id, permit: p.permit)
    try #require(saved.revision == update.id && saved.canPin)
    let clock = TestDates()
    clock.advance(4)
    let store = LibraryStore(
        root: p.space.root, scope: scope,
        now: {
            defer { clock.advance(1) }
            return clock.now
        })
    #expect(try await store.hasOfflineAlternative(for: saved, window: p.manager.id, permit: p.permit))
    #expect(try await store.item(id, permit: p.permit).revision == update.id)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], [true, false]) @MainActor
func savedReviewSkipsAPredecessorExpiringDuringVerification(scope: Protection, pending: Bool)
    async throws
{
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let id = p.first.id
    // A remains usable. Accept B and C while fresh, then let C expire first.
    for (edition, age) in [(ReferenceManual.inserted, 60), (.duplicated, 5)] {
        _ = try await p.store.refreshManual(
            id, edition, response: p.dates.response("max-age=\(age), must-revalidate"), permit: p.permit)
        let change = try #require(try await p.reader.revisionChoices(in: p.store).first)
        try await p.reader.activate(change, in: p.store, resolution: .beginning)
    }
    if pending {
        _ = try await p.store.refreshManual(
            id, .deleted, response: p.dates.response("no-cache"), permit: p.permit)
    }
    let original = try await p.store.storedLink(id, permit: p.permit)
    let b = try #require(original.previousDefaults?.first)
    let clock = TestDates()
    // Advance one second per policy lookup. After inspecting optional D
    // and expired C, B is still usable at 59 seconds, but not after verification.
    clock.advance(pending ? 57 : 58)
    let policy = try original.revision(b).response.policy
    try #require(policy.mayPin(at: clock.now))
    let store = LibraryStore(
        root: p.space.root, scope: scope,
        now: {
            defer { clock.advance(1) }
            return clock.now
        })
    let reader = WindowSession(scope: scope, authenticator: p.owner)
    defer { reader.close() }
    if scope == .protected { try await reader.unlock() }
    let review = try #require(try await reader.reviewSavedUpdate(id, in: store, includingPrevious: true))
    let choice = try #require(review.isPreviousVersion ? review : review.previousVersion)
    #expect(choice.id == p.first.revision && choice.reuse == .offline)
    #expect(review.isPreviousVersion != pending)
    if pending { #expect(review.id == original.publisher && review.reuse == .connectionRequired) }
    #expect(policy.reuse(at: clock.now) == .connectionRequired)
    #expect(throws: ReadingError.empty) { try reader.perform(.read) }
    #expect(try await p.store.storedLink(id, permit: p.permit).defaultRevision == original.defaultRevision)
    let result = try await reader.acceptSavedUpdate(choice, resolution: .beginning)
    #expect(result == .displayed(p.first.revision))
    #expect(try await p.store.storedLink(id, permit: p.permit).publisher == original.publisher)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], [true, false]) @MainActor
func restoredReviewFindsTheRetainedOfflineCopyBehindTwoExpiredDefaults(scope: Protection, online: Bool)
    async throws
{
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let id = p.first.id
    // This window will outlive the original download's retention slot.
    let window = UUID()
    do {
        let earlier = WindowSession(scope: scope, id: window, authenticator: p.owner)
        defer { earlier.close() }
        if scope == .protected { try await earlier.unlock() }
        try await earlier.openSaved(id, from: p.store)
        try await p.store.save(earlier.captureProgress(.restoreWindow))
    }
    let eligible = try await p.publish(.inserted)
    for edition in [ReferenceManual.duplicated, .deleted] {
        _ = try await p.store.refreshManual(
            id, edition, response: p.dates.response("max-age=20, must-revalidate"), permit: p.permit)
        let change = try #require(try await p.reader.revisionChoices(in: p.store).first)
        try await p.reader.activate(change, in: p.store, resolution: .beginning)
    }
    p.dates.advance(30)
    let server = try await LocalPublisher.start([
        .init(
            200, headers: ["Cache-Control": online ? "no-store" : "no-cache"],
            body: ReferenceManual.pdf(.original, sentinel: UUID()))
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: p.store, route: server.route)
    _ = try await client.check(id, permit: p.permit)
    let before = try await p.store.storedLink(id, permit: p.permit)
    try #require(try before.revision(p.first.revision).body == nil)
    try #require(try before.revision(eligible).body != nil)
    let restored = WindowSession(scope: scope, id: window, authenticator: p.owner)
    defer { restored.close() }
    if scope == .protected { try await restored.unlock() }
    let grant = try restored.permit()
    let saved = try await p.store.item(id, permit: grant, restoring: window)
    try #require(saved.revision == p.first.revision && saved.reuse == .connectionRequired)
    #expect(try await p.store.hasOfflineAlternative(for: saved, window: window, permit: grant))
    let review = try #require(
        try await restored.reviewSavedUpdate(id, in: p.store, restoring: true, includingPrevious: true))
    let choice = try #require(review.isPreviousVersion ? review : review.previousVersion)
    #expect(choice.id == eligible && choice.reuse == .offline)
    #expect(throws: ReadingError.empty) { try restored.perform(.read) }
    let result = try await restored.acceptSavedUpdate(choice, resolution: .beginning)
    #expect(result == .displayed(eligible))
    #expect(try p.reader.perform(.read).revision == before.defaultRevision)
    let after = try await p.store.item(id, permit: grant)
    #expect(after.revision == eligible && after.publisher == before.publisher)
    #expect(after.hasOnlineUpdate == online)
    #expect(server.requests.count == 1)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func offlineReviewKeepsThePublisherAndWaitsForConsentWhenTheDefaultExpires(scope: Protection) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let id = p.first.id
    _ = try await p.store.refreshManual(
        id, .inserted, response: p.dates.response("max-age=20, must-revalidate"), permit: p.permit)
    let change = try #require(try await p.reader.revisionChoices(in: p.store).first)
    try await p.reader.activate(change, in: p.store, resolution: .beginning)
    let server = try await LocalPublisher.start([.manual(.deleted, policy: "no-store")])
    defer { server.stop() }
    let client = LinkedLibrary(store: p.store, route: server.route)
    #expect(try await client.check(id, permit: p.permit) == .onlineOnly)
    let online = try #require(try await p.reader.reviewOnlineUpdate(id, in: p.store))
    try await p.reader.later(online)
    p.reader.close()
    let cold = LibraryStore(root: p.space.root, scope: scope, now: { [dates = p.dates] in dates.now })
    let reader = WindowSession(scope: scope, id: p.reader.id, authenticator: p.owner)
    defer { reader.close() }
    if scope == .protected { try await reader.unlock() }
    #expect(try await reader.reviewSavedUpdate(id, in: cold, restoring: true, includingPrevious: true) == nil)
    p.dates.advance(30)
    await #expect(throws: ReadingError.restricted) {
        try await reader.openSaved(id, from: cold, restoring: true)
    }
    let offer = try #require(
        try await reader.reviewSavedUpdate(id, in: cold, restoring: true, includingPrevious: true))
    #expect(offer.id == p.first.revision && offer.choice.action == .rollback && offer.reuse == .offline)
    #expect(try await cold.item(id, permit: reader.permit()).revision == change.id)
    #expect(throws: ReadingError.empty) { try reader.perform(.read) }
    let route = LinkedLibrary(store: cold, route: server.route)
    let result = try await reader.acceptSavedUpdate(offer, using: route, resolution: .beginning)
    #expect(result == .displayed(p.first.revision))
    let selected = try await cold.item(id, permit: reader.permit())
    #expect(
        selected.revision == p.first.revision && selected.hasOnlineUpdate && selected.publisher == change.id)
    #expect(try await reader.reviewOnlineUpdate(id, in: cold)?.isDeferred == true)
    #expect(try await p.manager.reviewOnlineUpdate(id, in: p.store)?.isDeferred == false)
    #expect(server.requests.count == 1)
}

@Test(.libraryFixture, arguments: [false, true]) @MainActor
func offlineReviewRejectsAnExpiredOrMissingBodyBeforeAskingForAPassage(remove: Bool) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    let first = try await store.saveTestManual(
        .original, response: dates.response("max-age=60, must-revalidate"), permit: permit
    ).item
    try await reader.openSaved(first.id, from: store)
    _ = try await store.refreshManual(
        first.id, .inserted, response: dates.response("max-age=10, must-revalidate"), permit: permit)
    let change = try #require(try await reader.revisionChoices(in: store).first)
    try await reader.activate(change, in: store, resolution: .beginning)
    dates.advance(20)
    let other = WindowSession(scope: .ordinary, id: reader.id)
    defer { other.close() }
    reader.close()
    let offer = try #require(
        try await other.reviewSavedUpdate(first.id, in: store, restoring: true, includingPrevious: true))
    #expect(offer.id == first.revision && !offer.hasTextContext)
    if remove {
        let record = try await store.storedLink(first.id, permit: other.permit())
        let body = try #require(record.revisions[first.revision]?.body)
        let files = await store.files
        try files.remove(body.id, staged: false)
    } else {
        dates.advance(40)
    }
    await #expect(throws: ReadingError.restricted) { try await other.acceptSavedUpdate(offer) }
    #expect(
        try await other.reviewSavedUpdate(first.id, in: store, restoring: true, includingPrevious: true)
            == nil)
    #expect(try await store.item(first.id, permit: other.permit()).revision == change.id)
}
