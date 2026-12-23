import Foundation
import SQLite3
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture) @MainActor
func recoveryLeavesCommittedAndUnrelatedFilesAndDeclinesWhileAWriterIsActive() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let owner = WindowSession(scope: .ordinary)
    let grant = try owner.permit()
    let current = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let second = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let entry = try await current.saveTestManual(.original, response: dates.response("public"), permit: grant)
    let files = await current.files
    let abandoned = files.path(UUID(), staged: true)
    let orphan = files.path(UUID(), staged: false)
    let unrelated = files.directory.appending(component: "personal.body")
    let target = space.root.appending(component: "do-not-touch")
    for url in [abandoned, orphan, unrelated, target] { try Data([1]).write(to: url) }
    let symlink = files.path(UUID(), staged: false)
    try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: target)
    let active = try await current.begin(permit: grant)
    await #expect(throws: StorageFailure.conflict) { try await second.recover(permit: grant) }
    try await current.append(Data([1, 2]), to: active)
    await current.cancel(active)
    let report = try await second.recover(permit: grant)
    #expect(report.stages == 1 && report.orphans == 1 && report.missing == 0)
    #expect(!FileManager.default.fileExists(atPath: abandoned.path))
    #expect(!FileManager.default.fileExists(atPath: orphan.path))
    #expect(FileManager.default.fileExists(atPath: unrelated.path))
    #expect(FileManager.default.fileExists(atPath: symlink.path))
    #expect(try Data(contentsOf: target) == Data([1]))
    let loaded = try await owner.openSaved(entry.item.id, from: second)
    #expect(loaded.revision == entry.item.revision)
    #expect(try await second.recover(permit: grant) == RecoveryReport())
    owner.close()
}

@Test(.libraryFixture) @MainActor
func unreadableOrMissingCatalogNeverCausesCleanup() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    let other = WindowSession(scope: .protected, authenticator: StorageOwner())
    try await owner.unlock()
    try await other.unlock()
    let dates = TestDates()
    let vault = LibraryStore(root: space.root, scope: .protected, now: { dates.now })
    let grant = try owner.permit()
    _ = try await vault.saveTestManual(.original, response: dates.response("public"), permit: grant)
    let files = await vault.files
    let abandoned = files.path(UUID(), staged: true)
    try Data([1]).write(to: abandoned)
    let good = try #require(space.files.first(where: { $0.pathExtension == "body" }))
    await #expect(throws: StorageFailure.corrupt) { try await vault.recover(permit: other.permit()) }
    #expect(FileManager.default.fileExists(atPath: abandoned.path))
    try FileManager.default.removeItem(at: files.directory.appending(component: "catalog.sqlite"))
    await #expect(throws: StorageFailure.corrupt) { try await vault.recover(permit: grant) }
    #expect(FileManager.default.fileExists(atPath: abandoned.path))
    #expect(FileManager.default.fileExists(atPath: good.path))
    owner.lock()
    await #expect(throws: ReadingError.stale) { try await vault.recover(permit: grant) }
    other.close()
}

@Test(.libraryFixture) @MainActor
func recoveryReportsMissingBodiesWithoutForgettingTheLink() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let owner = WindowSession(scope: .ordinary)
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let permit = try owner.permit()
    let entry = try await store.saveTestManual(.original, response: dates.response("public"), permit: permit)
    let file = try #require(space.files.first(where: { $0.pathExtension == "body" }))
    try FileManager.default.removeItem(at: file)
    let report = try await store.recover(permit: permit)
    #expect(report.missing == 1)
    #expect(try await store.item(entry.item.id, permit: permit).reuse == .connectionRequired)
    owner.close()
}

@Test(.libraryFixture) @MainActor
func recoveryRefusesCleanupUntilEveryInterruptedSaveIsWellFormed() async throws {
    for scope in [Protection.ordinary, .protected] {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let owner = WindowSession(scope: scope, authenticator: StorageOwner())
        try await owner.unlock()
        let permit = try owner.permit()
        let store = LibraryStore(root: space.root, scope: scope)
        let files = await store.files
        let invalid = UUID()
        try CatalogDatabase.transaction(files, .write, permit: permit) {
            try $0.put(Data(repeating: 0x20, count: 36), id: invalid, kind: .recovery)
        }
        let staged = files.path(UUID(), staged: true)
        try Data([1]).write(to: staged)
        await #expect(throws: StorageFailure.corrupt) { try await store.recover(permit: permit) }
        #expect(FileManager.default.fileExists(atPath: staged.path))
        try CatalogDatabase.transaction(files, .write, permit: permit) {
            try $0.remove(invalid, kind: .recovery)
        }
        #expect(try await store.recover(permit: permit).stages == 1)
    }
}

