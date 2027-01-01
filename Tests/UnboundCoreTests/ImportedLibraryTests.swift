import Foundation
import SQLite3
import Testing

@testable import UnboundCore

struct ImportedLibraryTests {
    @Test(.libraryFixture)
    func setupAndReopenAreDistinctAndExclusive() throws {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let old = space.root.appending(component: "Unbound")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: false)
        let sentinel = old.appending(component: "fixture")
        let bytes = Data(UUID().uuidString.utf8)
        try bytes.write(to: sentinel)
        let library = ImportedLibrary(support: space.root)
        #expect(throws: StorageFailure.notFound) { try library.open() }
        let instance = try library.create()
        #expect(throws: StorageFailure.conflict) { try library.create() }
        for _ in 0..<2 {
            let reopened = ImportedLibrary(support: space.root)
            try reopened.withWriter { current in
                #expect(current == instance)
                #expect(throws: StorageFailure.conflict) { try library.open() }
            }
        }
        #expect(try Data(contentsOf: sentinel) == bytes)
        let root = space.root.appending(component: "UnboundLibrary.noindex")
        #expect(!FileManager.default.fileExists(atPath: root.appending(component: "Protected.noindex").path))
        let catalog = root.appending(path: "Ordinary.noindex/catalog.sqlite")
        try FileManager.default.removeItem(at: catalog)
        #expect(throws: StorageFailure.corrupt) { try library.open() }
        #expect(throws: StorageFailure.conflict) { try library.create() }
        #expect(!FileManager.default.fileExists(atPath: catalog.path))
    }

    @Test(.libraryFixture)
    func setupResumesOnlyAnIntactUnpublishedCatalog() throws {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let library = ImportedLibrary(support: space.root)
        var pending: UUID?
        #expect(throws: StorageFailure.outOfSpace) {
            try library.create { id in
                pending = id
                throw StorageFailure.outOfSpace
            }
        }
        let id = try #require(pending)
        #expect(throws: StorageFailure.notFound) { try library.open() }
        #expect(try library.create() == id)
        #expect(try library.open() == id)
    }

    @Test(.libraryFixture)
    func refuseAnUnknownSchemaWithoutResettingIt() throws {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let library = ImportedLibrary(support: space.root)
        _ = try library.create()
        let path = space.root.appending(path: "UnboundLibrary.noindex/Ordinary.noindex/catalog.sqlite")
        var db: OpaquePointer?
        try #require(sqlite3_open_v2(path.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK)
        try #require(sqlite3_exec(db, "PRAGMA user_version=127", nil, nil, nil) == SQLITE_OK)
        sqlite3_close(db)
        for _ in 0..<2 {
            #expect(throws: StorageFailure.incompatible) { try library.open() }
        }
    }
}

extension ImportedLibraryTests {
    @Test(.libraryFixture)
    func rejectSubstitutedCatalogEvenWhenTheSchemaMatches() throws {
        let first = try ScratchSpace()
        defer { try? first.remove() }
        let second = try ScratchSpace()
        defer { try? second.remove() }
        let library = ImportedLibrary(support: first.root)
        _ = try library.create()
        _ = try ImportedLibrary(support: second.root).create()
        let relative = "UnboundLibrary.noindex/Ordinary.noindex/catalog.sqlite"
        let target = first.root.appending(path: relative)
        let replacement = try Data(contentsOf: second.root.appending(path: relative))
        try replacement.write(to: target, options: .atomic)
        #expect(throws: StorageFailure.corrupt) { try library.open() }
        #expect(try Data(contentsOf: target) == replacement)
    }

    @Test(.libraryFixture)
    func rejectUnownedSetupContentsBeforePublication() throws {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let library = ImportedLibrary(support: space.root)
        let extra = space.root.appending(path: "UnboundLibrary.setup.noindex/Protected.noindex")
        let bytes = Data(UUID().uuidString.utf8)
        #expect(throws: StorageFailure.corrupt) {
            try library.create { _ in try bytes.write(to: extra) }
        }
        #expect(throws: StorageFailure.corrupt) { try library.create() }
        #expect(try Data(contentsOf: extra) == bytes)
        #expect(throws: StorageFailure.notFound) { try library.open() }
    }
}

extension ImportedLibraryTests {
    @Test(.libraryFixture, arguments: ["PRAGMA user_version=127", "CREATE TABLE unexpected (n INTEGER)"])
    func rejectUnknownCatalogWithoutCheckpointingItsWAL(_ change: String) throws {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let library = ImportedLibrary(support: space.root)
        _ = try library.create()
        let folder = space.root.appending(path: "UnboundLibrary.noindex/Ordinary.noindex")
        let main = folder.appending(component: "catalog.sqlite")
        let wal = folder.appending(component: "catalog.sqlite-wal")
        let shm = folder.appending(component: "catalog.sqlite-shm")
        var db: OpaquePointer?
        try #require(sqlite3_open_v2(main.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK)
        try #require(sqlite3_exec(db, change, nil, nil, nil) == SQLITE_OK)
        // Capture the on-disk state before the final close can checkpoint.
        let original = try Data(contentsOf: main)
        let committed = try Data(contentsOf: wal)
        sqlite3_close(db)
        try #require(!committed.isEmpty)
        if FileManager.default.fileExists(atPath: shm.path) { try FileManager.default.removeItem(at: shm) }
        try original.write(to: main, options: .atomic)
        try committed.write(to: wal, options: .atomic)
        #expect(throws: StorageFailure.incompatible) { try library.open() }
        #expect(try Data(contentsOf: main) == original)
        #expect(try Data(contentsOf: wal) == committed)
    }
}

