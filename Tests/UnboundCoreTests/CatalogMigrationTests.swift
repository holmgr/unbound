import Foundation
import SQLite3
import Testing
import UnboundFixtures

@testable import UnboundCore

/// Versions one and two share the same tables, context strings and pre-bookmark rows.
/// Change only the scratch file's version, never decode and re-encode its payloads.
private func catalogVersion(_ files: ManagedFiles, preparing sql: String? = nil) throws -> Int {
    var raw: OpaquePointer?
    let path = files.directory.appending(component: "catalog.sqlite").path
    try #require(sqlite3_open_v2(path, &raw, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK)
    defer { sqlite3_close(raw) }
    if let sql {
        try #require(sqlite3_exec(raw, sql, nil, nil, nil) == SQLITE_OK)
    }
    var statement: OpaquePointer?
    try #require(sqlite3_prepare_v2(raw, "PRAGMA user_version", -1, &statement, nil) == SQLITE_OK)
    defer { sqlite3_finalize(statement) }
    try #require(sqlite3_step(statement) == SQLITE_ROW)
    return Int(sqlite3_column_int(statement, 0))
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func catalogUpgradePreservesOpaqueRowsAndOfflineReading(scope: Protection) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let file = p.space.root.appending(component: "Bay.pdf")
    try ReferenceManual.pdf(.inserted).write(to: file)
    let local = LocalFiles()
    try await p.manager.openFile(file, using: local)
    let saved = try await p.manager.rememberLocal(in: p.store, using: local)
    try await p.store.markPending(p.reader.captureProgress(.restoreWindow))
    let files = await p.store.files
    func snapshot() throws -> [Data] {
        try CatalogDatabase.transaction(files, .read, permit: p.permit) { db in
            try db.kinds().flatMap { kind in
                try db.ids(kind).map { try #require(try db.read($0, kind: kind)) }
            }
        }
    }
    let original = try snapshot()
    #expect(try catalogVersion(files) == 2)
    try #require(try catalogVersion(files, preparing: "PRAGMA user_version=1") == 1)
    let cold = LibraryStore(root: p.space.root, scope: scope)
    let fresh = WindowSession(scope: scope, authenticator: p.owner)
    defer { fresh.close() }
    if scope == .protected { try await fresh.unlock() }
    let report = try await cold.recover(permit: fresh.permit())
    #expect(report.interrupted == 1 && report.missing == 0 && report.orphans == 0)
    #expect(try catalogVersion(files) == 2)
    let unchanged = try snapshot() == original
    #expect(unchanged)
    let reading = try await fresh.openSaved(p.first.id, from: cold)
    #expect(reading.anchor == SourcePosition(page: 1, offset: 334))
    let reopened = try await fresh.reopenLocal(saved, from: cold, using: local)
    #expect(reopened.document == saved)
}

@Test(.libraryFixture) @MainActor
func catalogUpgradeRefusesDamagedRowsOrAnUnrelatedPrivateKeyWithoutAdvancing() async throws {
    let p = try await HistoryLibrary(.protected)
    defer { p.close() }
    let files = await p.store.files
    try #require(try catalogVersion(files, preparing: "PRAGMA user_version=1") == 1)
    let other = WindowSession(scope: .protected, authenticator: StorageOwner())
    defer { other.close() }
    try await other.unlock()
    #expect(throws: StorageFailure.corrupt) {
        try CatalogDatabase.transaction(files, .read, permit: other.permit()) { _ in }
    }
    #expect(try catalogVersion(files, preparing: "UPDATE objects SET payload=zeroblob(32) WHERE kind=1") == 1)
    #expect(throws: StorageFailure.corrupt) {
        try CatalogDatabase.transaction(files, .write, permit: p.permit) { _ in }
    }
    #expect(try catalogVersion(files) == 1)
}

@Test(.libraryFixture, arguments: [1, 2]) @MainActor
func catalogUpgradeRejectsAProtectedCatalogPlacedInAnOrdinaryDirectory(version: Int) async throws {
    let p = try await HistoryLibrary(.protected)
    defer { p.close() }
    let files = await p.store.files
    try #require(try catalogVersion(files, preparing: "PRAGMA user_version=\(version)") == version)
    let ordinary = ManagedFiles(root: p.space.root, scope: .ordinary)
    try ordinary.prepare()
    try FileManager.default.copyItem(
        at: files.directory.appending(component: "catalog.sqlite"),
        to: ordinary.directory.appending(component: "catalog.sqlite"))
    let session = WindowSession(scope: .ordinary)
    defer { session.close() }
    #expect(throws: StorageFailure.incompatible) {
        try CatalogDatabase.transaction(ordinary, .write, permit: session.permit()) { _ in }
    }
    #expect(try catalogVersion(ordinary) == version)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func catalogUpgradeCanResumeAfterInterruptedCommit(scope: Protection) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let files = await p.store.files
    try #require(try catalogVersion(files, preparing: "PRAGMA user_version=1") == 1)
    let cold = LibraryStore(
        root: p.space.root, scope: scope, now: { Date() },
        checkpoint: { boundary in
            if boundary == .willCommitUpgrade {
                withUnsafeCurrentTask { $0?.cancel() }
            }
        })
    let work = Task { try await cold.recover(permit: p.permit) }
    await #expect(throws: CancellationError.self) { try await work.value }
    #expect(try catalogVersion(files) == 1)
    _ = try await p.store.recover(permit: p.permit)
    #expect(try catalogVersion(files) == 2)
    #expect(try await p.store.item(p.first.id, permit: p.permit).revision == p.first.revision)
}
