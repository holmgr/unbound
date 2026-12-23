import Foundation
import Testing
import UnboundFixtures
import os

@testable import UnboundCore

struct TestDates: Sendable {
    let time = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_700_000_000))
    var now: Date { time.withLock { $0 } }
    func advance(_ seconds: TimeInterval) { time.withLock { $0.addTimeInterval(seconds) } }

    func response(_ policy: String, etag: String = "\"v1\"") throws -> Representation {
        Representation(
            effective: try PublisherURL("https://cdn.example.com/guide.pdf"),
            headers: ["Cache-Control": policy, "ETag": etag], requested: now, received: now)
    }
}

extension LibraryStore {
    func saveTestManual(
        _ revision: ReferenceManual, response: Representation, permit: SessionPermit,
        sentinel: UUID? = nil
    ) async throws -> InstalledLink {
        let link = try PublisherURL(
            "https://manuals.example.com/current?id=" + (sentinel ?? UUID()).uuidString)
        let pending = try startLink(link, response: response, permit: permit)
        try append(ReferenceManual.pdf(revision, sentinel: sentinel), to: pending.ticket)
        return try await finishLink(pending)
    }
}

@Test(.libraryFixture) @MainActor
func pinAndReopenTheProtectedManualAfterACompleteStoreRestart() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .protected, now: { dates.now })
    let identity = StorageOwner()
    let owner = WindowSession(scope: .protected, authenticator: identity)
    try await owner.unlock()
    let marker = UUID()
    let response = try dates.response("private, max-age=300")
    let entry = try await store.saveTestManual(
        .original, response: response, permit: owner.permit(), sentinel: marker
    ).item
    #expect(entry.host == "manuals.example.com")
    #expect(entry.isFresh && !entry.isPinned)
    #expect(entry.publisher == entry.revision)
    #expect(entry.byteCount > 0)
    #expect(entry.reuse == .offline)
    let pinned = try await store.pin(entry.id, enabled: true, permit: owner.permit())
    #expect(pinned.isPinned)
    let grant = try owner.permit()
    owner.close()
    await #expect(throws: ReadingError.stale) { try await store.item(entry.id, permit: grant) }
    dates.advance(500)
    let coldStore = LibraryStore(root: space.root, scope: .protected, now: { dates.now })
    let cold = WindowSession(scope: .protected, authenticator: identity)
    await #expect(throws: ReadingError.locked) { try await cold.openSaved(entry.id, from: coldStore) }
    let ordinary = WindowSession(scope: .ordinary)
    await #expect(throws: ReadingError.restricted) { try await ordinary.openSaved(entry.id, from: coldStore) }
    try await cold.unlock()
    let reading = try await cold.openSaved(entry.id, from: coldStore)
    #expect(reading.revision == entry.revision)
    #expect(reading.document == entry.id)
    let found = reading.summary.title == marker.uuidString
    #expect(found)
    let status = try await coldStore.item(entry.id, permit: cold.permit())
    #expect(status.isPinned && !status.isFresh)
    #expect(status.verifiedAt == entry.verifiedAt)
    cold.lock()
    let hidden = try !MarkerCheck(marker).detectsFiles(in: space.root)
    #expect(hidden)
}

@Test(.libraryFixture) @MainActor
func independentLibraryFixturesHaveDistinctSourcesEvenWithIdenticalBodiesAndResponses() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let session = WindowSession(scope: .ordinary)
    defer { session.close() }
    let grant = try session.permit()
    let response = try TestDates().response("public")
    let a = try await store.saveTestManual(.original, response: response, permit: grant).item
    let b = try await store.saveTestManual(.original, response: response, permit: grant).item
    let first = try await store.prepareRefresh(a.id, permit: grant)
    let second = try await store.prepareRefresh(b.id, permit: grant)
    #expect(a.id != b.id && a.revision != b.revision)
    #expect(first.source != second.source)
    #expect(first.source.host == second.source.host)
}

@Test(.libraryFixture) @MainActor
func noStoreCannotStartAStageAndRevalidationBlocksReopenAndPinAtExpiry() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let owner = WindowSession(scope: .ordinary)
    let grant = try owner.permit()
    let link = try PublisherURL("https://manuals.example.com/manual")
    await #expect(throws: ReadingError.restricted) {
        try await store.startLink(link, response: dates.response("no-store"), permit: grant)
    }
    #expect(space.files.isEmpty)
    let restricted = try await store.saveTestManual(
        .original, response: dates.response("no-cache"), permit: grant)
    #expect(restricted.item.reuse == .connectionRequired)
    await #expect(throws: ReadingError.restricted) {
        try await owner.openSaved(restricted.item.id, from: store)
    }
    await #expect(throws: ReadingError.restricted) {
        try await store.pin(restricted.item.id, enabled: true, permit: grant)
    }
    let deadline = dates.now.addingTimeInterval(30)
    let expiring = try await store.saveTestManual(
        .original, response: dates.response("max-age=30,must-revalidate"), permit: grant)
    #expect(expiring.item.reuse == .offlineUntil(deadline))
    let reading = try await owner.openSaved(expiring.item.id, from: store)
    _ = try await store.pin(expiring.item.id, enabled: true, permit: grant)
    dates.advance(30)
    let expired = try await store.item(expiring.item.id, permit: grant)
    #expect(expired.reuse == .connectionRequired)
    #expect(expired.pinRequested && !expired.isPinned)
    await #expect(throws: ReadingError.restricted) {
        try await owner.openSaved(expiring.item.id, from: store)
    }
    await #expect(throws: ReadingError.restricted) {
        try await store.pin(expiring.item.id, enabled: true, permit: grant)
    }
    #expect(try owner.perform(.read).revision == reading.revision)
    let retry = try await store.prepareRefresh(expiring.item.id, permit: grant)
    _ = try await store.validateFixture(retry, dates: dates)
    #expect(try await store.item(expiring.item.id, permit: grant).isPinned)
    owner.close()
}

