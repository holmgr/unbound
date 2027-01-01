import Foundation
import Testing
import UnboundFixtures
import os

@testable import UnboundCore

@MainActor final class HistoryLibrary {
    let space: ScratchSpace
    let dates = TestDates()
    let owner = StorageOwner()
    let store: LibraryStore
    let reader: WindowSession
    let manager: WindowSession
    let first: LibraryItem
    let permit: SessionPermit

    init(
        _ scope: Protection = .ordinary, policy: String = "public",
        checkpoint: @escaping @Sendable (StorageCheckpoint) -> Void = { _ in }
    ) async throws {
        space = try ScratchSpace()
        store = LibraryStore(
            root: space.root, scope: scope, now: { [dates] in dates.now }, checkpoint: checkpoint)
        reader = WindowSession(scope: scope, authenticator: owner)
        manager = WindowSession(scope: scope, authenticator: owner)
        if scope == .protected {
            try await reader.unlock()
            try await manager.unlock()
        }
        permit = try manager.permit()
        first = try await store.saveTestManual(.original, response: dates.response(policy), permit: permit)
            .item
        try await reader.openSaved(first.id, from: store)
        try await reader.showPage(1, at: SourcePosition(page: 1, offset: 334))
        try await store.save(reader.captureProgress(.focusedNavigation))
    }
    func close() {
        reader.close()
        manager.close()
        try? space.remove()
    }

    @discardableResult func publish(_ edition: ReferenceManual, accept: Bool = true) async throws -> UUID {
        dates.advance(60)
        let result = try await store.refreshManual(
            first.id, edition, response: dates.response("public"), permit: permit)
        guard case .candidate(let id) = result else { throw ReadingError.stale }
        let choice = try #require(try await reader.revisionChoices(in: store).first)
        try #require(choice.id == id)
        if accept {
            let accepted = try await reader.activate(choice, in: store, resolution: .beginning)
            try #require(accepted == .displayed(id))
        }
        return id
    }

    func size(_ id: UUID) async throws -> Int {
        let record = try await store.storedLink(first.id, permit: permit)
        let receipt = try #require(record.revisions[id]?.body)
        let files = await store.files
        return try #require(try files.downloadSize(receipt.id))
    }

    func apply(_ bytes: Int) async throws {
        let wanted = try #require(DownloadLimit(bytes: bytes))
        let usage = try await store.downloadUsage(permit: permit)
        try await manager.setDownloadLimit(wanted, reviewing: usage)
    }
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func reducingDownloadLimitKeepsTheDefaultDeferredPublisherAndAnOpenPriorRevision(scope: Protection)
    async throws
{
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let a = p.first.revision
    let aBytes = try await p.size(a)
    let other = WindowSession(scope: scope, authenticator: p.owner)
    defer { other.close() }
    if scope == .protected { try await other.unlock() }
    let independent = LibraryStore(root: p.space.root, scope: scope, now: { [dates = p.dates] in dates.now })
    try await other.openSaved(p.first.id, from: independent)
    let b = try await p.publish(.inserted)
    let bBytes = try await p.size(b)
    let c = try await p.publish(.duplicated)
    _ = try await p.store.pin(p.first.id, enabled: true, permit: p.permit)
    let d = try await p.publish(.deleted, accept: false)
    let choices = try await p.reader.revisionChoices(in: p.store)
    let candidate = try #require(choices.first)
    let rollback = try #require(choices.first { $0.id == b })
    let current = p.store.changes.readingLifetime(for: p.first.id, revision: c)
    try await p.reader.later(candidate, in: p.store)
    let usage = try await p.store.downloadUsage(permit: p.permit)
    let full = try #require(usage.bytes)
    await #expect(throws: StorageFailure.downloadLimit) { try await p.apply(full - bBytes - 1) }
    #expect(try await p.store.downloadUsage(permit: p.permit).bytes == full)
    #expect(try await p.store.downloadUsage(permit: p.permit).limit == .standard)
    #expect(rollback.lifetime.isCurrent && candidate.lifetime.isCurrent && current.isCurrent)
    try await p.apply(full - bBytes)
    #expect(!rollback.lifetime.isCurrent)
    #expect(candidate.lifetime.isCurrent && current.isCurrent)
    let changed = try await independent.storedLink(p.first.id, permit: p.permit)
    #expect(changed.revisions[b]?.body == nil && changed.revisions[b]?.detached != nil)
    #expect(
        changed.revisions[a]?.body != nil && changed.revisions[c]?.body != nil
            && changed.revisions[d]?.body != nil)
    #expect(changed.pinned && changed.publisher == d && changed.defaultRevision == c)
    #expect(changed.deferred?[p.reader.id] == d)
    #expect(try other.perform(.inspect).revision == a && p.reader.perform(.inspect).revision == c)
    #expect(try await independent.downloadUsage(permit: p.permit).bytes == full - bBytes)
    #expect(try await independent.recover(permit: p.permit).orphans == 0)
    other.close()
    try await p.apply(full - bBytes - aBytes)
    #expect(try await p.reader.revisionChoices(in: p.store).map(\.id) == [d])
    let previous = try await p.store.storedLink(p.first.id, permit: p.permit)
    #expect(previous.history?.focused[a]?.passage.position == SourcePosition(page: 1, offset: 334))
    #expect(try await independent.downloadUsage(permit: p.permit).count == 2)
}

