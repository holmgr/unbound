import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture) @MainActor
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

@Test(.libraryFixture) @MainActor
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

@Test(.libraryFixture) @MainActor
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

@Test(.libraryFixture) @MainActor
func cleanQuitKeepsAnEncryptedWarningForAPrivateEditLockedBeforeItsWorkerStarts() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let credentials = StorageOwner()
    let owner = WindowSession(scope: .protected, authenticator: credentials)
    try await owner.unlock()
    let entry = try await store.saveTestManual(
        .original, response: TestDates().response("private"), permit: owner.permit())
    let id = entry.item.id
    try await owner.openSaved(id, from: store)
    let progress = WindowProgress(session: owner)
    try progress.begin(in: store)
    try await owner.showPage(1)
    progress.note(.focusedNavigation)
    try #require(await progress.flush() == .saved)
    try await owner.showPage(3)
    let grant = try owner.permit()
    progress.note(.focusedNavigation)
    owner.lock()
    #expect(throws: ReadingError.stale) { try grant.check() }
    #expect(progress.status == .inactive && progress.document == nil)
    #expect(store.hasPendingWarnings)
    owner.close()
    #expect(await store.finishWarnings())
    #expect(!store.hasPendingWarnings)
    let fresh = LibraryStore(root: space.root, scope: .protected)
    let session = WindowSession(scope: .protected, id: owner.id, authenticator: credentials)
    defer { session.close() }
    await #expect(throws: ReadingError.locked) { try await session.interruptions(in: fresh) }
    try await session.unlock()
    #expect(try await fresh.recover(permit: session.permit()).interrupted == 1)
    let warning = try #require(try await session.interruptions(in: fresh))
    let reading = try await session.openSaved(id, from: fresh, restoring: true)
    #expect(reading.anchor.page == 1)
    try await session.acknowledge(warning)
    #expect(try await session.interruptions(in: fresh) == nil)
}

@Test(.libraryFixture) @MainActor
func sealedRecoveryCanOnlyAppendOnceToTheAuthenticatedCatalogAndCanRetryUnavailableStorage() async throws {
    let source = try ScratchSpace()
    defer { try? source.remove() }
    let alternate = try ScratchSpace()
    defer { try? alternate.remove() }
    let primary = LibraryStore(root: source.root, scope: .protected)
    let other = LibraryStore(root: alternate.root, scope: .protected)
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    let wrong = WindowSession(scope: .protected, authenticator: StorageOwner())
    defer {
        owner.close()
        wrong.close()
    }
    try await owner.unlock()
    try await wrong.unlock()
    let grant = try owner.permit()
    let marker = UUID()
    #expect(throws: StorageFailure.corrupt) { try primary.identity.warning(for: marker, permit: grant) }
    _ = try await primary.recover(permit: grant)
    _ = try await other.recover(permit: grant)
    #expect(throws: StorageFailure.corrupt) {
        try primary.identity.warning(for: marker, permit: wrong.permit())
    }
    #expect(throws: ReadingError.restricted) {
        try primary.identity.warning(for: marker, permit: SessionPermit())
    }
    let notice = try primary.identity.warning(for: marker, permit: grant)
    owner.lock()
    #expect(throws: ReadingError.stale) { try primary.identity.warning(for: marker, permit: grant) }
    let unrelated = await other.files
    #expect(throws: StorageFailure.conflict) { try notice.append(to: unrelated) }
    let ordinary = ManagedFiles(root: alternate.root, scope: .ordinary)
    #expect(throws: ReadingError.restricted) { try notice.append(to: ordinary) }
    let files = await primary.files
    let database = files.directory.appending(component: "catalog.sqlite")
    let aside = source.root.appending(component: "previous")
    try FileManager.default.moveItem(at: database, to: aside)
    primary.changes.warnings.enqueue(notice, in: primary)
    #expect(await !primary.finishWarnings())
    #expect(primary.hasPendingWarnings && !FileManager.default.fileExists(atPath: database.path))
    try FileManager.default.createSymbolicLink(at: database, withDestinationURL: aside)
    #expect(await !primary.finishWarnings())
    try FileManager.default.removeItem(at: database)
    try FileManager.default.moveItem(at: aside, to: database)
    try FileManager.default.moveItem(at: files.directory, to: aside)
    try FileManager.default.createSymbolicLink(at: files.directory, withDestinationURL: aside)
    #expect(await !primary.finishWarnings())
    try FileManager.default.removeItem(at: files.directory)
    try FileManager.default.moveItem(at: aside, to: files.directory)
    #expect(await primary.finishWarnings())
    #expect(throws: StorageFailure.conflict) { try notice.append(to: files) }
    let hidden = try !MarkerCheck(marker).detectsFiles(in: source.root)
    #expect(hidden)
    try await owner.unlock()
    #expect(try await other.recover(permit: owner.permit()).interrupted == 0)
    #expect(try await primary.recover(permit: owner.permit()).interrupted == 1)
    let pending = try #require(try await owner.interruptions(in: primary))
    try await owner.acknowledge(pending)
    #expect(try await owner.interruptions(in: primary) == nil)
}

@Test(.libraryFixture) @MainActor
func privateRemovalDiscardsFailedSealedWarningsOnlyAfterCommit() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let key = RemovalKey(key: StorageOwner().key, failDeletion: true)
    let owner = WindowSession.privateWindow(store: store, visible: { true }, make: { key })
    defer { owner.close() }
    try await owner.unlock()
    let notice = try store.identity.warning(for: UUID(), permit: owner.permit())
    let directory = space.root.appending(component: "Protected.noindex")
    try FileManager.default.moveItem(
        at: directory.appending(component: "catalog.sqlite"), to: directory.appending(component: "aside"))
    store.changes.warnings.enqueue(notice, in: store)
    #expect(await !store.finishWarnings())
    await #expect(throws: ReadingError.cancelled) { try await owner.removePrivateLibrary(confirmed: false) }
    #expect(store.hasPendingWarnings)
    await #expect(throws: PrivateRemovalFailure.incomplete) {
        try await owner.removePrivateLibrary(confirmed: true)
    }
    #expect(owner.isLocked && !store.hasPendingWarnings)
    #expect(await store.finishWarnings())
    #expect(!FileManager.default.fileExists(atPath: directory.path))
    let retired = space.root.appending(component: "RemovingProtected.noindex")
    #expect(FileManager.default.fileExists(atPath: retired.path))
    await key.permitDeletion()
    try await store.resumePrivateRemoval(using: key)
    #expect(!FileManager.default.fileExists(atPath: retired.path))
}
