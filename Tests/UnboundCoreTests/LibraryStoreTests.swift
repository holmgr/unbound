import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

struct ScratchSpace {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    init(at location: SourceLocation = #_sourceLocation) throws {
        #expect(
            LibraryFixture.isActive, "Use @Test(.libraryFixture) for disk-backed cases",
            sourceLocation: location)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }
    var files: [URL] {
        let items = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey])
        return (items?.allObjects as? [URL] ?? []).filter {
            (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
    }
    func remove() throws { try FileManager.default.removeItem(at: root) }
}

@Test(.libraryFixture) @MainActor
func privateStagingNeverWritesCleartextAndRechecksEachWindow() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    let ordinary = WindowSession(scope: .ordinary)
    await #expect(throws: ReadingError.restricted) { try await store.begin(permit: ordinary.permit()) }
    #expect(space.files.isEmpty)
    try await owner.unlock()
    let ticket = try await store.begin(permit: owner.permit())
    let marker = UUID()
    let scanner = MarkerCheck(marker)
    let pdf = ReferenceManual.pdf(.original, sentinel: marker)
    try await store.append(pdf.prefix(32), to: ticket)
    let file = try #require(space.files.first)
    let stored = try Data(contentsOf: file)
    #expect(stored.count > 32)
    let hidden = !stored.starts(with: "%PDF".utf8)
    #expect(hidden)
    let mode = try #require(
        FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int)
    #expect(mode == 0o600)
    try await store.append(pdf.dropFirst(32), to: ticket)
    await #expect(throws: StorageFailure.conflict) { try await store.staged(ticket) }
    let safeBefore = try !scanner.detectsFiles(in: space.root)
    #expect(safeBefore)
    let receipt = try await store.seal(ticket)
    #expect(receipt.byteCount == pdf.count)
    let safeAfter = try !scanner.detectsFiles(in: space.root)
    #expect(safeAfter)
    let intact = try await store.staged(ticket) == pdf
    #expect(intact)
    await #expect(throws: StorageFailure.conflict) { try await store.seal(ticket) }
    owner.lock()
    await #expect(throws: ReadingError.stale) { try await store.staged(ticket) }
    await store.cancel(ticket)
    #expect(space.files.isEmpty)
}

@Test(.libraryFixture) @MainActor
func stagingRejectsExcessBytesAndCleansUpAfterLockAndCancellation() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    try await owner.unlock()
    let limited = try await store.begin(permit: owner.permit(), limit: 1)
    await #expect(throws: StorageFailure.tooLarge) { try await store.append(Data([0, 1]), to: limited) }
    #expect(space.files.isEmpty)
    let cancelled = try await store.begin(permit: owner.permit())
    await store.cancel(cancelled)
    await #expect(throws: StorageFailure.conflict) { try await store.append(Data([2]), to: cancelled) }
    let interrupted = try await store.begin(permit: owner.permit())
    try await store.append(Data([1, 2]), to: interrupted)
    #expect(space.files.count == 1)
    owner.lock()
    await #expect(throws: ReadingError.stale) { try await store.append(Data([3]), to: interrupted) }
    #expect(space.files.isEmpty)
    try await owner.unlock()
    await #expect(throws: ReadingError.stale) { try await store.seal(interrupted) }
    #expect(space.files.isEmpty)
}

@Test(.libraryFixture) @MainActor
func storesAreSeparatedByScopeAndIgnoreForeignTickets() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let vault = LibraryStore(root: space.root, scope: .protected)
    let other = LibraryStore(root: space.root, scope: .ordinary)
    let a = WindowSession(scope: .protected, authenticator: StorageOwner())
    let b = WindowSession(scope: .ordinary)
    try await a.unlock()
    let first = try await vault.begin(permit: a.permit())
    let second = try await other.begin(permit: b.permit())
    #expect(Set(space.files.map { $0.deletingLastPathComponent() }).count == 2)
    await #expect(throws: ReadingError.restricted) { try await other.append(Data([1]), to: first) }
    await other.cancel(first)
    try await vault.append(Data([2]), to: first)
    try await other.append(Data([3]), to: second)
    await vault.cancel(first)
    await other.cancel(second)
    #expect(space.files.isEmpty)
    a.close()
    b.close()
}
