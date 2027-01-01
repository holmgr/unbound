import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], [200, 304]) @MainActor
func withdrawalRecoveryPreservesDisplayedMatchesWithoutRevalidatingThem(
    scope: Protection, status: Int
) async throws {
    try await compareRecovered(scope: scope, status: status, same: true)
    try await compareRecovered(scope: scope, status: status, same: false)
}

@MainActor private func compareRecovered(scope: Protection, status: Int, same: Bool) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let id = p.first.id
    let a = p.first.revision
    try await p.manager.openSaved(id, from: p.store)
    try await p.manager.showPage(2)
    try await p.store.save(p.manager.captureProgress(.restoreWindow))
    let first = try await p.store.prepareRefresh(id, permit: p.permit)
    defer { first.activity.finish() }
    _ = try await p.store.validateFixture(first, dates: p.dates, headers: ["Cache-Control": "no-store"])
    let withdrawnAt = p.dates.now
    let renewed = try await p.publish(same ? .original : .inserted)
    let current = try p.reader.originalBytes(for: renewed)
    let old = try p.manager.originalBytes(for: a)
    try #require(renewed != a && (current == old) == same)
    let before = try await p.store.storedLink(id, permit: p.permit)
    try #require(before.defaultRevision == renewed && before.publisher == renewed)
    try #require(before.onlineMatches == nil && before.onlineGeneration == nil)
    try #require(before.revisions[a]?.body == nil && before.revisions[a]?.detached == nil)
    try #require(before.revisions[renewed]?.body != nil)

    p.dates.advance(60)
    let attempt = try await p.store.prepareRefresh(id, permit: p.permit)
    defer { attempt.activity.finish() }
    try await p.store.setCatalogPressure(true)
    await #expect(throws: StorageFailure.outOfSpace) {
        if status == 304 {
            _ = try await p.store.validateFixture(
                attempt, dates: p.dates, headers: ["Cache-Control": "no-store"])
        } else {
            _ = try await p.store.finishOnlineCheck(
                attempt, response: p.dates.response("no-store"), bytes: current)
        }
    }
    try await p.store.setCatalogPressure(false)
    let cold = LibraryStore(root: p.space.root, scope: scope, now: { [dates = p.dates] in dates.now })
    let files = ManagedFiles(root: p.space.root, scope: scope)
    try #require(try files.inventory().policies == [attempt.id])
    let journaled = try await cold.storedLink(id, permit: p.permit)
    let expected = same ? [renewed, a] : [renewed]
    #expect(journaled.onlineMatches == expected)
    #expect(journaled.revisions[a]?.response.policy.verifiedAt == withdrawnAt)
    #expect(journaled.revisions[renewed]?.response.policy.verifiedAt == p.dates.now)
    try #require(journaled.defaultRevision == renewed && journaled.publisher == renewed)
    try #require(journaled.onlineChange == nil && journaled.onlineGeneration == attempt.id)
    try #require(
        journaled.revisions.values.allSatisfy {
            $0.body == nil && $0.detached == nil && $0.title == nil && !$0.response.policy.allowsStorage
        })
    #expect(try await p.manager.linkedItem(in: p.store).hasOnlineUpdate == !same)
    #expect(try await !p.reader.linkedItem(in: p.store).hasOnlineUpdate)
    _ = try await cold.recover(permit: p.permit)
    try #require(try files.inventory().policies.isEmpty)
    let reopened = LibraryStore(root: p.space.root, scope: scope, now: { [dates = p.dates] in dates.now })
    let restored = try await reopened.storedLink(id, permit: p.permit)
    #expect(restored.onlineMatches == expected)
    #expect(restored.publisher == renewed && restored.defaultRevision == renewed)
    #expect(restored.revisions[a]?.response.policy.verifiedAt == withdrawnAt)
    #expect(restored.revisions[renewed]?.response.policy.verifiedAt == p.dates.now)
    #expect(
        restored.revisions.values.allSatisfy {
            $0.body == nil && $0.detached == nil && $0.title == nil && !$0.response.policy.allowsStorage
        })
    #expect(try await p.manager.linkedItem(in: p.store).hasOnlineUpdate == !same)
    #expect(try await !p.reader.linkedItem(in: p.store).hasOnlineUpdate)
    let offer = try #require(try await p.manager.reviewOnlineUpdate(id, in: p.store))
    if same {
        await #expect(throws: ReadingError.stale) { try await p.manager.later(offer) }
    } else {
        try await p.manager.later(offer)
    }
    #expect(try await p.manager.reviewOnlineUpdate(id, in: cold)?.isDeferred == !same)
    #expect(try await p.reader.reviewOnlineUpdate(id, in: cold)?.isDeferred == false)
    #expect(try p.manager.perform(.read).anchor.page == 2 && p.reader.perform(.read).revision == renewed)
    #expect(!p.space.files.contains { $0.pathExtension == "body" })
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], [200, 304]) @MainActor
func withdrawalAtAnotherAddressPreservesAnIndependentPin(scope: Protection, status: Int) async throws {
    for same in [false, true] {
        let p = try await HistoryLibrary(scope)
        defer { p.close() }
        let id = p.first.id
        let a = p.first.revision
        _ = try await p.store.pin(id, enabled: true, permit: p.permit)
        let lifetime = p.store.changes.readingLifetime(for: id, revision: a)
        let anchor = try p.reader.perform(.read).anchor
        let original = try await p.store.storedLink(id, permit: p.permit).revision(a)
        // The current publisher has different bytes. A redirect can therefore
        // supply a separately permitted copy even if it matches the default.
        _ = try await p.publish(.inserted, accept: false)
        let target = try PublisherURL("https://cdn.example.com/another.pdf")
        let advertised = Representation(
            effective: target, headers: ["Cache-Control": "public", "ETag": "\"other\""],
            requested: p.dates.now, received: p.dates.now)
        let edition: ReferenceManual = same ? .original : .deleted
        let result = try await p.store.refreshManual(id, edition, response: advertised, permit: p.permit)
        guard case .candidate(let other) = result else { throw ReadingError.stale }
        let check = try await p.store.prepareRefresh(id, permit: p.permit)
        defer { check.activity.finish() }
        try #require(check.publisher == other && other != a)
        let withdrawn = p.store.changes.readingLifetime(for: id, revision: other)
        p.dates.advance(60)
        let headers = ["Cache-Control": "no-store"]
        let denied = Representation(
            effective: target, headers: headers, requested: p.dates.now, received: p.dates.now)
        try await p.store.setCatalogPressure(true)
        await #expect(throws: StorageFailure.outOfSpace) {
            if status == 304 {
                _ = try await p.store.validateFixture(check, dates: p.dates, headers: headers)
            } else {
                _ = try await p.store.finishOnlineCheck(
                    check, response: denied, bytes: ReferenceManual.pdf(edition))
            }
        }
        try await p.store.setCatalogPressure(false)
        #expect(lifetime.isCurrent && !withdrawn.isCurrent)
        let cold = LibraryStore(root: p.space.root, scope: scope, now: { [dates = p.dates] in dates.now })
        for repaired in [false, true] {
            if repaired { _ = try await cold.recover(permit: p.permit) }
            let record = try await cold.storedLink(id, permit: p.permit)
            let saved = try record.revision(a)
            #expect(saved.body == original.body && saved.response == original.response)
            #expect(record.pinned && record.defaultRevision == a && record.publisher == other)
            #expect(record.revisions[other]?.body == nil && record.onlineChange == p.dates.now)
            #expect(record.onlineMatches == (same ? [other, a] : [other]))
            let item = try await p.reader.linkedItem(in: p.store)
            #expect(item.isPinned && item.reuse == .offline && item.hasOnlineUpdate == !same)
            #expect(try p.reader.perform(.read).anchor == anchor)
        }
        let opened = try await p.manager.openSaved(id, from: cold)
        #expect(opened.revision == a && opened.reopenedOffline)
        #expect(try p.manager.originalBytes(for: a) == ReferenceManual.pdf(.original))
    }
}

