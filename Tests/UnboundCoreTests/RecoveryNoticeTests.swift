import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test @MainActor
func recoveryNoticeIsBoundToOneUnlockAndAcknowledgesOnlyReviewedMarkers() async throws {
    let directory = try ScratchSpace()
    defer { try? directory.remove() }
    let dates = TestDates()
    let owner = StorageOwner()
    let reader = WindowSession(scope: .protected, authenticator: owner)
    let other = WindowSession(scope: .protected, authenticator: owner)
    let store = LibraryStore(root: directory.root, scope: .protected)
    await #expect(throws: ReadingError.locked) { try await reader.interruptions(in: store) }
    try await reader.unlock()
    try await other.unlock()
    #expect(try await reader.interruptions(in: store) == nil)
    let first = try await store.saveTestManual(
        .original, response: dates.response("private"),
        permit: reader.permit())
    try await reader.openSaved(first.item.id, from: store)
    try await reader.showPage(2)
    try await store.save(reader.captureProgress(.focusedNavigation))
    try await reader.showPage(3)
    let edit = try reader.captureProgress(.focusedNavigation)
    try await store.markPending(edit)
    let old = try #require(try await reader.interruptions(in: store))
    await #expect(throws: ReadingError.stale) { try await other.acknowledge(old) }
    reader.lock()
    await #expect(throws: ReadingError.locked) { try await reader.acknowledge(old) }
    try await reader.unlock()
    await #expect(throws: ReadingError.stale) { try await reader.acknowledge(old) }
    let fresh = LibraryStore(root: directory.root, scope: .protected)
    let next = try #require(try await reader.interruptions(in: fresh))
    let unrelated = WindowSession(scope: .ordinary)
    await #expect(throws: ReadingError.restricted) { try await unrelated.interruptions(in: store) }
    try await other.openSaved(first.item.id, from: store)
    try await store.markPending(other.captureProgress(.focusedNavigation))
    try await reader.acknowledge(next)
    #expect(try await store.recover(permit: reader.permit()).interrupted == 1)
    let later = try #require(try await other.interruptions(in: fresh))
    try await other.acknowledge(later)
    #expect(try await reader.interruptions(in: fresh) == nil)
    let reopened = try await reader.openSaved(first.item.id, from: fresh, restoring: true)
    #expect(reopened.anchor.page == 2)
}

@Test @MainActor
func recoveryNoticeRejectsAnAlteredMarkerAndRollsBackTheWholeAcknowledgement() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let owner = WindowSession(scope: .ordinary)
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let files = await store.files
    let grant = try owner.permit()
    let first = UUID()
    let second = UUID()
    try CatalogDatabase.transaction(files, .write, permit: grant) { db in
        for id in [first, second] {
            try db.put(Data(UUID().uuidString.utf8), id: id, kind: .recovery)
        }
    }
    let notice = try #require(try await owner.interruptions(in: store))
    try CatalogDatabase.transaction(files, .write, permit: grant) {
        try $0.put(Data(UUID().uuidString.utf8), id: second, kind: .recovery)
    }
    await #expect(throws: StorageFailure.conflict) { try await owner.acknowledge(notice) }
    #expect(try await store.recover(permit: grant).interrupted == 2)
    let updated = try #require(try await owner.interruptions(in: store))
    try await owner.acknowledge(updated)
    #expect(try await owner.interruptions(in: store) == nil)
}

@Test @MainActor
func recoveryNoticeRemembersAQueuedPrivateMoveEvenBeforeAnyWriteStarts() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let dates = TestDates()
    let credentials = StorageOwner()
    let owner = WindowSession(scope: .protected, authenticator: credentials)
    let peer = WindowSession(scope: .protected, authenticator: credentials)
    try await owner.unlock()
    try await peer.unlock()
    let entry = try await store.saveTestManual(
        .original, response: dates.response("private"),
        permit: owner.permit())
    let progress = WindowProgress(session: owner)
    for index in 1...2 {
        try await owner.openSaved(entry.item.id, from: store)
        try progress.begin(in: store)
        try await owner.showPage(index)
        progress.note(.focusedNavigation)
        owner.lock()
        #expect(progress.status == .inactive)
        try await owner.unlock()
        let current = try #require(try await owner.interruptions(in: store))
        if index == 1 {
            let competing = WindowProgress(session: peer)
            try await peer.openSaved(entry.item.id, from: store)
            try competing.begin(in: store)
            try await peer.showPage(3)
            competing.note(.focusedNavigation)
            peer.close()
        }
        try await owner.acknowledge(current)
        #expect((try await owner.interruptions(in: store) != nil) == (index == 1))
    }
    let restored = try await owner.openSaved(entry.item.id, from: store)
    #expect(restored.anchor.page == 0)
}
