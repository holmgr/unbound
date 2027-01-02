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

        init(_ space: ScratchSpace, scope: Protection, existing: Bool = false) throws {
            library = ImportedLibrary(support: space.root)
            let ordinary = try existing ? library.open() : library.create()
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

    @Test(.libraryFixture)
    func snapshotRestoresBothCollectionsAndRejectsMixedCaptures() throws {
        let source = try ScratchSpace()
        defer { try? source.remove() }
        let first = try ScratchSpace()
        defer { try? first.remove() }
        let second = try ScratchSpace()
        defer { try? second.remove() }
        let target = try ScratchSpace()
        defer { try? target.remove() }
        let ordinary = try Fixture(source, scope: .ordinary)
        let hidden = try Fixture(source, scope: .protected, existing: true)
        let original = ReferenceManual.pdf(.original)
        let staged = try ordinary.seed(original, staged: true)
        let privateBody = try hidden.seed(ReferenceManual.pdf(.original, sentinel: UUID()))
        let backup = ImportedLibrary(support: first.root)
        let restored = ImportedLibrary(support: second.root)
        let destination = ImportedLibrary(support: target.root)
        let keys = hidden.keys
        #expect(throws: StorageFailure.conflict) {
            try hidden.library.snapshot(into: backup, using: FixtureItems().adapter())
        }
        try hidden.library.snapshot(into: backup, using: keys)
        let before = hidden.items.values
        #expect(throws: StorageFailure.conflict) { try backup.reviewRetirement(using: keys) }
        #expect(throws: StorageFailure.conflict) { try backup.resumeRetirement(using: keys) }
        #expect(throws: StorageFailure.conflict) { try backup.setUpPrivate(using: keys) }
        #expect(hidden.items.values == before)
        #expect(try hidden.reopen() == hidden.instance)
        try backup.snapshot(into: restored, using: keys)
        #expect(try restored.open() == ordinary.instance)
        #expect(try restored.openPrivate(using: keys) == hidden.instance)
        let root = second.root.appending(component: restored.live)
        let files = ManagedFiles(root: root, scope: .ordinary)
        #expect(try files.read(staged, staged: true, permit: ordinary.permit) == original)
        let sealed = ManagedFiles(root: root, scope: .protected)
        let copy = try Data(contentsOf: sealed.path(privateBody.id, staged: false))
        let input = try Data(contentsOf: hidden.files.path(privateBody.id, staged: false))
        #expect(copy == input)
        let manager = FileManager.default
        try manager.removeItem(at: sealed.directory)
        #expect(throws: StorageFailure.conflict) { try restored.snapshot(into: destination, using: keys) }
        #expect(throws: StorageFailure.conflict) {
            try restored.snapshot(into: destination, using: FixtureItems().adapter())
        }
        #expect(throws: StorageFailure.conflict) { try restored.reviewRetirement(using: keys) }
        try manager.copyItem(
            at: first.root.appending(path: backup.live + "/Protected.noindex"), to: sealed.directory)
        #expect(throws: StorageFailure.conflict) { try restored.snapshot(into: destination, using: keys) }
        #expect(throws: StorageFailure.conflict) { try restored.openPrivate(using: keys) }
        #expect(target.files.isEmpty)
    }
}

extension ImportedBodyTests {
    @Test(.libraryFixture)
    func relocatedLiveCopyCannotControlOriginalEnrollment() throws {
        let home = try ScratchSpace()
        defer { try? home.remove() }
        let other = try ScratchSpace()
        defer { try? other.remove() }
        let fixture = try Fixture(home, scope: .protected)
        let copy = ImportedLibrary(support: other.root)
        let manager = FileManager.default
        try manager.copyItem(
            at: home.root.appending(component: copy.live),
            to: other.root.appending(component: copy.live))
        #expect(throws: StorageFailure.conflict) { try copy.reviewRetirement(using: fixture.keys) }
        #expect(throws: StorageFailure.conflict) { try copy.openPrivate(using: fixture.keys) }
        #expect(try fixture.reopen() == fixture.instance)
        let renamed = other.root.appending(component: "renamed")
        try manager.moveItem(at: home.root, to: renamed)
        #expect(try ImportedLibrary(support: renamed).openPrivate(using: fixture.keys) == fixture.instance)
    }
}

