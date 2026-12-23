import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture, arguments: [StorageCheckpoint.willCommitActivation, .committedActivation])
@MainActor
func cancellationOnEitherSideOfTheCommitKeepsAllThreePointersConsistent(stop: StorageCheckpoint) async throws
{
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(
        root: space.root, scope: .ordinary, now: { dates.now },
        checkpoint: { point in
            if point == stop { withUnsafeCurrentTask { $0?.cancel() } }
        })
    let reader = WindowSession(scope: .ordinary)
    let grant = try reader.permit()
    let item = try await store.saveTestManual(.original, response: dates.response("public"), permit: grant)
        .item
    try await reader.openSaved(item.id, from: store)
    let prior = SourcePosition(page: 1, offset: 334)
    let next = SourcePosition(page: 2, offset: 334)
    try await reader.showPage(1, at: prior)
    try await store.save(reader.captureProgress(.focusedNavigation))
    _ = try await store.refreshManual(item.id, .inserted, response: dates.response("public"), permit: grant)
    let offered = try #require(try await reader.revisionChoices(in: store).first)
    let activation = Task { @MainActor in
        let result = try await reader.activate(offered, in: store)
        #expect(Task.isCancelled)
        return result
    }
    let early = stop == .willCommitActivation
    if early {
        await #expect(throws: CancellationError.self) { try await activation.value }
    } else {
        #expect(try await activation.value == .displayed(offered.id))
    }
    let expected = early ? item.revision : offered.id
    let position = early ? prior : next
    let live = try reader.perform(.read)
    reader.close()
    let reopened = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let fresh = WindowSession(scope: .ordinary)
    let restored = WindowSession(scope: .ordinary, id: reader.id)
    for result in [
        live, try await fresh.openSaved(item.id, from: reopened),
        try await restored.openSaved(item.id, from: reopened, restoring: true),
    ] {
        #expect(result.revision == expected && result.anchor == position)
    }
    fresh.close()
    restored.close()
}

@Test(.libraryFixture) @MainActor
func lateRevocationStillPreventsPublicationAfterADurableWrite() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    try await owner.unlock()
    let grant = try owner.permit()
    let files = ManagedFiles(root: space.root, scope: .protected)
    #expect(throws: ReadingError.stale) {
        try CatalogDatabase.transaction(files, .write, permit: grant, didCommit: grant.revoke) { db in
            try db.put(Data([1, 2]), id: UUID())
            return 42
        }
    }
    owner.close()
}
