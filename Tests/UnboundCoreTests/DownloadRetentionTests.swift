import Foundation
import Testing
import UnboundFixtures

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

    init(_ scope: Protection = .ordinary) async throws {
        space = try ScratchSpace()
        store = LibraryStore(root: space.root, scope: scope, now: { [dates] in dates.now })
        reader = WindowSession(scope: scope, authenticator: owner)
        manager = WindowSession(scope: scope, authenticator: owner)
        if scope == .protected {
            try await reader.unlock()
            try await manager.unlock()
        }
        permit = try manager.permit()
        first = try await store.saveTestManual(.original, response: dates.response("public"), permit: permit)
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

@Test(arguments: [Protection.ordinary, .protected]) @MainActor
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
    let candidate = try #require(try await p.reader.revisionChoices(in: p.store).first)
    try await p.reader.later(candidate, in: p.store)
    let usage = try await p.store.downloadUsage(permit: p.permit)
    let full = try #require(usage.bytes)
    await #expect(throws: StorageFailure.downloadLimit) { try await p.apply(full - bBytes - 1) }
    #expect(try await p.store.downloadUsage(permit: p.permit).bytes == full)
    #expect(try await p.store.downloadUsage(permit: p.permit).limit == .standard)
    try await p.apply(full - bBytes)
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

@Test @MainActor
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

@Test @MainActor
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

@Test @MainActor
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