@Test(.libraryFixture) @MainActor
func damagedOrMissingStorageCannotReportOfflineReadyOrBecomePinned() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let owner = WindowSession(scope: .ordinary)
    let permit = try owner.permit()
    let id = try await store.saveTestManual(.original, response: dates.response("public"), permit: permit)
        .item.id
    let body = try #require(space.files.first(where: { $0.pathExtension == "body" }))
    _ = try await store.pin(id, enabled: true, permit: permit)
    try Data([1]).write(to: body)
    #expect(try await !store.item(id, permit: permit).isPinned)
    await #expect(throws: StorageFailure.corrupt) { try await store.pin(id, enabled: true, permit: permit) }
    await #expect(throws: StorageFailure.corrupt) { try await owner.openSaved(id, from: store) }
    #expect(try await store.item(id, permit: permit).reuse == .connectionRequired)
    try FileManager.default.removeItem(at: body)
    await #expect(throws: StorageFailure.notFound) { try await owner.openSaved(id, from: store) }
    #expect(try await store.item(id, permit: permit).reuse == .connectionRequired)
    #expect(throws: ReadingError.empty) { try owner.perform(.inspect) }
    owner.close()
}

@Test(.libraryFixture) @MainActor
func cachedMaterialCannotCrossWindowsOrOutliveItsReuseDeadline() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let owner = WindowSession(scope: .ordinary)
    let other = WindowSession(scope: .ordinary)
    let permit = try owner.permit()
    let entry = try await store.saveTestManual(
        .original, response: dates.response("max-age=20, must-revalidate"), permit: permit)
    let prepared = try await store.reopen(entry.item.id, permit: permit)
    await #expect(throws: ReadingError.stale) { try await other.open(prepared) }
    dates.advance(20)
    await #expect(throws: ReadingError.restricted) { try await owner.open(prepared) }
    #expect(throws: ReadingError.empty) { try owner.perform(.read) }
    owner.close()
    other.close()
}

@Test(.libraryFixture) @MainActor
func discoveryListsOnlyCommittedRecordsInsideTheAuthorizedScope() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let vault = LibraryStore(root: space.root, scope: .protected, now: { dates.now })
    let ordinary = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    let stranger = WindowSession(scope: .protected, authenticator: StorageOwner())
    let normal = WindowSession(scope: .ordinary)
    try await owner.unlock()
    try await stranger.unlock()
    let grant = try owner.permit()
    let entry = try await vault.saveTestManual(.original, response: dates.response("public"), permit: grant)
    let pending = try await vault.startLink(
        PublisherURL("https://example.com/other"), response: dates.response("public"), permit: grant)
    #expect(try await vault.documentIDs(permit: grant) == [entry.item.id])
    #expect(try await ordinary.documentIDs(permit: normal.permit()) == [])
    await #expect(throws: ReadingError.restricted) { try await vault.documentIDs(permit: normal.permit()) }
    await #expect(throws: StorageFailure.corrupt) { try await vault.documentIDs(permit: stranger.permit()) }
    owner.lock()
    await #expect(throws: ReadingError.stale) { try await vault.documentIDs(permit: grant) }
    await vault.cancel(pending.ticket)
    stranger.close()
    normal.close()
}

@Test(.libraryFixture) @MainActor
func unrelatedKeyCannotStartAStageOrAddAnUnreadableDocumentToTheVault() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let identity = StorageOwner()
    let first = WindowSession(scope: .protected, authenticator: identity)
    let other = WindowSession(scope: .protected, authenticator: StorageOwner())
    let same = WindowSession(scope: .protected, authenticator: identity)
    try await first.unlock()
    try await other.unlock()
    try await same.unlock()
    let store = LibraryStore(root: space.root, scope: .protected, now: { dates.now })
    let reopened = LibraryStore(root: space.root, scope: .protected, now: { dates.now })
    let info = try dates.response("public")
    let entry = try await store.saveTestManual(.original, response: info, permit: first.permit())
    let wrong = try other.permit()
    await #expect(throws: StorageFailure.corrupt) {
        let unexpected = try await reopened.begin(permit: wrong)
        await reopened.cancel(unexpected)
    }
    await #expect(throws: StorageFailure.corrupt) {
        _ = try await reopened.saveTestManual(.inserted, response: info, permit: wrong)
    }
    #expect(space.files.filter { $0.pathExtension == "body" }.count == 1)
    #expect(!space.files.contains { $0.pathExtension == "partial" })
    first.lock()
    let grant = try same.permit()
    #expect(try await reopened.recover(permit: grant) == RecoveryReport())
    #expect(try await reopened.documentIDs(permit: grant) == [entry.item.id])
    #expect(try await same.openSaved(entry.item.id, from: reopened).revision == entry.item.revision)
    first.close()
    other.close()
    same.close()
}

@Test(.libraryFixture) @MainActor
func evenAnEmptyProtectedCatalogStaysBoundToItsOriginalKey() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    let stranger = WindowSession(scope: .protected, authenticator: StorageOwner())
    try await owner.unlock()
    try await stranger.unlock()
    let store = LibraryStore(root: space.root, scope: .protected)
    #expect(try await store.documentIDs(permit: owner.permit()).isEmpty)
    await #expect(throws: StorageFailure.corrupt) {
        try await store.recover(permit: stranger.permit())
    }
    #expect(try await store.documentIDs(permit: owner.permit()).isEmpty)
    owner.close()
    stranger.close()
}