extension ImportedLibraryTests {
    @Test(.libraryFixture, arguments: [0, 1, 2, 3])
    func recoverOnlyEmptySetupSteps(_ step: Int) throws {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let stage = space.root.appending(component: "UnboundLibrary.setup.noindex")
        let instance = UUID()
        let marker = stage.appending(component: "instance." + instance.uuidString)
        let ordinary = stage.appending(component: "Ordinary.noindex")
        let manager = FileManager.default
        try manager.createDirectory(at: stage, withIntermediateDirectories: false)
        if step >= 1 { try manager.createDirectory(at: marker, withIntermediateDirectories: false) }
        if step >= 2 { try manager.createDirectory(at: ordinary, withIntermediateDirectories: false) }
        if step == 3 { try Data().write(to: ordinary.appending(component: "catalog.sqlite")) }
        let library = ImportedLibrary(support: space.root)
        let id = try library.create()
        if step > 0 { #expect(id == instance) }
        #expect(try library.open() == id)
    }

    @Test(.libraryFixture)
    func leaveUnrecognizedSetupUntouched() throws {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let stage = space.root.appending(component: "UnboundLibrary.setup.noindex")
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false)
        let unknown = stage.appending(component: "instance.partial")
        let bytes = Data("incomplete".utf8)
        try bytes.write(to: unknown)
        #expect(throws: StorageFailure.corrupt) { try ImportedLibrary(support: space.root).create() }
        #expect(try Data(contentsOf: unknown) == bytes)
        #expect(try FileManager.default.contentsOfDirectory(atPath: stage.path) == ["instance.partial"])
    }
}

extension ImportedLibraryTests {
    @Test(.libraryFixture)
    func snapshotIncludesCommittedWALAndRestoresIntoEmptyStorageOnly() throws {
        let source = try ScratchSpace()
        defer { try? source.remove() }
        let backup = try ScratchSpace()
        defer { try? backup.remove() }
        let restore = try ScratchSpace()
        defer { try? restore.remove() }
        let library = ImportedLibrary(support: source.root)
        let instance = try library.create()
        let relative = "UnboundLibrary.noindex/Ordinary.noindex/catalog.sqlite"
        let path = source.root.appending(path: relative)
        var db: OpaquePointer?
        try #require(sqlite3_open_v2(path.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK)
        defer { sqlite3_close(db) }
        // The base file alone is incompatible. Only the WAL contains the accepted version.
        let change = "PRAGMA user_version=127; PRAGMA wal_checkpoint(TRUNCATE); PRAGMA user_version=1;"
        try #require(sqlite3_exec(db, change, nil, nil, nil) == SQLITE_OK)
        let base = try Data(contentsOf: path)
        try #require(base[63] == 127)
        let keys = try FixtureItems().adapter()
        let snapshot = ImportedLibrary(support: backup.root)
        try library.snapshot(into: snapshot, using: keys)
        #expect(try snapshot.open() == instance)
        #expect(try Data(contentsOf: path) == base)
        let recovered = ImportedLibrary(support: restore.root)
        try snapshot.snapshot(into: recovered, using: keys)
        #expect(try recovered.open() == instance)
        #expect(throws: StorageFailure.conflict) { try snapshot.snapshot(into: recovered, using: keys) }
        #expect(try recovered.open() == instance)
    }
}

extension ImportedLibraryTests {
    @Test(.libraryFixture, arguments: [false, true])
    func recoverOnlyUncommittedSetupSchema(unknown: Bool) throws {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let stage = space.root.appending(component: "UnboundLibrary.setup.noindex")
        let instance = UUID()
        let marker = stage.appending(component: "instance." + instance.uuidString)
        let ordinary = stage.appending(component: "Ordinary.noindex")
        try FileManager.default.createDirectory(at: marker, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: ordinary, withIntermediateDirectories: false)
        let path = ordinary.appending(component: "catalog.sqlite")
        var db: OpaquePointer?
        try #require(sqlite3_open(path.path, &db) == SQLITE_OK)
        let change = unknown ? "CREATE TABLE other(n);" : "BEGIN; CREATE TABLE library (instance TEXT);"
        try #require(sqlite3_exec(db, "PRAGMA journal_mode=WAL;" + change, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(db)
        let library = ImportedLibrary(support: space.root)
        if unknown {
            #expect(throws: StorageFailure.incompatible) { try library.create() }
            #expect(throws: StorageFailure.notFound) { try library.open() }
        } else {
            #expect(try library.create() == instance)
            #expect(try library.open() == instance)
        }
    }

    @Test(.libraryFixture)
    func interruptedSnapshotBlocksNewSetup() throws {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let partial = space.root.appending(component: "UnboundLibrary.snapshot.noindex")
        try FileManager.default.createDirectory(at: partial, withIntermediateDirectories: false)
        #expect(throws: StorageFailure.conflict) { try ImportedLibrary(support: space.root).create() }
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: space.root.path) == [
                partial.lastPathComponent
            ])
    }
}