@Test(.libraryFixture) @MainActor
func independentMatchesRequireBothTheByteCountAndDigest() async throws {
    let p = try await HistoryLibrary()
    defer { p.close() }
    var record = try await p.store.storedLink(p.first.id, permit: p.permit)
    let a = try record.revision(p.first.revision)
    let receipt = try #require(a.body)
    func addCopy(count: Int, digest: Data) -> UUID {
        let id = UUID()
        record.revisions[id] = StoredRevision(
            id: id, title: nil, response: a.response, body: nil,
            detached: DetachedIdentity(digest: digest, byteCount: count))
        return id
    }
    let copy = addCopy(count: receipt.byteCount, digest: receipt.digest)
    let wrongCount = addCopy(count: receipt.byteCount + 1, digest: receipt.digest)
    let wrongDigest = addCopy(
        count: receipt.byteCount, digest: Data(repeating: 0, count: receipt.digest.count))
    let result = try record.withdraw([a.id], verified: p.dates.now, generation: UUID(), scope: .ordinary)
    #expect(result.displayed == nil && result.bodies == [receipt.id])
    #expect(record.onlineMatches == [a.id, copy])
    for id in [copy, wrongCount, wrongDigest] {
        #expect(record.revisions[id]?.detached != nil && record.revisions[id]?.response == a.response)
    }
}
