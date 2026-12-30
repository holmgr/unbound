import Foundation
import Testing
import UnboundCore
import UnboundFixtures
import os

@testable import UnboundRendering

private enum PendingRemoval: CaseIterable { case forgetReconnect, forgetOnline, removeDownload }

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], PendingRemoval.allCases) @MainActor
private func committedRemovalWithdrawsStandaloneRecoveryBeforeCleanup(
    scope: Protection, pending: PendingRemoval
) async throws {
    let online = pending == .forgetOnline
    let action: LinkRemoval.Action = pending == .removeDownload ? .download : .link
    var replies: [LocalPublisher.Reply] = online ? [.init(304, headers: ["Cache-Control": "no-store"])] : []
    replies.append(.init(404))
    let fixture = try await SavedReader(replies, scope: scope, policy: online ? "public" : "no-cache")
    defer { fixture.close() }
    let saved = try await fixture.save(check: online)
    let committed = OSAllocatedUnfairLock(initialState: false)
    let resume = DispatchSemaphore(value: 0)
    let store = LibraryStore(
        root: fixture.root, scope: scope, now: { Date() },
        checkpoint: { step in
            guard step == .committedRemoval else { return }
            committed.withLock { $0 = true }
            #expect(resume.wait(timeout: .now() + 6) == .success)
        })
    let client = LinkedLibrary(store: store, route: fixture.server.route)
    let failed = ReaderWindow(session: try await fixture.manager(), client: client)
    let listed = ReaderWindow(session: try await fixture.manager(), client: client)
    let manager = try await fixture.manager()
    defer {
        failed.close()
        listed.close()
        manager.close()
    }
    await failed.checkLibrary()
    let first = try #require(failed.library.linkedItems.first)
    try await #require(failed.openEntry(first)).value
    if online {
        let offer = try #require(failed.savedOnline)
        try await #require(failed.acceptOnline(offer)).value
    } else {
        try await #require(failed.retry()).value
    }
    try #require(failed.problem == .publisher(.missing) && failed.canRetry)
    await listed.checkLibrary()
    let row = try #require(listed.library.linkedItems.first)
    try await #require(listed.openEntry(row)).value
    // Restoration can reach recovery before the first Library listing.
    let restored = ReaderWindow(session: try await fixture.manager(id: fixture.window), client: client)
    defer { restored.close() }
    try await #require(restored.restoreWindow(fixture.window)).value
    try #require(restored.library.linkedItems.isEmpty)
    let prompts = [listed, restored, failed].map { ($0, $0.recoveryActions, $0.savedOnline) }
    for (reader, actions, offer) in prompts {
        try #require(actions.current === reader && reader.reconnectHost != nil)
        try #require(reader.publisherRecoveryDocument == saved.document && reader.savedUpdate == nil)
        let needsOffer = online && reader !== failed
        try #require((offer != nil) == needsOffer && reader.canRetry == !needsOffer)
    }
    let entry = try #require(try await store.linkedItems(permit: manager.permit()).first)
    let removal = try await manager.reviewRemoval(action, of: entry, in: store)
    let before = fixture.server.activity
    let work = Task { try await manager.confirmRemoval(removal) }
    var started: [Task<Void, Never>] = []
    do {
        defer { resume.signal() }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !committed.withLock({ $0 }) {
            guard .now < deadline else { throw TransportFailure.timedOut }
            try await Task.sleep(for: .milliseconds(5))
        }
        // The store has retired the download but has yet to notify the windows.
        try #require(!row.downloadLifetime.isCurrent)
        for (reader, actions, offer) in prompts {
            #expect(reader.problem == nil && reader.reconnectHost == nil)
            #expect(reader.publisherRecoveryDocument == nil && actions.current == nil)
            #expect(!reader.canRetry && reader.savedOnline == nil)
            let retained = if let offer { actions.current?.acceptOnline(offer) } else { actions.retry() }
            let direct = if let offer { reader.acceptOnline(offer) } else { reader.retry() }
            for task in [retained, direct] {
                if let task { started.append(task) }
                #expect(task == nil && !reader.isOpening)
            }
        }
    } catch {
        _ = try? await work.value
        throw error
    }
    try await work.value
    for task in started { await task.value }
    for (reader, actions, _) in prompts {
        #expect(reader.problem == nil && reader.reconnectHost == nil && reader.savedOnline == nil)
        #expect(!reader.canRetry && !reader.isOpening && reader.display.reading == nil)
        #expect(actions.retry() == nil)
        #expect(reader.removedDestination == (reader === restored && action == .link))
    }
    #expect(fixture.server.activity.routed == before.routed)
    #expect(fixture.server.activity.received == before.received)
}
