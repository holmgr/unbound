import Foundation
import Testing
import UnboundFixtures
import os

@testable import UnboundCore

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], [LinkRemoval.Action.download, .link])
@MainActor
func linkRemovalPersistsOnlyTheRequestedStateAndNeverTouchesAnotherDocument(
    scope: Protection, action: LinkRemoval.Action
) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let owner = StorageOwner()
    let store = LibraryStore(root: space.root, scope: scope, now: { dates.now })
    let reader = WindowSession(scope: scope, authenticator: owner)
    let manager = WindowSession(scope: scope, authenticator: owner)
    defer {
        reader.close()
        manager.close()
    }
    if scope == .protected {
        try await reader.unlock()
        try await manager.unlock()
    }
    let grant = try manager.permit()
    let marker = UUID()
    let bytes = ReferenceManual.pdf(.original, sentinel: marker)
    let copy = space.root.appending(component: "Personal.pdf")
    try bytes.write(to: copy)
    let item = try await store.saveTestManual(
        .original, response: dates.response("public"), permit: grant, sentinel: marker
    ).item
    let other = try await store.saveTestManual(.original, response: dates.response("public"), permit: grant)
        .item
    _ = try await store.pin(item.id, enabled: true, permit: grant)
    try await reader.openSaved(item.id, from: store)
    let target = SourcePosition(page: 1, offset: 334)
    try await reader.showPage(1, at: target)
    try await store.save(reader.captureProgress(.focusedNavigation))
    try await store.markPending(reader.captureProgress(.restoreWindow))
    let source = try await store.storedLink(item.id, permit: grant).source
    _ = try await store.refreshManual(item.id, .inserted, response: dates.response("public"), permit: grant)
    let entry = try #require(try await store.linkedItems(permit: grant).first { $0.id == item.id })
    let review = try await manager.reviewRemoval(action, of: entry, in: store)
    #expect(review.action == action)
    #expect(review.downloadCount == 2)
    #expect(review.host == source.host)
    #expect(review.document == item.id)
    await #expect(throws: LinkRemovalFailure.inUse) { try await manager.confirmRemoval(review) }
    #expect(entry.hasDownloads && entry.hasUpdate)
    #expect(space.files.filter { $0.pathExtension == "body" }.count == 3)
    #expect(try reader.perform(.read).anchor == target)
    reader.close()
    let confirmed = try await manager.reviewRemoval(action, of: entry, in: store)
    try await manager.confirmRemoval(confirmed)
    let cold = LibraryStore(root: space.root, scope: scope, now: { dates.now })
    let restored = WindowSession(scope: scope, id: reader.id, authenticator: owner)
    defer { restored.close() }
    if scope == .protected { try await restored.unlock() }
    let files = await cold.files
    #expect(try Data(contentsOf: copy) == bytes)
    #expect(space.files.filter { $0.pathExtension == "body" }.count == 1)
    #expect(!space.files.contains { $0.pathExtension == "view" })
    #expect(try await cold.item(other.id, permit: grant).reuse == .offline)
    if scope == .protected || action == .link {
        #expect(try !MarkerCheck(marker).detectsFiles(in: files.directory))
    }
    let report = try await cold.recover(permit: grant)
    #expect(report.missing == 0 && report.orphans == 0)
    if action == .download {
        #expect(report.interrupted == 1)
        #expect(try await restored.destination(in: cold) == .linked(item.id))
        #expect(try await cold.linkedDocument(for: source, permit: grant) == item.id)
        let remaining = try await cold.storedLink(item.id, permit: grant)
        #expect(remaining.revisions.values.allSatisfy { $0.body == nil })
        #expect(remaining.history?.focused[item.revision]?.passage.position == target)
        #expect(!remaining.pinned && remaining.updates == .manualOnly)
        #expect(try await cold.item(item.id, permit: grant).reuse == .connectionRequired)
        await #expect(throws: ReadingError.stale) { try await manager.confirmRemoval(confirmed) }
        let current = try #require(try await cold.linkedItems(permit: grant).first { $0.id == item.id })
        await #expect(throws: LinkRemovalFailure.noDownload) {
            try await manager.reviewRemoval(.download, of: current, in: cold)
        }
        try await manager.confirmRemoval(manager.reviewRemoval(.link, of: current, in: cold))
    } else {
        #expect(report.interrupted == 0)
        #expect(try await restored.destination(in: cold) == nil)
        #expect(try await cold.linkedDocument(for: source, permit: grant) == nil)
    }
    #expect(try await cold.documentIDs(permit: grant) == [other.id])
}