@Test(.libraryFixture) @MainActor
func interruptedUserWorkProtectsItsDocumentUntilTheNoticeIsResolved() async throws {
    let p = try await HistoryLibrary(.protected)
    defer { p.close() }
    try await p.store.markPending(p.reader.captureProgress(.restoreWindow))
    let b = try await p.publish(.inserted)
    let target = try await p.size(b)
    await #expect(throws: StorageFailure.downloadLimit) { try await p.apply(target) }
    let notice = try #require(try await p.manager.interruptions(in: p.store))
    try await p.manager.acknowledge(notice)
    try await p.apply(target)
    let usage = try await p.store.downloadUsage(permit: p.permit)
    #expect(usage.bytes == target && usage.limit?.bytes == target)
    #expect(try await p.store.recover(permit: p.permit) == RecoveryReport())
}

@Test(.libraryFixture) @MainActor
func downloadRetentionPrefersTheTwoMostRecentAcceptedRevisionsThenReclaimsTheOldest() async throws {
    let p = try await HistoryLibrary()
    defer { p.close() }
    let b = try await p.publish(.inserted)
    let c = try await p.publish(.duplicated)
    let d = try await p.publish(.deleted)
    try await p.apply(DownloadLimit.standard.bytes)
    let firstPass = try await p.store.storedLink(p.first.id, permit: p.permit)
    #expect(firstPass.revisions[p.first.revision]?.body == nil)
    #expect(try await p.reader.revisionChoices(in: p.store).map(\.id) == [c, b])
    let before = try #require(try await p.store.downloadUsage(permit: p.permit).bytes)
    try await p.apply(before - 1)
    let trimmed = try await p.store.storedLink(p.first.id, permit: p.permit)
    #expect(trimmed.revisions[b]?.body == nil)
    #expect(trimmed.revisions[c]?.body != nil && trimmed.revisions[d]?.body != nil)
    #expect(try await p.reader.revisionChoices(in: p.store).map(\.id) == [c])
    #expect(p.space.files.filter { $0.pathExtension == "body" }.count == 2)
}

@Test(.libraryFixture) @MainActor
func downloadLimitReviewRejectsChangedFilesChangedLimitsAndStaleOrForeignSessions() async throws {
    let p = try await HistoryLibrary(.protected)
    defer { p.close() }
    let initial = try await p.store.downloadUsage(permit: p.permit)
    let desired = try #require(DownloadLimit(bytes: 500_000_000))
    await #expect(throws: ReadingError.stale) {
        try await p.reader.setDownloadLimit(desired, reviewing: initial)
    }
    try await p.publish(.inserted)
    await #expect(throws: ReadingError.stale) {
        try await p.manager.setDownloadLimit(desired, reviewing: initial)
    }
    let latest = try await p.store.downloadUsage(permit: p.permit)
    try await p.manager.setDownloadLimit(desired, reviewing: latest)
    await #expect(throws: ReadingError.stale) {
        try await p.manager.setDownloadLimit(.standard, reviewing: latest)
    }
    let fresh = try await p.store.downloadUsage(permit: p.permit)
    p.manager.lock()
    try await p.manager.unlock()
    await #expect(throws: ReadingError.stale) {
        try await p.manager.setDownloadLimit(.standard, reviewing: fresh)
    }
    #expect(try await p.store.downloadUsage(permit: p.reader.permit()).limit == desired)
}

