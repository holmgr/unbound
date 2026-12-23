import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func firstLinkAndRefreshRejectOverflowWithoutPublishingOrLeavingTheNewBytes(scope: Protection) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let bytes = try await p.size(p.first.revision)
    try await p.apply(bytes)
    _ = try await p.store.pin(p.first.id, enabled: true, permit: p.permit)
    p.dates.advance(600)
    let server = try await LocalPublisher.start([
        .manual(.inserted), .manual(.duplicated), .manual(.original),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: p.store, route: server.route)
    let source = try PublisherURL("https://another.example.com/current")
    await #expect(throws: StorageFailure.downloadLimit) {
        try await p.reader.openLink(source, using: client)
    }
    #expect(try p.reader.perform(.inspect).revision == p.first.revision)
    #expect(try await p.store.linkedDocument(for: source, permit: p.permit) == nil)
    #expect(try await p.store.documentIDs(permit: p.permit) == [p.first.id])
    await #expect(throws: StorageFailure.downloadLimit) {
        try await client.check(p.first.id, permit: p.permit)
    }
    let previous = try await p.store.item(p.first.id, permit: p.permit)
    #expect(previous.revision == p.first.revision && previous.publisher == p.first.revision)
    #expect(
        previous.verifiedAt == p.first.verifiedAt && previous.isPinned
            && previous.lastAttempt > previous.verifiedAt)
    #expect(previous.lastFailure?.rawValue == "downloadLimit")
    #expect(try await p.store.recover(permit: p.permit) == RecoveryReport())
    #expect(p.space.files.filter { $0.pathExtension == "body" }.count == 1)
    #expect(!p.space.files.contains { $0.pathExtension == "partial" })
    #expect(try await client.check(p.first.id, permit: p.permit) == .unchanged)
    let updated = try await p.store.item(p.first.id, permit: p.permit)
    #expect(updated.revision == p.first.revision && updated.isPinned && updated.lastFailure == nil)
    #expect(server.requests.count == 3)
    let fresh = try await p.manager.openSaved(p.first.id, from: p.store)
    #expect(fresh.anchor == SourcePosition(page: 1, offset: 334))
}

@Test(.libraryFixture) @MainActor
func downloadingAnotherLinkUsesEligibleHistoryWithoutRemovingThePinnedDefault() async throws {
    let p = try await HistoryLibrary()
    defer { p.close() }
    let b = try await p.publish(.inserted)
    _ = try await p.store.pin(p.first.id, enabled: true, permit: p.permit)
    let full = try #require(try await p.store.downloadUsage(permit: p.permit).bytes)
    try await p.apply(full)
    let other = try await p.store.saveTestManual(
        .original, response: p.dates.response("public"), permit: p.permit
    ).item
    let record = try await p.store.storedLink(p.first.id, permit: p.permit)
    #expect(record.revisions[p.first.revision]?.body == nil)
    #expect(record.defaultRevision == b && record.pinned)
    #expect(try p.reader.perform(.read).revision == b)
    #expect(try await p.store.item(other.id, permit: p.permit).reuse == .offline)
    #expect(try await p.store.downloadUsage(permit: p.permit).bytes == full)
    #expect(try await p.store.recover(permit: p.permit) == RecoveryReport())
    #expect(try await p.reader.revisionChoices(in: p.store).isEmpty)
}

@Test(.libraryFixture) @MainActor
func publisherAdmissionRetiresOlderSurplusAndNeverDropsADeferredOfferOnFailure() async throws {
    let p = try await HistoryLibrary()
    defer { p.close() }
    let b = try await p.publish(.inserted)
    let c = try await p.publish(.duplicated)
    let d = try await p.publish(.deleted)
    let attempt = try await p.store.prepareRefresh(p.first.id, permit: p.permit)
    let transfer = try await p.store.startResponse(attempt, response: p.dates.response("public"))
    try await p.store.append(ReferenceManual.pdf(.deleted, sentinel: UUID()), to: transfer.ticket)
    guard case .candidate(let e) = try await p.store.finishResponse(transfer) else {
        Issue.record("Expected a new update")
        return
    }
    let first = try await p.store.storedLink(p.first.id, permit: p.permit)
    #expect(first.revisions[b]?.body != nil && first.revisions[c]?.body != nil)
    #expect(
        first.defaultRevision == d && first.publisher == e && first.revisions[p.first.revision]?.body == nil)
    #expect(try await p.store.downloadUsage(permit: p.permit).count == 4)
    let offer = try #require(try await p.reader.revisionChoices(in: p.store).first)
    try await p.reader.later(offer, in: p.store)
    let current = try await p.size(d)
    let pending = try await p.size(offer.id)
    try await p.apply(current + pending)
    await #expect(throws: StorageFailure.downloadLimit) {
        _ = try await p.store.refreshManual(
            p.first.id, .duplicated, response: p.dates.response("public"), permit: p.permit)
    }
    let retained = try #require(try await p.reader.revisionChoices(in: p.store).first)
    #expect(retained.id == offer.id && retained.isDeferred)
    #expect(try await p.store.recover(permit: p.permit) == RecoveryReport())
    #expect(p.space.files.filter { $0.pathExtension == "body" }.count == 2)
}

@Test
func checkFailureSeparatesFullDiskFromDownloadLimitAndOtherStorageFailures() {
    #expect(CheckFailure(StorageFailure.outOfSpace).rawValue == "outOfSpace")
    #expect(CheckFailure(StorageFailure.downloadLimit).rawValue == "downloadLimit")
    #expect(CheckFailure(StorageFailure.unavailable) == .storage)
}