@Test(.libraryFixture) @MainActor
func linkRemovalRejectsStaleConsentWrongWindowsAndReauthorization() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let owner = StorageOwner()
    let store = LibraryStore(root: space.root, scope: .protected)
    let first = WindowSession(scope: .protected, authenticator: owner)
    let peer = WindowSession(scope: .protected, authenticator: owner)
    defer {
        first.close()
        peer.close()
    }
    try await first.unlock()
    try await peer.unlock()
    let grant = try first.permit()
    let item = try await store.saveTestManual(
        .original, response: TestDates().response("public"), permit: grant
    ).item
    let entry = try #require(try await store.linkedItems(permit: grant).first)
    await #expect(throws: ReadingError.stale) { try await peer.reviewRemoval(.link, of: entry, in: store) }
    let review = try await first.reviewRemoval(.link, of: entry, in: store)
    await #expect(throws: ReadingError.stale) { try await peer.confirmRemoval(review) }
    _ = try await store.pin(item.id, enabled: true, permit: peer.permit())
    await #expect(throws: ReadingError.stale) { try await first.confirmRemoval(review) }
    await #expect(throws: ReadingError.stale) { try await first.reviewRemoval(.link, of: entry, in: store) }
    let pinned = try #require(try await store.linkedItems(permit: grant).first)
    let later = try await first.reviewRemoval(.download, of: pinned, in: store)
    first.lock()
    #expect(later.host == nil && later.title == nil && later.downloadCount == nil)
    try await first.unlock()
    await #expect(throws: ReadingError.stale) { try await first.confirmRemoval(later) }
    #expect(try await store.item(item.id, permit: first.permit()).isPinned)
}

@Test(.libraryFixture, arguments: [StorageCheckpoint.willCommitRemoval, .committedRemoval]) @MainActor
func linkRemovalNeverUnlinksBeforeCommitAndFinishesCleanupAfterLateLock(stop: StorageCheckpoint) async throws
{
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let owner = StorageOwner()
    let first = WindowSession(scope: .protected, authenticator: owner)
    let peer = WindowSession(scope: .protected, authenticator: owner)
    defer {
        first.close()
        peer.close()
    }
    try await first.unlock()
    try await peer.unlock()
    let grant = try first.permit()
    let store = LibraryStore(
        root: space.root, scope: .protected, now: { Date() },
        checkpoint: { checkpoint in if checkpoint == stop { grant.revoke() } })
    let marker = UUID()
    let item = try await store.saveTestManual(
        .original, response: TestDates().response("public"), permit: grant, sentinel: marker
    ).item
    let approved = try LinkDraft(in: peer, text: "https://manuals.example.com/current?id=\(marker)").submit()
    let entry = try #require(try await store.linkedItems(permit: grant).first)
    let removal = try await first.reviewRemoval(.link, of: entry, in: store)
    let observed = try #require(try await store.linkedItems(permit: peer.permit()).first)
    await #expect(throws: ReadingError.stale) { try await first.confirmRemoval(removal) }
    let committed = stop == .committedRemoval
    #expect(observed.lifetime.isCurrent == !committed)
    #expect(observed.hasDownloads == !committed)
    #expect(try await store.documentIDs(permit: peer.permit()).isEmpty == committed)
    #expect(space.files.contains { $0.pathExtension == "body" } == !committed)
    let server = try await LocalPublisher.start([])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    if committed {
        await #expect(throws: ReadingError.stale) { try await peer.openApproved(approved, using: client) }
    } else {
        try await peer.openSaved(item.id, from: store)
        let opened = try await peer.openApproved(approved, using: client)
        #expect(opened.document == item.id && opened.revision == item.revision)
    }
    #expect(server.activity.routed == 0 && server.requests.isEmpty)
}

@Test(.libraryFixture) @MainActor
func linkRemovalInvalidatesAnInflightRefreshFromAnotherStore() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let first = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let second = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let manager = WindowSession(scope: .ordinary)
    defer { manager.close() }
    let permit = try manager.permit()
    let item = try await first.saveTestManual(.original, response: dates.response("public"), permit: permit)
        .item
    let attempt = try await second.prepareRefresh(item.id, permit: permit)
    let transfer = try await second.startResponse(attempt, response: dates.response("public"))
    try await second.append(ReferenceManual.pdf(.inserted), to: transfer.ticket)
    let entry = try #require(try await first.linkedItems(permit: permit).first)
    try await manager.confirmRemoval(manager.reviewRemoval(.download, of: entry, in: first))
    await #expect(throws: ReadingError.stale) { try await second.finishResponse(transfer) }
    #expect(!space.files.contains { ["body", "partial"].contains($0.pathExtension) })
    #expect(try await second.item(item.id, permit: permit).reuse == .connectionRequired)
}

@Test(.libraryFixture) @MainActor
func linkRemovalReportsIncompleteCleanupWithoutRestoringReusePermission() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let manager = WindowSession(scope: .ordinary)
    defer { manager.close() }
    let permit = try manager.permit()
    let item = try await store.saveTestManual(
        .original, response: TestDates().response("public"), permit: permit
    ).item
    let entry = try #require(try await store.linkedItems(permit: permit).first)
    let removal = try await manager.reviewRemoval(.download, of: entry, in: store)
    let body = try #require(space.files.first { $0.pathExtension == "body" })
    let displaced = space.root.appending(component: "Fixture")
    try FileManager.default.moveItem(at: body, to: displaced)
    try FileManager.default.createDirectory(at: body, withIntermediateDirectories: false)
    await #expect(throws: LinkRemovalFailure.cleanupPending) { try await manager.confirmRemoval(removal) }
    try FileManager.default.removeItem(at: body)
    try FileManager.default.moveItem(at: displaced, to: body)
    #expect(try await store.item(item.id, permit: permit).reuse == .connectionRequired)
    #expect(try await store.recover(permit: permit).orphans == 1)
}

