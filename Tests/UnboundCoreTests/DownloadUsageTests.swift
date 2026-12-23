import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func downloadUsageCountsEachInstalledObjectWithFramingAndTracksRemoval(scope: Protection) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let owner = StorageOwner()
    let store = LibraryStore(root: space.root, scope: scope, now: { dates.now })
    let reader = WindowSession(scope: scope, authenticator: owner)
    defer { reader.close() }
    if scope == .protected { try await reader.unlock() }
    let permit = try reader.permit()
    let initial = try await store.downloadUsage(permit: permit)
    #expect(initial.bytes == 0 && initial.count == 0)
    let first = try await store.saveTestManual(.original, response: dates.response("public"), permit: permit)
        .item
    let size = try await store.downloadUsage(permit: permit)
    let disk = try #require(space.files.first { $0.pathExtension == "body" })
    let length = try Data(contentsOf: disk).count
    #expect(size.bytes == length && size.bytes(for: first.id) == length && size.count == 1)
    #expect(length > first.byteCount)
    let second = try await store.saveTestManual(
        .deleted, response: dates.response("no-cache"), permit: permit
    ).item
    _ = try await store.refreshManual(first.id, .inserted, response: dates.response("public"), permit: permit)
    let before = try await store.downloadUsage(permit: permit)
    #expect(before.count == 3)
    let total = try space.files.filter { $0.pathExtension == "body" }.reduce(0) {
        try $0 + Data(contentsOf: $1).count
    }
    #expect(before.bytes == total)
    let a = try #require(before.bytes(for: first.id))
    let b = try #require(before.bytes(for: second.id))
    #expect(a + b == total && a > length && b > second.byteCount)
    let active = try await store.begin(permit: permit)
    try await store.append(ReferenceManual.pdf(.original), to: active)
    #expect(try await store.downloadUsage(permit: permit).bytes == total)
    await store.cancel(active)
    let row = try #require(try await store.linkedItems(permit: permit).first { $0.id == first.id })
    try await reader.confirmRemoval(reader.reviewRemoval(.download, of: row, in: store))
    let after = try await store.downloadUsage(permit: permit)
    #expect(after.count == 1 && after.bytes == b && after.bytes(for: first.id) == 0)
    #expect(after.bytes(for: UUID()) == nil)
    #expect(try await store.item(second.id, permit: permit).reuse == .connectionRequired)
    reader.close()
    #expect(before.count == nil && before.bytes == nil && before.bytes(for: second.id) == nil)
    await #expect(throws: ReadingError.stale) { try await store.downloadUsage(permit: permit) }
}

@Test(.libraryFixture) @MainActor
func downloadUsageIgnoresMissingAndUnreferencedFilesAndNeverFollowsLinks() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let session = WindowSession(scope: .ordinary)
    let other = WindowSession(scope: .protected, authenticator: StorageOwner())
    defer {
        session.close()
        other.close()
    }
    try await other.unlock()
    await #expect(throws: ReadingError.restricted) { try await store.downloadUsage(permit: other.permit()) }
    #expect(space.files.isEmpty)
    let permit = try session.permit()
    let item = try await store.saveTestManual(
        .original, response: TestDates().response("public"), permit: permit
    ).item
    let disk = try #require(space.files.first { $0.pathExtension == "body" })
    let files = await store.files
    let orphan = files.path(UUID(), staged: false)
    try FileManager.default.moveItem(at: disk, to: orphan)
    #expect(try await store.downloadUsage(permit: permit).bytes == 0)
    #expect(try await store.downloadUsage(permit: permit).bytes(for: item.id) == 0)
    try FileManager.default.createSymbolicLink(at: disk, withDestinationURL: orphan)
    await #expect(throws: StorageFailure.corrupt) { try await store.downloadUsage(permit: permit) }
    #expect(FileManager.default.fileExists(atPath: orphan.path))
}
