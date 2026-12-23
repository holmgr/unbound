import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

extension LibraryStore {
    func recordLimit(_ value: DownloadLimit, permit: SessionPermit) throws {
        try CatalogDatabase.transaction(files, .write, permit: permit) { try $0.save(value) }
    }

    fileprivate func insertBadPreference(_ data: Data, at id: UUID, permit: SessionPermit) throws {
        try CatalogDatabase.transaction(files, .write, permit: permit) {
            try $0.put(data, id: id, kind: .downloadLimit)
        }
    }
}

@Test(.libraryFixture) @MainActor
func downloadLimitDefaultsInOldLibrariesAndStaysInsideItsOwnAuthorizationScope() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let vault = LibraryStore(root: space.root, scope: .protected)
    let regular = LibraryStore(root: space.root, scope: .ordinary)
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    let stranger = WindowSession(scope: .protected, authenticator: StorageOwner())
    let reader = WindowSession(scope: .ordinary)
    defer {
        owner.close()
        stranger.close()
        reader.close()
    }
    try await owner.unlock()
    try await stranger.unlock()
    let grant = try owner.permit()
    let item = try await vault.saveTestManual(
        .original, response: TestDates().response("public"), permit: grant
    ).item
    #expect(try await vault.downloadUsage(permit: grant).limit?.bytes == 2_000_000_000)
    #expect(DownloadLimit.presets.contains(.standard))
    #expect(DownloadLimit(bytes: 0) == nil && DownloadLimit(bytes: -1) == nil)
    #expect(DownloadLimit(bytes: Int.max) == nil)
    let custom = try #require(DownloadLimit(bytes: 987_654_321))
    try await vault.recordLimit(custom, permit: grant)
    let cold = LibraryStore(root: space.root, scope: .protected)
    #expect(try await cold.recover(permit: grant) == RecoveryReport())
    #expect(try await cold.item(item.id, permit: grant).byteCount == item.byteCount)
    let protected = try await cold.downloadUsage(permit: grant)
    #expect(protected.limit == custom)
    #expect(try await regular.downloadUsage(permit: reader.permit()).limit == .standard)
    await #expect(throws: StorageFailure.corrupt) {
        try await cold.recordLimit(.standard, permit: stranger.permit())
    }
    await #expect(throws: ReadingError.restricted) {
        try await cold.recordLimit(.standard, permit: reader.permit())
    }
    for file in space.files where ["sqlite", "sqlite-wal"].contains(file.pathExtension) {
        let bytes = try Data(contentsOf: file)
        #expect(bytes.range(of: Data("987654321".utf8)) == nil)
    }
    owner.lock()
    #expect(protected.limit == nil)
    await #expect(throws: ReadingError.stale) { try await cold.recordLimit(.standard, permit: grant) }
    try await owner.unlock()
    #expect(try await cold.downloadUsage(permit: owner.permit()).limit == custom)
}

@Test(.libraryFixture, arguments: [false, true]) @MainActor
func invalidBudgetOrExtraPreferenceRowBlocksDestructiveRecovery(extraRow: Bool) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let session = WindowSession(scope: .ordinary)
    defer { session.close() }
    let permit = try session.permit()
    try await store.recordLimit(.standard, permit: permit)
    let data = Data((extraRow ? "2000000000" : "-1").utf8)
    try await store.insertBadPreference(data, at: extraRow ? UUID() : DownloadLimit.key, permit: permit)
    let files = await store.files
    let abandoned = files.path(UUID(), staged: true)
    try Data([1]).write(to: abandoned)
    await #expect(throws: StorageFailure.corrupt) { try await store.downloadUsage(permit: permit) }
    await #expect(throws: StorageFailure.corrupt) { try await store.recover(permit: permit) }
    await #expect(throws: StorageFailure.corrupt) { try await store.recordLimit(.standard, permit: permit) }
    #expect(FileManager.default.fileExists(atPath: abandoned.path))
}
