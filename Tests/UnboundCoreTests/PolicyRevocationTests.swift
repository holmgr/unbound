import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(arguments: [true, false])
@MainActor
func noStoreRevokesPreparedViewsAndQuotesEvenWhenBodyRemovalFails(matching304: Bool) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let grant = try reader.permit()
    let marker = UUID()
    let response = Representation(
        effective: try PublisherURL("https://cdn.example.com/" + marker.uuidString),
        headers: ["ETag": "\"v1\""], requested: dates.now, received: dates.now)
    let id = try await store.saveTestManual(.original, response: response, permit: grant).item.id
    try await reader.openSaved(id, from: store)
    try await reader.showPage(1, at: SourcePosition(page: 1, offset: 334))
    try await store.save(reader.captureProgress(.focusedNavigation))
    _ = try await store.pin(id, enabled: true, permit: grant)
    let pending = try await store.reopen(id, permit: grant)
    let attempt = try await store.prepareRefresh(id, permit: grant)
    let body = try #require(space.files.first { $0.pathExtension == "body" })
    let manager = FileManager.default
    let displaced = space.root.appending(component: "displaced")
    try manager.moveItem(at: body, to: displaced)
    try manager.createDirectory(at: body, withIntermediateDirectories: false)
    dates.advance(10)
    await #expect(throws: StorageFailure.unavailable) {
        if matching304 {
            return try await store.validateFixture(
                attempt, dates: dates, headers: ["Cache-Control": "no-store"])
        }
        return try await store.finishOnlineCheck(
            attempt, response: dates.response("no-store"), bytes: ReferenceManual.pdf(.original))
    }
    await #expect(throws: ReadingError.restricted) { try await reader.open(pending) }
    try manager.removeItem(at: body)
    try manager.moveItem(at: displaced, to: body)
    let cold = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let status = try await cold.item(id, permit: grant)
    #expect(status.reuse == .onlineOnly && !status.isPinned && status.title == nil && status.byteCount == 0)
    #expect(try await cold.recover(permit: grant).orphans == 1)
    #expect(try !MarkerCheck(marker).detectsFiles(in: space.root))
    let snapshots = try space.files.map { try Data(contentsOf: $0) }
    #expect(snapshots.allSatisfy { $0.range(of: Data("Compare the two readings".utf8)) == nil })
    await #expect(throws: ReadingError.restricted) { try await reader.openSaved(id, from: cold) }
}

@Test(arguments: [Protection.ordinary, .protected]) @MainActor
func onlineWithdrawalOfAnOlderRevisionKeepsTheNewDefaultAndItsPin(scope: Protection) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let id = p.first.id
    let original = p.first.revision
    let newer = try await p.publish(.inserted)
    _ = try await p.store.pin(id, enabled: true, permit: p.permit)
    let attempt = try await p.store.prepareRefresh(id, permit: p.permit)
    p.dates.advance(30)
    let response = try p.dates.response("no-store")
    #expect(
        try await p.store.finishOnlineCheck(
            attempt, response: response, bytes: ReferenceManual.pdf(.original)) == .onlineOnly)
    let record = try await p.store.storedLink(id, permit: p.permit)
    #expect(record.defaultRevision == newer && record.publisher == original && record.pinned)
    #expect(record.onlineChange == response.policy.verifiedAt && record.onlineGeneration == attempt.id)
    #expect(record.refreshID == nil && record.lastFailure == nil && record.deferred == nil)
    #expect(record.history?.focused[original]?.passage.quote == nil)
    #expect(record.revisions[original]?.body == nil && record.revisions[original]?.detached == nil)
    #expect(record.revisions[newer]?.body != nil)
    let pinned = try await p.store.item(id, permit: p.permit)
    #expect(pinned.isPinned && pinned.reuse == .offline && pinned.hasOnlineUpdate)
    #expect(try await p.manager.openSaved(id, from: p.store).revision == newer)
}
