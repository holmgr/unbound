import Foundation
import SQLite3
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture) @MainActor
func catalogEncryptsMetadataBeforeItReachesSQLiteAndReopensWithoutWindowState() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let privateFiles = ManagedFiles(root: space.root, scope: .protected)
    let ordinaryFiles = ManagedFiles(root: space.root, scope: .ordinary)
    let credentials = StorageOwner()
    let owner = WindowSession(scope: .protected, authenticator: credentials)
    let other = WindowSession(scope: .protected, authenticator: credentials)
    let ordinary = WindowSession(scope: .ordinary)
    let marker = UUID()
    let check = MarkerCheck(marker)
    let payload = Data("https://example.invalid/book?name=\(marker.uuidString)".utf8)
    let id = UUID()
    try await owner.unlock()
    let grant = try owner.permit()
    try CatalogDatabase.transaction(privateFiles, .write, permit: grant) {
        (db: CatalogDatabase) throws -> Void in
        try db.put(payload, id: id)
        try db.put(payload, id: id, kind: .recovery)
        #expect(try db.ids(.document) == [id])
        #expect(try db.ids(.recovery) == [id])
        let hidden = try !check.detectsFiles(in: space.root)
        #expect(hidden)
        #expect(space.files.contains { $0.lastPathComponent.hasSuffix("-wal") })
    }
    owner.lock()
    let hidden = try !check.detectsFiles(in: space.root)
    #expect(hidden)
    #expect(throws: ReadingError.stale) {
        try CatalogDatabase.transaction(privateFiles, .read, permit: grant) { _ in }
    }
    try await other.unlock()
    try CatalogDatabase.transaction(privateFiles, .read, permit: other.permit()) {
        (db: CatalogDatabase) throws -> Void in
        let actual = try db.read(id) == payload
        let recovery = try db.read(id, kind: .recovery) == payload
        #expect(actual && recovery)
        #expect(throws: StorageFailure.conflict) { try db.remove(id) }
    }
    try CatalogDatabase.transaction(ordinaryFiles, .read, permit: ordinary.permit()) {
        (db: CatalogDatabase) throws -> Void in
        #expect(try db.ids(.document).isEmpty)
    }
    #expect(throws: ReadingError.restricted) {
        try CatalogDatabase.transaction(privateFiles, .write, permit: ordinary.permit()) { _ in }
    }
    let unrelated = WindowSession(scope: .protected, authenticator: StorageOwner())
    try await unrelated.unlock()
    #expect(throws: StorageFailure.corrupt) {
        try CatalogDatabase.transaction(privateFiles, .read, permit: unrelated.permit()) {
            (db: CatalogDatabase) throws -> Void in
            _ = try db.read(id)
        }
    }
    try CatalogDatabase.transaction(privateFiles, .write, permit: other.permit()) {
        (db: CatalogDatabase) throws -> Void in
        try db.remove(id)
        #expect(try db.read(id) == nil)
        #expect(try db.ids(.recovery) == [id])
    }
    other.close()
}

@Test(.libraryFixture) @MainActor
func interruptedTransactionsRetainTheLastCommitAndItsRecoveryMarker() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let files = ManagedFiles(root: space.root, scope: .protected)
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    try await owner.unlock()
    let id = UUID()
    let grant = try owner.permit()
    try CatalogDatabase.transaction(files, .write, permit: grant) { (db: CatalogDatabase) throws -> Void in
        try db.put(Data([1]), id: id)
        try db.put(Data([2]), id: id, kind: .recovery)
    }
    #expect(throws: StorageFailure.outOfSpace) {
        try CatalogDatabase.transaction(files, .write, permit: grant) {
            (db: CatalogDatabase) throws -> Void in
            try db.put(Data([3]), id: id)
            try db.remove(id, kind: .recovery)
            throw StorageFailure.outOfSpace
        }
    }
    #expect(throws: ReadingError.stale) {
        try CatalogDatabase.transaction(files, .write, permit: grant) {
            (db: CatalogDatabase) throws -> Void in
            try db.put(Data([4]), id: id)
            try db.remove(id, kind: .recovery)
            owner.lock()
        }
    }
    try await owner.unlock()
    try CatalogDatabase.transaction(files, .read, permit: owner.permit()) {
        (db: CatalogDatabase) throws -> Void in
        #expect(try db.read(id) == Data([1]))
        #expect(try db.read(id, kind: .recovery) == Data([2]))
    }
    owner.close()
}

@Test(.libraryFixture) @MainActor
func futureCatalogIsNeverReinitializedOrSilentlyReplaced() throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let files = ManagedFiles(root: space.root, scope: .ordinary)
    try files.prepare()
    let owner = WindowSession(scope: .ordinary)
    let path = files.directory.appending(component: "catalog.sqlite").path
    var raw: OpaquePointer?
    try #require(sqlite3_open(path, &raw) == SQLITE_OK)
    try #require(sqlite3_exec(raw, "PRAGMA user_version=127", nil, nil, nil) == SQLITE_OK)
    try #require(sqlite3_close(raw) == SQLITE_OK)
    #expect(throws: StorageFailure.incompatible) {
        try CatalogDatabase.transaction(files, .write, permit: owner.permit()) { _ in }
    }
    owner.close()
}

@Test(.libraryFixture) @MainActor
func catalogRefusesALinkAtTheActualDatabasePath() throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let files = ManagedFiles(root: space.root, scope: .ordinary)
    try files.prepare()
    let owner = WindowSession(scope: .ordinary)
    let target = space.root.appending(component: "unrelated")
    try Data().write(to: target)
    try FileManager.default.createSymbolicLink(
        at: files.directory.appending(component: "catalog.sqlite"),
        withDestinationURL: target)
    #expect(throws: StorageFailure.unavailable) {
        try CatalogDatabase.transaction(files, .write, permit: owner.permit()) { _ in }
    }
    #expect(try Data(contentsOf: target).isEmpty)
    owner.close()
}

@Test(.libraryFixture) @MainActor
func missingOrCorruptLibraryProofNeverReenrollsAnExistingCatalog() async throws {
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    try await owner.unlock()
    let grant = try owner.permit()
    for mutation in ["DELETE FROM library_key", "UPDATE library_key SET proof=zeroblob(length(proof))"] {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let files = ManagedFiles(root: space.root, scope: .protected)
        try CatalogDatabase.transaction(files, .write, permit: grant) { db in
            try db.put(Data([1, 2]), id: UUID())
        }
        let path = files.directory.appending(component: "catalog.sqlite").path
        var raw: OpaquePointer?
        try #require(sqlite3_open(path, &raw) == SQLITE_OK)
        try #require(sqlite3_exec(raw, mutation, nil, nil, nil) == SQLITE_OK)
        try #require(sqlite3_close(raw) == SQLITE_OK)
        #expect(throws: StorageFailure.corrupt) {
            try CatalogDatabase.transaction(files, .write, permit: grant) { db in
                try db.put(Data([3, 4]), id: UUID())
            }
        }
        #expect(throws: StorageFailure.corrupt) {
            try CatalogDatabase.transaction(files, .read, permit: grant) { try $0.ids(.document) }
        }
    }
    owner.close()
}
