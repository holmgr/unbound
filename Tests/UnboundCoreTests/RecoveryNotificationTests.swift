import Foundation
import Testing
import os

@testable import UnboundCore

@MainActor private final class RecoveryObserver: LibraryObserver {
    let session: WindowSession
    var changed: [UUID] = []

    init(_ session: WindowSession) { self.session = session }

    func linkedDocumentChanged(_ document: UUID, removed: LinkRemoval.Action?) {
        #expect(removed == nil)
        changed.append(document)
    }

    func localFileChanged(_ document: UUID, removed: Bool) {}
    func readingOrderChanged(_ document: UUID) {}
    func bookmarksChanged(_ document: UUID) {}
    func downloadLimitChanged() {}
}

/// Expire the worker's grant at the first check after the durable retirement.
private struct RetirementClock: WindowClock {
    let prior: ListingLifetime
    private let start = ContinuousClock.now

    var source: WindowTimeSource {
        let now = prior.isCurrent ? start : start.advanced(by: .seconds(300))
        return .synchronized(OSAllocatedUnfairLock(initialState: now))
    }

    func sleep(until deadline: ContinuousClock.Instant) async throws {
        try await ContinuousClock().sleep(until: deadline)
    }
}

private enum RecoveryOutcome: CaseIterable { case commit, lateLock, rollback }

@Test(.libraryFixture, arguments: RecoveryOutcome.allCases) @MainActor
private func recoveryNotifiesOnlyAuthorizedPeersOfCommittedRetirements(_ outcome: RecoveryOutcome)
    async throws
{
    let p = try await HistoryLibrary(.protected)
    defer { p.close() }
    let id = p.first.id
    try await p.manager.openSaved(id, from: p.store)
    try await p.publish(.inserted)
    try await p.publish(.duplicated)
    let latest = try await p.publish(.deleted)
    let prior = p.store.changes.readingLifetime(for: id, revision: p.first.revision)
    let live = RecoveryObserver(p.reader)
    let holder = RecoveryObserver(p.manager)
    p.store.changes.observe(live)
    p.store.changes.observe(holder)
    let other = LibraryStore(root: p.space.root, scope: .protected)
    let separate = RecoveryObserver(p.reader)
    other.changes.observe(separate)

    // Nothing is retired while a window is still reading the surplus revision.
    _ = try await p.store.recover(permit: p.permit)
    try #require(try await p.store.downloadUsage(permit: p.permit).count == 4)
    try #require(prior.isCurrent && live.changed.isEmpty && holder.changed.isEmpty)
    p.manager.lock()
    let grant = try p.reader.permit()
    switch outcome {
    case .commit:
        _ = try await p.store.recover(permit: grant)
    case .lateLock:
        let candidate = WindowProtection(
            session: p.manager, clock: RetirementClock(prior: prior), visible: { true }, cover: {})
        let protection = try #require(candidate)
        try await #require(protection.unlock()).value
        let worker = try p.manager.permit()
        await #expect(throws: ReadingError.stale) { try await p.store.recover(permit: worker) }
        #expect(throws: ReadingError.locked) { try p.manager.permit() }
        #expect(protection.state == .locked())
    case .rollback:
        try await p.store.setCatalogPressure(true)
        await #expect(throws: StorageFailure.outOfSpace) { try await p.store.recover(permit: grant) }
        try await p.store.setCatalogPressure(false)
    }
    let record = try await other.storedLink(id, permit: grant)
    let rolledBack = outcome == .rollback
    #expect(record.defaultRevision == latest && record.publisher == latest)
    #expect((record.revisions[p.first.revision]?.body != nil) == rolledBack)
    #expect(try await other.downloadUsage(permit: grant).count == (rolledBack ? 4 : 3))
    #expect(prior.isCurrent == rolledBack)
    if rolledBack {
        #expect(live.changed.isEmpty)
    } else {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while live.changed.isEmpty && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(live.changed == [id])
    }
    #expect(holder.changed.isEmpty && separate.changed.isEmpty)
}