@Test(.libraryFixture, arguments: [false, true]) @MainActor
func acceptedRevisionsRetireSurplusAfterCommitAndRetryHeldHistoryOnRestart(openElsewhere: Bool) async throws {
    let oldest = OSAllocatedUnfairLock<ListingLifetime?>(initialState: nil)
    let observed = OSAllocatedUnfairLock(initialState: [StorageCheckpoint]())
    let p = try await HistoryLibrary(.protected) { point in
        guard point == .willCommitActivation || point == .committedActivation,
            let lifetime = oldest.withLock({ $0 })
        else { return }
        #expect(lifetime.isCurrent == (openElsewhere || point == .willCommitActivation))
        observed.withLock { $0.append(point) }
    }
    defer { p.close() }
    let old = WindowSession(scope: .protected, authenticator: p.owner)
    defer { old.close() }
    if openElsewhere {
        try await old.unlock()
        try await old.openSaved(p.first.id, from: p.store)
    }
    let b = try await p.publish(.inserted)
    let c = try await p.publish(.duplicated)
    let d = try await p.publish(.deleted, accept: false)
    let candidate = try #require(try await p.reader.revisionChoices(in: p.store).first)
    #expect(try await p.store.downloadUsage(permit: p.permit).count == 4)
    let prior = p.store.changes.readingLifetime(for: p.first.id, revision: p.first.revision)
    oldest.withLock { $0 = prior }
    _ = try await p.reader.activate(candidate, in: p.store, resolution: .beginning)
    #expect(observed.withLock { $0 } == [.willCommitActivation, .committedActivation])
    #expect(candidate.lifetime.isCurrent)
    let after = try await p.store.storedLink(p.first.id, permit: p.permit)
    #expect(after.defaultRevision == d && after.publisher == d)
    #expect((after.revisions[p.first.revision]?.body != nil) == openElsewhere)
    #expect(try await p.reader.revisionChoices(in: p.store).map(\.id) == [c, b])
    let cold = LibraryStore(root: p.space.root, scope: .protected, now: { [dates = p.dates] in dates.now })
    if openElsewhere {
        _ = try await cold.recover(permit: p.permit)
        #expect(try old.perform(.read).revision == p.first.revision)
        #expect(try await cold.downloadUsage(permit: p.permit).count == 4)
        old.lock()
    }
    let listing = try #require(try await cold.linkedItems(permit: p.permit).first)
    let retired = cold.changes.readingLifetime(for: p.first.id, revision: p.first.revision)
    #expect(try await cold.recover(permit: p.permit).missing == 0)
    #expect(retired.isCurrent == !openElsewhere)
    #expect(listing.lifetime.isCurrent && listing.hasDownloads && listing.revision == d)
    #expect(try await cold.downloadUsage(permit: p.permit).count == 3)
    #expect(p.space.files.filter { $0.pathExtension == "body" }.count == 3)
    #expect(try await p.manager.openSaved(p.first.id, from: cold).revision == d)
    #expect(try await p.manager.revisionChoices(in: cold).map(\.id) == [c, b])
}