@Test(.libraryFixture) @MainActor
func linkRemovalDoesNotRecreateAndHoldAFileDescriptorForEachRetiredRevision() async throws {
    let p = try await HistoryLibrary()
    defer { p.close() }
    let files = await p.store.files
    let retired = files.directory.appending(component: p.first.revision.uuidString + ".view")
    try await p.publish(.inserted)
    try await p.publish(.duplicated)
    try await p.publish(.deleted)
    p.reader.close()
    let record = try await p.store.storedLink(p.first.id, permit: p.permit)
    try #require(record.revisions[p.first.revision]?.detached != nil)
    try #require(!FileManager.default.fileExists(atPath: retired.path))
    let peer = LibraryStore(
        root: p.space.root, scope: .ordinary, now: { Date() },
        checkpoint: { point in
            if point == .willCommitRemoval {
                #expect(!FileManager.default.fileExists(atPath: retired.path))
            }
        })
    let link = try #require(try await peer.linkedItems(permit: p.permit).first)
    let removal = try await p.manager.reviewRemoval(.link, of: link, in: peer)
    try await p.manager.confirmRemoval(removal)
    #expect(try await p.store.linkedItems(permit: p.permit).isEmpty)
    #expect(!p.space.files.contains { $0.pathExtension == "view" || $0.pathExtension == "body" })
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], [LinkRemoval.Action.download, .link])
@MainActor
func committedRemovalWithdrawsPeerClaimsBeforeCleaningDownloads(
    scope: Protection, action: LinkRemoval.Action
) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let owner = StorageOwner()
    let peer = WindowSession(scope: scope, authenticator: owner)
    let manager = WindowSession(scope: scope, authenticator: owner)
    defer {
        peer.close()
        manager.close()
    }
    if scope == .protected {
        try await peer.unlock()
        try await manager.unlock()
    }
    let probe = OSAllocatedUnfairLock(initialState: (RememberedLink, SavedUpdate, RememberedLink)?.none)
    let observed = OSAllocatedUnfairLock(initialState: [StorageCheckpoint]())
    let store = LibraryStore(
        root: space.root, scope: scope, now: { dates.now },
        checkpoint: { point in
            guard point == .willCommitRemoval || point == .committedRemoval,
                let (row, review, other) = probe.withLock({ $0 })
            else { return }
            let before = point == .willCommitRemoval
            #expect(row.lifetime.isCurrent == before)
            #expect((row.host != nil) == before)
            #expect(row.hasDownloads == before)
            #expect(row.hasUpdate == before)
            #expect(review.isCurrent == before)
            #expect(other.lifetime.isCurrent && other.hasDownloads && other.host != nil)
            observed.withLock { $0.append(point) }
        })
    let grant = try manager.permit()
    let item = try await store.saveTestManual(
        .original, response: dates.response("public"), permit: grant, sentinel: UUID()
    ).item
    _ = try await store.saveTestManual(.original, response: dates.response("public"), permit: grant)
    let earlier = try #require(try await store.linkedItems(permit: peer.permit()).first { $0.id == item.id })
    _ = try await store.pin(item.id, enabled: true, permit: grant)
    try #require(!earlier.lifetime.isCurrent && earlier.host != nil)
    _ = try await store.refreshManual(item.id, .inserted, response: dates.response("public"), permit: grant)
    let rows = try await store.linkedItems(permit: peer.permit())
    let row = try #require(rows.first { $0.id == item.id })
    let other = try #require(rows.first { $0.id != item.id })
    let review = try #require(try await peer.reviewSavedUpdate(item.id, in: store, restoring: false))
    try #require(row.pinRequested && row.hasUpdate && review.reuse == .offline)
    probe.withLock { $0 = (row, review, other) }
    defer { probe.withLock { $0 = nil } }

    let target = try #require(try await store.linkedItems(permit: grant).first { $0.id == item.id })
    try await manager.confirmRemoval(manager.reviewRemoval(action, of: target, in: store))
    #expect(observed.withLock { $0 } == [.willCommitRemoval, .committedRemoval])
    #expect(!review.isCurrent && !row.hasDownloads && !row.hasUpdate)
    #expect(other.lifetime.isCurrent && other.hasDownloads)
    let remaining = try await store.linkedItems(permit: peer.permit()).first { $0.id == item.id }
    if action == .download {
        #expect(remaining?.host != nil && remaining?.downloadGeneration != row.downloadGeneration)
    } else {
        #expect(remaining == nil)
    }
    #expect(earlier.host == nil && row.host == nil)
}