@Test(.libraryFixture) @MainActor
func recoveryRefusesCleanupWhenAnUnknownRowMayOwnAPinnedBody() async throws {
    for scope in [Protection.ordinary, .protected] {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let dates = TestDates()
        let session = WindowSession(scope: scope, authenticator: StorageOwner())
        defer { session.close() }
        if scope == .protected { try await session.unlock() }
        let grant = try session.permit()
        let store = LibraryStore(root: space.root, scope: scope, now: { dates.now })
        let entry = try await store.saveTestManual(
            .original, response: dates.response("public"), permit: grant)
        let item = try await store.pin(entry.item.id, enabled: true, permit: grant)
        try #require(item.isPinned)
        let body = try #require(space.files.first(where: { $0.pathExtension == "body" }))
        let original = try Data(contentsOf: body)
        let files = await store.files
        let abandoned = files.path(UUID(), staged: true)
        try Data([1]).write(to: abandoned)
        func setKind(_ value: String) throws {
            var raw: OpaquePointer?
            let path = files.directory.appending(component: "catalog.sqlite").path
            try #require(sqlite3_open(path, &raw) == SQLITE_OK)
            defer { sqlite3_close(raw) }
            let query = "UPDATE objects SET kind = \(value) WHERE id = '\(item.id.uuidString)'"
            try #require(sqlite3_exec(raw, query, nil, nil, nil) == SQLITE_OK)
            try #require(sqlite3_changes(raw) == 1)
        }
        for value in ["127", "4294967297", "-1"] {
            try setKind(value)
            let fresh = LibraryStore(root: space.root, scope: scope, now: { dates.now })
            await #expect(throws: StorageFailure.corrupt) { try await fresh.recover(permit: grant) }
            #expect(FileManager.default.fileExists(atPath: abandoned.path))
            let restored = try? Data(contentsOf: body)
            #expect(restored == original)
        }
        try setKind(String(CatalogKind.document.rawValue))
        #expect(try await store.recover(permit: grant).stages == 1)
        #expect(try await store.item(item.id, permit: grant).isPinned)
    }
}

@Test(.libraryFixture) @MainActor
func recoveryDiscardsOnlyAbandonedViewMarkersAfterAuthenticatingTheCatalog() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let session = WindowSession(scope: .protected, authenticator: StorageOwner())
    let stranger = WindowSession(scope: .protected, authenticator: StorageOwner())
    defer {
        session.close()
        stranger.close()
    }
    try await session.unlock()
    try await stranger.unlock()
    let grant = try session.permit()
    let first = try await store.saveTestManual(
        .original, response: TestDates().response("public"), permit: grant
    ).item
    try await session.openSaved(first.id, from: store)
    let live = UUID()
    let idle = UUID()
    let folder = space.root.appending(component: "Protected.noindex")
    func location(_ id: UUID) -> URL { folder.appending(component: id.uuidString + ".view") }
    let bad = location(UUID())
    let symbolic = location(UUID())
    try Data([42]).write(to: bad)
    try FileManager.default.createSymbolicLink(at: symbolic, withDestinationURL: bad)
    _ = try await store.reserveRevision(idle, forReclaiming: true, permit: grant)
    var lease: RevisionLease? = try await store.reserveRevision(live, forReclaiming: false, permit: grant)
    await #expect(throws: StorageFailure.corrupt) { try await store.recover(permit: stranger.permit()) }
    #expect(FileManager.default.fileExists(atPath: location(idle).path))
    _ = try await store.recover(permit: grant)
    #expect(!FileManager.default.fileExists(atPath: location(idle).path))
    #expect(FileManager.default.fileExists(atPath: location(first.revision).path))
    #expect(FileManager.default.fileExists(atPath: location(live).path))
    #expect(lease != nil)
    lease = nil
    _ = try await store.recover(permit: grant)
    #expect(!FileManager.default.fileExists(atPath: location(live).path))
    #expect(try Data(contentsOf: bad) == Data([42]))
    #expect(try FileManager.default.destinationOfSymbolicLink(atPath: symbolic.path) == bad.path)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], [CatalogKind.window, .local]) @MainActor
func reclamationDoesNotLoseASaveWarningReclassifiedAsAnotherValidCatalogKind(
    scope: Protection, hiddenAs: CatalogKind
) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let newest = try await p.publish(.inserted)
    let target = try await p.size(newest)
    try await p.store.markPending(p.reader.captureProgress(.restoreWindow))
    p.reader.close()
    let files = await p.store.files
    func reclassify(from: CatalogKind, to: CatalogKind) throws {
        var raw: OpaquePointer?
        let path = files.directory.appending(component: "catalog.sqlite").path
        try #require(sqlite3_open(path, &raw) == SQLITE_OK)
        defer { sqlite3_close(raw) }
        let query = "UPDATE objects SET kind = \(to.rawValue) WHERE kind = \(from.rawValue)"
        try #require(sqlite3_exec(raw, query, nil, nil, nil) == SQLITE_OK)
        try #require(sqlite3_changes(raw) == 1)
    }
    try reclassify(from: .recovery, to: hiddenAs)
    let entry = try #require(try await p.store.linkedItems(permit: p.permit).first)
    let prompt = try await p.manager.reviewRemoval(.download, of: entry, in: p.store)
    await #expect(throws: StorageFailure.corrupt) { try await p.apply(target) }
    await #expect(throws: StorageFailure.corrupt) { try await p.manager.confirmRemoval(prompt) }
    let usage = try await p.store.downloadUsage(permit: p.permit)
    #expect(usage.count == 2 && usage.limit == .standard)
    #expect(p.space.files.filter { $0.pathExtension == "body" }.count == 2)
    await #expect(throws: StorageFailure.corrupt) { try await p.store.recover(permit: p.permit) }
}
