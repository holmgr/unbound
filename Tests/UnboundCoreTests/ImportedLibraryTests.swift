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
