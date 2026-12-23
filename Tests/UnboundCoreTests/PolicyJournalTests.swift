import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(arguments: [Protection.ordinary, .protected]) @MainActor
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

@Test @MainActor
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