@Test(.libraryFixture) @MainActor
func cancellingAnAcceptanceBeforeCommitPreservesTheOldestCopyToo() async throws {
    let p = try await HistoryLibrary()
    defer { p.close() }
    try await p.publish(.inserted)
    let c = try await p.publish(.duplicated)
    _ = try await p.publish(.deleted, accept: false)
    let interrupted = LibraryStore(
        root: p.space.root, scope: .ordinary, now: { [dates = p.dates] in dates.now },
        checkpoint: { point in
            if point == .willCommitActivation { withUnsafeCurrentTask { $0?.cancel() } }
        })
    let offer = try #require(try await p.reader.revisionChoices(in: interrupted).first)
    let oldest = interrupted.changes.readingLifetime(for: p.first.id, revision: p.first.revision)
    let acceptance = Task { @MainActor in
        try await p.reader.activate(offer, in: interrupted, resolution: .beginning)
    }
    await #expect(throws: CancellationError.self) { try await acceptance.value }
    #expect(oldest.isCurrent && offer.lifetime.isCurrent)
    #expect(try p.reader.perform(.inspect).revision == c)
    #expect(try await p.store.item(p.first.id, permit: p.permit).defaultRevision == c)
    #expect(try await p.store.downloadUsage(permit: p.permit).count == 4)
    #expect(try await p.store.recover(permit: p.permit) == RecoveryReport())
    #expect(try await p.store.downloadUsage(permit: p.permit).count == 4)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], [true, false]) @MainActor
func failedDownloadDeletionIsRetriedOnTheNextAuthorizedOpenInTheSameProcess(
    scope: Protection, reduceLimit: Bool
) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let previous = try #require(p.space.files.first { $0.pathExtension == "body" })
    let current = try await p.publish(.inserted)
    let size = try await p.size(current)
    try await p.store.prepareForReading(permit: p.permit)
    // Only the disposable fixture is made read-only at the filesystem level.
    let files = FileManager.default
    do {
        try files.setAttributes([.immutable: true], ofItemAtPath: previous.path)
        defer { try? files.setAttributes([.immutable: false], ofItemAtPath: previous.path) }
        if reduceLimit {
            await #expect(throws: DownloadMaintenanceFailure.cleanupPending) { try await p.apply(size) }
            #expect(try await p.store.downloadUsage(permit: p.permit).limit?.bytes == size)
        } else {
            p.reader.close()
            let entry = try #require(try await p.store.linkedItems(permit: p.permit).first)
            let removal = try await p.manager.reviewRemoval(.download, of: entry, in: p.store)
            await #expect(throws: LinkRemovalFailure.cleanupPending) {
                try await p.manager.confirmRemoval(removal)
            }
        }
        #expect(files.fileExists(atPath: previous.path))
    }
    try await p.store.prepareForReading(permit: p.permit)
    #expect(!files.fileExists(atPath: previous.path))
    #expect(try await p.store.downloadUsage(permit: p.permit).count == (reduceLimit ? 1 : 0))
    #expect(try await p.store.recover(permit: p.permit).orphans == 0)
}

extension LibraryStore {
    fileprivate func retireLastDownload(_ row: RememberedLink, permit: SessionPermit) throws {
        let limit = try #require(DownloadLimit(bytes: 1))
        var retired = RetiredDownloads()
        let finish = { [files, changes] in
            let clean = retired.remove(in: files, changes: changes) {
                #expect(!row.lifetime.isCurrent && !row.hasDownloads)
            }
            #expect(clean)
        }
        try CatalogDatabase.transaction(files, .write, permit: permit, didCommit: finish) { db in
            retired = try db.retainDownloads(in: files, permit: permit, limit: limit)
            try #require(retired.documents == [row.id])
            #expect(row.lifetime.isCurrent && row.hasDownloads)
        }
    }
}

@Test(.libraryFixture) @MainActor
func retiringTheLastOlderCopyWithdrawsTheDownloadIndicatorBeforeCleanup() async throws {
    let p = try await HistoryLibrary()
    defer { p.close() }
    let current = try await p.publish(.inserted)
    let id = p.first.id
    let attempt = try await p.store.prepareRefresh(id, permit: p.permit)
    _ = try await p.store.finishOnlineCheck(
        attempt, response: p.dates.response("no-store"), bytes: ReferenceManual.pdf(.inserted))
    let entry = try #require(try await p.store.linkedItems(permit: p.permit).first)
    try #require(entry.hasDownloads && entry.revision == current)
    let older = p.store.changes.readingLifetime(for: id, revision: p.first.revision)
    try await p.store.retireLastDownload(entry, permit: p.permit)
    #expect(!older.isCurrent)
    let updated = try #require(try await p.store.linkedItems(permit: p.permit).first)
    #expect(!updated.hasDownloads && updated.lifetime.isCurrent && updated.revision == current)
    #expect(try p.reader.perform(.read).revision == current)
}
