import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

extension LibraryStore {
    func storedLink(_ id: UUID, permit: SessionPermit) throws -> StoredDocument {
        try CatalogDatabase.transaction(files, .read, permit: permit) { try $0.document(id) }
    }

    fileprivate func simulateReclamation(_ id: UUID, permit: SessionPermit) throws {
        let receipt = try CatalogDatabase.transaction(files, .write, permit: permit) { db in
            var record = try db.document(id)
            var revision = try record.revision(record.defaultRevision)
            guard let receipt = revision.body else { throw StorageFailure.notFound }
            revision.detachDownload()
            record.revisions[revision.id] = revision
            try db.save(record)
            return receipt
        }
        try files.remove(receipt.id, staged: false)
    }
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func removedDownloadRecognizesAnIdenticalResponseAndRestoresTheSavedPassage(scope: Protection) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let owner = StorageOwner()
    let store = LibraryStore(root: space.root, scope: scope, now: { dates.now })
    let first = WindowSession(scope: scope, authenticator: owner)
    let fresh = WindowSession(scope: scope, authenticator: owner)
    defer {
        first.close()
        fresh.close()
    }
    if scope == .protected {
        try await first.unlock()
        try await fresh.unlock()
    }
    let item = try await store.saveTestManual(
        .original, response: dates.response("public"), permit: first.permit()
    ).item
    try await first.openSaved(item.id, from: store)
    let target = SourcePosition(page: 1, offset: 334)
    try await first.showPage(1, at: target)
    try await store.save(first.captureProgress(.focusedNavigation))
    first.close()
    let grant = try fresh.permit()
    try await store.simulateReclamation(item.id, permit: grant)
    let cold = LibraryStore(root: space.root, scope: scope, now: { dates.now })
    #expect(try await cold.recover(permit: grant).missing == 0)
    #expect(try await cold.item(item.id, permit: grant).reuse == .connectionRequired)
    let attempt = try await cold.prepareRefresh(item.id, permit: grant)
    #expect(!attempt.mayValidate)
    let result = try await cold.refreshManual(
        item.id, .original, response: dates.response("public", etag: "\"new\""), permit: grant)
    #expect(result == .unchanged)
    let restored = try? await fresh.openSaved(item.id, from: cold)
    #expect(restored?.revision == item.revision)
    #expect(restored?.anchor == target)
    let record = try await cold.storedLink(item.id, permit: grant)
    #expect(record.revisions.count == 1)
    #expect(record.revisions[item.revision]?.detached == nil)
}

@Test(.libraryFixture) @MainActor
func removedDownloadDistinguishesARealChangeAndForgetsMatchingRestrictedContent() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    let item = try await store.saveTestManual(.original, response: dates.response("public"), permit: permit)
        .item
    try await reader.openSaved(item.id, from: store)
    try await reader.showPage(1, at: SourcePosition(page: 1, offset: 334))
    try await store.save(reader.captureProgress(.focusedNavigation))
    try await reader.open(OpenPDF(data: ReferenceManual.pdf(.deleted)))
    try await store.simulateReclamation(item.id, permit: permit)
    let changed = try await store.refreshManual(
        item.id, .inserted, response: dates.response("public"), permit: permit)
    guard case .candidate(let other) = changed else {
        Issue.record("A different revision needs review")
        return
    }
    #expect(other != item.revision)
    let attempt = try await store.prepareRefresh(item.id, permit: permit)
    _ = try await store.finishOnlineCheck(
        attempt, response: dates.response("no-store"), bytes: ReferenceManual.pdf(.original))
    let record = try await store.storedLink(item.id, permit: permit)
    let previous = try record.revision(item.revision)
    #expect(previous.body == nil)
    #expect(previous.detached == nil)
    #expect(previous.title == nil)
    #expect(!previous.response.policy.allowsStorage)
    #expect(record.history?.focused[item.revision]?.passage.quote == nil)
    #expect(record.history?.focused[item.revision]?.passage.position == SourcePosition(page: 1, offset: 334))
    #expect(record.revisions[other]?.body != nil)
}
