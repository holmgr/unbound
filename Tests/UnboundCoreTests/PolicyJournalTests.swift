import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func policyJournalReservesOneAttemptAndNeverReturnsToChecking(scope: Protection) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let files = ManagedFiles(root: space.root, scope: scope)
    let session = WindowSession(scope: scope, authenticator: StorageOwner())
    defer { session.close() }
    if scope == .protected { try await session.unlock() }
    let permit = try session.permit()
    let id = UUID()
    let marker = UUID()
    let journal = PolicyJournal(files: files, permit: permit)
    let event = PolicyJournal.Entry.withdrawn([marker], verified: TestDates().now)
    try files.prepare()
    #expect(throws: StorageFailure.corrupt) { try journal.read(id) }
    try journal.reserve(id)
    #expect(try journal.read(id) == .checking)
    #expect(throws: StorageFailure.conflict) { try journal.reserve(id) }
    try journal.record(event, for: id)
    let fresh = PolicyJournal(files: files, permit: permit)
    #expect(try fresh.read(id) == event)
    #expect(throws: StorageFailure.conflict) { try fresh.record(.checking, for: id) }
    #expect(throws: StorageFailure.conflict) { try fresh.record(event, for: id) }
    #expect(try fresh.read(id) == event)
    if scope == .protected {
        #expect(try !MarkerCheck(marker).detectsFiles(in: space.root))
        let peer = WindowSession(scope: .protected, authenticator: StorageOwner())
        defer { peer.close() }
        try await peer.unlock()
        let wrong = PolicyJournal(files: files, permit: try peer.permit())
        #expect(throws: StorageFailure.corrupt) { try wrong.read(id) }
        let other = UUID()
        try journal.reserve(other)
        let destination = files.policyPath(other)
        try Data(contentsOf: files.policyPath(id)).write(to: destination)
        #expect(throws: StorageFailure.corrupt) { try journal.read(other) }
        session.lock()
        #expect(throws: ReadingError.stale) { try journal.read(id) }
    }
}

@Test(.libraryFixture) @MainActor
func policyJournalRejectsIncompleteFilesLinksAndARevokedWriter() throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let files = ManagedFiles(root: space.root, scope: .ordinary)
    try files.prepare()
    let session = WindowSession(scope: .ordinary)
    defer { session.close() }
    let journal = PolicyJournal(files: files, permit: try session.permit())
    let id = UUID()
    let change = PolicyJournal.Entry.withdrawn([UUID()], verified: TestDates().now)
    try journal.reserve(id)
    let copy = space.root.appending(component: "independent")
    let target = files.policyPath(id)
    let manager = FileManager.default
    let original = try Data(contentsOf: target)
    try manager.linkItem(at: target, to: copy)
    #expect(throws: StorageFailure.corrupt) { try journal.record(change, for: id) }
    try manager.removeItem(at: target)
    try manager.createSymbolicLink(at: target, withDestinationURL: copy)
    #expect(throws: StorageFailure.corrupt) { try journal.record(change, for: id) }
    #expect(try Data(contentsOf: copy) == original)
    try manager.removeItem(at: target)
    try Data().write(to: target)
    #expect(throws: StorageFailure.corrupt) { try journal.read(id) }
    try original.write(to: target)
    session.close()
    #expect(throws: ReadingError.stale) { try journal.record(change, for: id) }
    #expect(try Data(contentsOf: target) == original)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func inFlightPolicyReservationsSurviveRecoveryAndRetireWithTheirOwnAttempt(scope: Protection) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let id = p.first.id
    let first = try await p.store.prepareRefresh(id, permit: p.permit)
    let cold = LibraryStore(root: p.space.root, scope: scope, now: { [dates = p.dates] in dates.now })
    let files = ManagedFiles(root: p.space.root, scope: scope)
    let orphan = UUID()
    try PolicyJournal(files: files, permit: p.permit).reserve(orphan)
    _ = try await cold.recover(permit: p.permit)
    #expect(try files.inventory().policies == [first.id])
    #expect(try await p.manager.openSaved(id, from: cold).revision == p.first.revision)
    let second = try await cold.prepareRefresh(id, permit: p.permit)
    #expect(try files.inventory().policies == [second.id])
    await #expect(throws: ReadingError.stale) { try await p.store.failed(first, problem: .offline) }
    #expect(try files.inventory().policies == [second.id])
    try await cold.failed(second, problem: .offline)
    #expect(try files.inventory().policies.isEmpty)
    #expect(try await p.store.item(id, permit: p.permit).lastFailure == .offline)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func damagedPolicyReservationBlocksPublicationAndUnrelatedOrphanCleanup(scope: Protection) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let id = p.first.id
    let prepared = try await p.store.reopen(id, permit: p.permit)
    let pending = try await p.store.prepareRefresh(id, permit: p.permit)
    let files = ManagedFiles(root: p.space.root, scope: scope)
    let orphan = UUID()
    try PolicyJournal(files: files, permit: p.permit).reserve(orphan)
    let target = files.policyPath(pending.id)
    try Data().write(to: target)
    await #expect(throws: StorageFailure.corrupt) { try await p.manager.open(prepared) }
    await #expect(throws: StorageFailure.corrupt) { try await p.store.recover(permit: p.permit) }
    #expect(try files.inventory().policies == [orphan, pending.id])
    try FileManager.default.removeItem(at: target)
    await #expect(throws: StorageFailure.corrupt) { try await p.store.item(id, permit: p.permit) }
    await #expect(throws: StorageFailure.corrupt) { try await p.store.recover(permit: p.permit) }
    #expect(try files.inventory().policies == [orphan])
}

@Test(.libraryFixture) @MainActor
func fallbackPolicyWriteRequiresACurrentAuthenticatedCheckingRecord() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let files = ManagedFiles(root: space.root, scope: .protected)
    try files.prepare()
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    let other = WindowSession(scope: .protected, authenticator: StorageOwner())
    defer {
        owner.close()
        other.close()
    }
    try await owner.unlock()
    try await other.unlock()
    let journal = PolicyJournal(files: files, permit: try owner.permit())
    let stranger = PolicyJournal(files: files, permit: try other.permit())
    let id = UUID()
    let withdrawal = PolicyJournal.Entry.withdrawn([UUID()], verified: TestDates().now)
    try journal.reserve(id)
    #expect(!stranger.restrict(withdrawal, for: id))
    #expect(!FileManager.default.fileExists(atPath: files.restrictionPath(id).path))
    #expect(try journal.read(id) == .checking)
    #expect(journal.restrict(withdrawal, for: id))
    #expect(!journal.restrict(.requiresValidation([UUID()]), for: id))
    #expect(try journal.read(id) == withdrawal)
    let pending = UUID()
    try journal.reserve(pending)
    let before = try Data(contentsOf: files.policyPath(pending))
    owner.lock()
    #expect(!journal.restrict(withdrawal, for: pending))
    #expect(try Data(contentsOf: files.policyPath(pending)) == before)
}