extension ImportedBodyTests {
    @Test(.libraryFixture, arguments: [Protection.ordinary, .protected])
    func recoverOnlyToVacantOriginalHome(scope: Protection) throws {
        let home = try ScratchSpace()
        defer { try? home.remove() }
        let other = try ScratchSpace()
        defer { try? other.remove() }
        let archive = try ScratchSpace()
        defer { try? archive.remove() }
        let fixture = try Fixture(home, scope: scope)
        let bytes = ReferenceManual.pdf(.original)
        let body = try fixture.seed(bytes)
        let library = fixture.library
        let keys = fixture.keys
        let owner = try library.open()
        let backup = ImportedLibrary(support: archive.root)
        let unrelated = ImportedLibrary(support: other.root)
        try library.snapshot(into: backup, using: keys)
        #expect(throws: StorageFailure.conflict) { try backup.restore(into: library, using: keys) }
        #expect(throws: StorageFailure.conflict) { try backup.restore(into: unrelated, using: keys) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: other.root.path).isEmpty)
        let displaced = other.root.appending(component: unrelated.live)
        try FileManager.default.moveItem(at: home.root.appending(component: library.live), to: displaced)
        #expect(throws: StorageFailure.conflict) { try backup.snapshot(into: library, using: keys) }
        if scope == .protected {
            let name = "protected-key-v1." + fixture.instance.uuidString
            let removed = fixture.items.values.removeValue(forKey: name)
            let key = try #require(removed)
            #expect(throws: StorageFailure.notFound) { try backup.restore(into: library, using: keys) }
            fixture.items.values[name] = key
        }
        // A damaged restore must leave the live name vacant for a clean retry.
        let attempts = home.root.appending(component: "UnboundLibrary.snapshot.noindex")
        var damaged = false
        #expect(throws: StorageFailure.corrupt) {
            try backup.restore(into: library, using: keys) {
                let roots = try FileManager.default.contentsOfDirectory(
                    at: attempts, includingPropertiesForKeys: nil)
                let stage = try #require(roots.first)
                let files = ManagedFiles(root: stage, scope: scope)
                try Data().write(to: files.path(body.id, staged: false))
                damaged = true
            }
        }
        try #require(damaged)
        try #require(throws: StorageFailure.notFound) { try library.open() }
        try backup.restore(into: library, using: keys)
        for _ in 0..<2 {
            let reopened = ImportedLibrary(support: home.root)
            #expect(try reopened.withWriter { $0 } == owner)
            #expect(try fixture.reopen() == fixture.instance)
            #expect(try fixture.files.read(body, staged: false, permit: fixture.permit) == bytes)
        }
        #expect(throws: StorageFailure.conflict) { try backup.withWriter { $0 } }
        #expect(throws: StorageFailure.conflict) { try unrelated.withWriter { $0 } }
        if scope == .protected {
            let review = try library.reviewRetirement(using: keys)
            try library.retire(review, using: keys)
            #expect(fixture.items.values.isEmpty)
        } else {
            _ = try library.setUpPrivate(using: keys)
        }
        #expect(try library.open() == owner)
    }
}

extension ImportedBodyTests {
    @Test(.libraryFixture, arguments: ["lost", "changed", "cancelled", "full"])
    func interruptedRestoreIsRetryableAndRequiresCurrentKey(failure: String) throws {
        let home = try ScratchSpace()
        defer { try? home.remove() }
        let archive = try ScratchSpace()
        defer { try? archive.remove() }
        let fixture = try Fixture(home, scope: .protected)
        _ = try fixture.seed(ReferenceManual.pdf(.original))
        let library = fixture.library
        let backup = ImportedLibrary(support: archive.root)
        let keys = fixture.keys
        try library.snapshot(into: backup, using: keys)
        let manager = FileManager.default
        let displaced = home.root.appending(component: "displaced")
        try manager.moveItem(at: home.root.appending(component: library.live), to: displaced)
        let original = fixture.items.values
        let name = "protected-key-v1." + fixture.instance.uuidString
        func interrupt() throws {
            try backup.restore(into: library, using: keys) {
                switch failure {
                case "lost": fixture.items.values[name] = nil
                case "changed": fixture.items.values[name] = Data(repeating: 42, count: 32)
                case "full": throw StorageFailure.outOfSpace
                default: throw CancellationError()
                }
            }
        }
        switch failure {
        case "lost": #expect(throws: StorageFailure.notFound) { try interrupt() }
        case "changed": #expect(throws: StorageFailure.corrupt) { try interrupt() }
        case "full": #expect(throws: StorageFailure.outOfSpace) { try interrupt() }
        default: #expect(throws: CancellationError.self) { try interrupt() }
        }
        #expect(throws: StorageFailure.notFound) { try library.open() }
        #expect(throws: StorageFailure.conflict) { try library.create() }
        fixture.items.values = original
        try backup.restore(into: library, using: keys)
        #expect(try fixture.reopen() == fixture.instance)
        #expect(manager.fileExists(atPath: displaced.path))
    }
}
