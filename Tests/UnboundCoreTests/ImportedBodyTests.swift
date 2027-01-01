import Foundation
import SQLite3
import Testing
import UnboundFixtures

@testable import UnboundCore

struct ImportedBodyTests {
    /// Seed only disposable stores. No production import entry point is involved.
    struct Fixture {
        let library: ImportedLibrary
        let files: ManagedFiles
        let instance: UUID
        let permit: SessionPermit
        let keys: ImportedKeychain
        let items = FixtureItems()

        init(_ space: ScratchSpace, scope: Protection) throws {
            library = ImportedLibrary(support: space.root)
            let ordinary = try library.create()
            keys = try items.adapter()
            files = ManagedFiles(
                root: space.root.appending(component: "UnboundLibrary.noindex"), scope: scope)
            if scope == .protected {
                instance = try library.setUpPrivate(using: keys)
                let state = try #require(try keys.control())
                permit = SessionPermit(key: try keys.readKey(state))
            } else {
                instance = ordinary
                permit = SessionPermit()
            }
        }

        func reopen() throws -> UUID {
            try files.scope == .protected ? library.openPrivate(using: keys) : library.open()
        }

        func seed(
            _ bytes: Data, document: UUID = UUID(), staged: Bool = false, owner: UUID? = nil
        ) throws -> BodyReceipt {
            var stream = BodyStream(scope: files.scope, limit: bytes.count)
            let handle = try files.create(stream.id)
            try stream.append(bytes, permit: permit) { try files.write($0, handle: handle) }
            let receipt = try stream.finish(permit: permit) { try files.write($0, handle: handle) }
            try files.finish(handle)
            if !staged { try files.install(receipt.id) }
            let record = ImportedBody(
                instance: owner ?? instance, document: document, receipt: receipt, staged: staged)
            let data = try record.encoded(using: permit)
            let hex = data.map { String(format: "%02x", $0) }.joined()
            let sql = "INSERT INTO bodies VALUES ('\(receipt.id.uuidString)', X'\(hex)')"
            var db: OpaquePointer?
            defer { sqlite3_close(db) }
            let path = files.directory.appending(component: "catalog.sqlite").path
            try #require(sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK)
            try #require(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
            return receipt
        }
    }

    @Test(.libraryFixture, arguments: [Protection.ordinary, .protected])
    func recoverEveryOwnedEditionWithoutEviction(scope: Protection) throws {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let fixture = try Fixture(space, scope: scope)
        let document = UUID()
        let marker = UUID()
        let bytes = ReferenceManual.pdf(.original, sentinel: marker)
        let staged = try fixture.seed(bytes, staged: true)
        // The current, deferred, previous, displayed and deleted editions have
        // identical retention rights. Each owns independent bytes.
        let editions = try (0..<5).map { i in
            try fixture.seed(bytes, document: i == 4 ? UUID() : document)
        }
        for _ in 0..<2 {
            #expect(try fixture.reopen() == fixture.instance)
            #expect(try fixture.files.read(staged, staged: true, permit: fixture.permit) == bytes)
            for receipt in editions {
                #expect(try fixture.files.read(receipt, staged: false, permit: fixture.permit) == bytes)
            }
        }
        if scope == .protected {
            let probe = MarkerCheck(marker)
            for file in space.files
            where file.deletingLastPathComponent().path == fixture.files.directory.path {
                let data = try Data(contentsOf: file)
                #expect(!probe.detects(data))
                #expect(data.range(of: Data(document.uuidString.utf8)) == nil)
                #expect(data.range(of: staged.digest) == nil)
            }
        }
    }

    @Test(.libraryFixture, arguments: ["missing", "corrupt", "foreign", "unowned", "linked"])
    func preserveAllEvidenceOnUncertainOwnership(failure: String) throws {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let fixture = try Fixture(space, scope: .ordinary)
        let bytes = ReferenceManual.pdf(.original)
        let good = try fixture.seed(bytes)
        let other = try fixture.seed(bytes, owner: failure == "foreign" ? UUID() : nil)
        let path = fixture.files.path(other.id, staged: false)
        let extra = fixture.files.path(UUID(), staged: true)
        let manager = FileManager.default
        switch failure {
        case "missing": try manager.removeItem(at: path)
        case "corrupt": try Data([1]).write(to: path)
        case "unowned": try bytes.write(to: extra)
        case "linked": try manager.linkItem(at: path, to: extra)
        default: break
        }
        let before = Set(space.files)
        #expect(throws: StorageFailure.corrupt) { try fixture.reopen() }
        #expect(try fixture.files.read(good, staged: false, permit: fixture.permit) == bytes)
        #expect(Set(space.files) == before)
    }

    @Test(.libraryFixture)
    func confirmedRemovalAfterKeyLossIncludesStagedAndInstalledFiles() throws {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let fixture = try Fixture(space, scope: .protected)
        let ordinary = try fixture.library.open()
        let bytes = ReferenceManual.pdf(.original)
        _ = try fixture.seed(bytes, staged: true)
        _ = try fixture.seed(bytes)
        fixture.items.values["protected-key-v1." + fixture.instance.uuidString] = nil
        let review = try fixture.library.reviewRetirement(using: fixture.keys)
        try fixture.library.retire(review, using: fixture.keys)
        #expect(!FileManager.default.fileExists(atPath: fixture.files.directory.path))
        #expect(fixture.items.values.isEmpty)
        #expect(try fixture.library.open() == ordinary)
    }
}
