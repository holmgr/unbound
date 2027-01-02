import CryptoKit
import Darwin
import Foundation
import SQLite3

/// Isolated library store. Only explicit setup can create a catalog.
/// The existing reader and its cache recovery never use this root.
package struct ImportedLibrary: Sendable {
    package init(support: URL) {
        self.support = support
    }

    let support: URL
    private static let schema =
        "CREATE TABLE library (instance TEXT PRIMARY KEY NOT NULL, capture TEXT NOT NULL) STRICT"
    let live = "UnboundLibrary.noindex"
    private let snapshotStage = "UnboundLibrary.snapshot.noindex"
    private let preparing = "UnboundLibrary.setup.noindex"

    package func create(beforePublish: (UUID) throws -> Void = { _ in }) throws -> UUID {
        try Task.checkCancellation()
        return try directory(support, exclusive: true) { parent in
            for name in [live, snapshotStage] {
                var info = stat()
                guard fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) != 0, errno == ENOENT
                else { throw StorageFailure.conflict }
            }
            let fresh = mkdirat(parent, preparing, 0o700) == 0
            guard fresh || errno == EEXIST else { throw Self.ioFailure() }
            let stage = support.appending(component: preparing)
            return try directory(stage, exclusive: true) { root in
                let names = Set(try FileManager.default.contentsOfDirectory(atPath: stage.path))
                if names.isEmpty {
                    // One atomic directory entry records intent without a partially written UUID.
                    guard mkdirat(root, "instance." + UUID().uuidString, 0o700) == 0 else {
                        throw Self.ioFailure()
                    }
                }
                let id = try identity(in: stage)
                guard names.isSubset(of: ["instance." + id.uuidString, "Ordinary.noindex"])
                else { throw StorageFailure.corrupt }
                if !names.contains("Ordinary.noindex") {
                    guard mkdirat(root, "Ordinary.noindex", 0o700) == 0 else { throw Self.ioFailure() }
                }
                guard fsync(root) == 0, fsync(parent) == 0 else { throw Self.ioFailure() }
                try catalog(in: stage, instance: id, preparing: true)
                try beforePublish(id)
                guard try identity(in: stage) == id,
                    Set(try FileManager.default.contentsOfDirectory(atPath: stage.path))
                        == ["instance." + id.uuidString, "Ordinary.noindex"]
                else { throw StorageFailure.corrupt }
                try catalog(in: stage, instance: id)
                try Task.checkCancellation()
                try verify(root, at: stage)
                guard renameatx_np(parent, preparing, parent, live, UInt32(RENAME_EXCL)) == 0,
                    fsync(parent) == 0
                else { throw Self.ioFailure() }
                return id
            }
        }
    }

    package func open() throws -> UUID {
        try withCatalog(readOnly: true, verifyContents: true) { id, _ in id }
    }

    func withWriter<T>(_ work: (UUID) throws -> T) throws -> T {
        try withCatalog { id, _ in try work(id) }
    }

    func withCatalog<T>(
        readOnly: Bool = false, verifyContents: Bool = false, visit: (ImportedBody) -> Void = { _ in },
        _ work: (UUID, Capture) throws -> T
    ) throws -> T {
        try Task.checkCancellation()
        let url = support.appending(component: live)
        return try directory(url, exclusive: true) { root in
            let id = try identity(in: url)
            let generation = try catalog(in: url, instance: id, verifyContents: verifyContents, visit: visit)
            guard readOnly || generation.kind == .live else { throw StorageFailure.conflict }
            try verify(root, at: url)
            return try work(id, generation)
        }
    }

    func snapshot(into destination: ImportedLibrary, using keys: ImportedKeychain) throws {
        try copy(into: destination, using: keys, restoring: false)
    }

    /// Restore only from a validated backup to its vacant original location.
    /// No in-place overwrite, adoption of an unrelated profile or key mutation.
    func restore(
        into destination: ImportedLibrary, using keys: ImportedKeychain, beforePublish: () throws -> Void = {}
    ) throws {
        try copy(into: destination, using: keys, restoring: true, checkpoint: beforePublish)
    }

    /// Keep both leases until the verified copy is published. A surviving
    /// control item without its directory also blocks an ordinary-only copy.
    private func copy(
        into destination: ImportedLibrary, using keys: ImportedKeychain, restoring: Bool,
        checkpoint: () throws -> Void = {}
    ) throws {
        let source = support.appending(component: live)
        try directory(source, exclusive: true) { root in
            let id = try identity(in: source)
            let folder = try privateFolder(owner: id)
            try catalog(in: source, instance: id) { db in
                try verify(root, at: source)
                let manifest = try capture(db)
                guard !restoring || manifest.kind != .live else { throw StorageFailure.conflict }
                let state = try keys.control()
                func install(_ protected: (OpaquePointer, UUID, SessionPermit)? = nil) throws {
                    try destination.installSnapshot(
                        from: source, ordinary: db, instance: id, protected: protected, restoring: restoring
                    ) { stage, generation in
                        try checkpoint()
                        try verify(root, at: source)
                        guard try keys.control() == state, try privateFolder(owner: id) == folder
                        else { throw StorageFailure.conflict }
                        // Check the copied bytes after the interruption point and before
                        // publishing either collection under the live name.
                        try destination.catalog(in: stage, instance: id, expectedCapture: generation)
                        if let state {
                            let current = SessionPermit(key: try keys.readKey(state))
                            defer { current.revoke() }
                            try destination.requireReceipt(
                                stage.appending(path: "Protected.noindex/setup." + state.id.uuidString))
                            try destination.catalog(
                                in: stage, instance: state.id, protection: (current, id),
                                expectedCapture: generation)
                        }
                    }
                }
                guard let state else {
                    guard folder == nil, manifest.kind != .paired else { throw StorageFailure.conflict }
                    return try install()
                }
                guard manifest.kind != .ordinary, state.owner == id, state.phase == .active,
                    folder == "Protected.noindex"
                else { throw StorageFailure.conflict }
                let url = source.appending(component: "Protected.noindex")
                try directory(url, exclusive: true) { fd in
                    try requireReceipt(url.appending(component: "setup." + state.id.uuidString))
                    let permit = SessionPermit(key: try keys.readKey(state))
                    defer { permit.revoke() }
                    _ = try catalog(
                        in: source, instance: state.id, protection: (permit, id),
                        expectedCapture: manifest
                    ) { sealed in
                        try verify(fd, at: url)
                        try install((sealed, state.id, permit))
                    }
                }
            }
        }
    }

    private func installSnapshot(
        from source: URL, ordinary: OpaquePointer, instance: UUID,
        protected: (db: OpaquePointer, setup: UUID, permit: SessionPermit)?, restoring: Bool,
        beforePublish: (URL, Capture) throws -> Void
    ) throws {
        try directory(support, exclusive: true) { parent in
            let home = try capture(ordinary).home
            guard try (home == homeIdentity(for: instance)) == restoring else {
                throw StorageFailure.conflict
            }
            for name in [live, preparing] {
                var info = stat()
                guard fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) != 0, errno == ENOENT
                else { throw StorageFailure.conflict }
            }
            try withSnapshotStage(parent: parent, instance: instance) { stage, root in
                let kind: Capture.Kind = protected == nil ? .ordinary : .paired
                let generation = Capture(kind: restoring ? .live : kind, id: UUID(), home: home)
                guard mkdirat(root, "instance." + instance.uuidString, 0o700) == 0,
                    mkdirat(root, "Ordinary.noindex", 0o700) == 0
                else { throw Self.ioFailure() }
                try catalog(
                    in: stage, instance: instance, preparing: true,
                    expectedCapture: generation, verifyContents: false, snapshot: (ordinary, source))
                if let protected {
                    guard mkdirat(root, "Protected.noindex", 0o700) == 0,
                        mkdirat(root, "Protected.noindex/setup." + protected.setup.uuidString, 0o700) == 0
                    else { throw Self.ioFailure() }
                    try catalog(
                        in: stage, instance: protected.setup, preparing: true,
                        protection: (protected.permit, instance), expectedCapture: generation,
                        verifyContents: false, snapshot: (protected.db, source))
                }
                try beforePublish(stage, generation)
            }
        }
    }

    /// Never reuse an interrupted copy. Keep its files for inspection and let
    /// only the same library retry under the destination's exclusive lease.
    private func withSnapshotStage(
        parent: Int32, instance: UUID, write: (URL, Int32) throws -> Void
    ) throws {
        guard mkdirat(parent, snapshotStage, 0o700) == 0 || errno == EEXIST
        else { throw Self.ioFailure() }
        let container = support.appending(component: snapshotStage)
        try directory(container, exclusive: true) { attempts in
            let prefix = instance.uuidString + "."
            for name in try FileManager.default.contentsOfDirectory(atPath: container.path) {
                var info = stat()
                guard let id = UUID(uuidString: String(name.suffix(36))), name == prefix + id.uuidString,
                    fstatat(attempts, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
                    info.st_mode & S_IFMT == S_IFDIR
                else { throw StorageFailure.conflict }
            }
            let name = prefix + UUID().uuidString
            guard mkdirat(attempts, name, 0o700) == 0, fsync(attempts) == 0, fsync(parent) == 0
            else { throw Self.ioFailure() }
            let stage = container.appending(component: name)
            try directory(stage, exclusive: true) { root in
                try write(stage, root)
                try Task.checkCancellation()
                try verify(parent, at: support)
                try verify(attempts, at: container)
                try verify(root, at: stage)
                guard fsync(root) == 0,
                    renameatx_np(attempts, name, parent, live, UInt32(RENAME_EXCL)) == 0,
                    fsync(attempts) == 0, fsync(parent) == 0
                else { throw Self.ioFailure() }
            }
            // Only remove an empty container. Older attempts are never purged.
            if unlinkat(parent, snapshotStage, AT_REMOVEDIR) == 0 {
                guard fsync(parent) == 0 else { throw Self.ioFailure() }
            } else if errno != ENOTEMPTY {
                throw Self.ioFailure()
            }
        }
    }

    /// Only the original root can control device-local credentials. A recovery
    /// copy retains its required membership even if both key and folder vanish.
    struct Capture: Equatable {
        enum Kind: String { case live, ordinary, paired }
        let kind: Kind
        let id: UUID
        let home: Data
        var record: String { kind.rawValue + ":" + id.uuidString + ":" + home.base64EncodedString() }
    }

    /// Directory identity survives renames. A second parent has independent locks
    /// and must never obtain authority by copying a live database or its backup.
    private func homeIdentity(for owner: UUID) throws -> Data {
        try directory(support) { fd in
            var info = stat()
            guard fstat(fd, &info) == 0,
                let volume = try URL(fileURLWithPath: support.path)
                    .resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
            else { throw StorageFailure.unavailable }
            let birth = info.st_birthtimespec
            let identity = "\(owner)/\(volume)/\(info.st_ino)/\(birth.tv_sec)/\(birth.tv_nsec)"
            return Data(SHA256.hash(data: Data(identity.utf8)))
        }
    }

    private func capture(_ db: OpaquePointer, permit: SessionPermit? = nil) throws -> Capture {
        var raw = try value(db, "SELECT capture FROM library")
        if let permit {
            guard let data = Data(base64Encoded: raw) else { throw StorageFailure.corrupt }
            raw = String(decoding: try permit.decode(data, for: .library, in: .protected), as: UTF8.self)
        }
        let fields = raw.split(separator: ":", omittingEmptySubsequences: false)
        guard fields.count == 3, let kind = Capture.Kind(rawValue: String(fields[0])),
            let id = UUID(uuidString: String(fields[1])), id.uuidString == fields[1],
            let home = Data(base64Encoded: String(fields[2])), home.count == SHA256.byteCount
        else { throw StorageFailure.corrupt }
        return Capture(kind: kind, id: id, home: home)
    }

    func directory<T>(_ url: URL, exclusive: Bool = false, _ body: (Int32) throws -> T) throws -> T {
        let fd = Darwin.open(url.path, O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else { throw Self.ioFailure() }
        defer { Darwin.close(fd) }
        if exclusive {
            guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw Self.ioFailure() }
            try verify(fd, at: url)
        }
        return try body(fd)
    }

    func verify(_ fd: Int32, at url: URL) throws {
        var held = stat()
        var path = stat()
        guard fstat(fd, &held) == 0, lstat(url.path, &path) == 0,
            held.st_dev == path.st_dev, held.st_ino == path.st_ino
        else { throw StorageFailure.conflict }
    }

    static func ioFailure() -> StorageFailure {
        switch errno {
        case ENOENT: .notFound
        case ENOSPC, EDQUOT: .outOfSpace
        case EEXIST, EWOULDBLOCK: .conflict
        default: .unavailable
        }
    }

    private func identity(in root: URL) throws -> UUID {
        let entries = try FileManager.default.contentsOfDirectory(atPath: root.path)
        let markers = entries.filter { $0.hasPrefix("instance.") }
        guard markers.count == 1, let marker = markers.first,
            let id = UUID(uuidString: String(marker.dropFirst("instance.".count))),
            marker == "instance." + id.uuidString
        else { throw StorageFailure.corrupt }
        let url = root.appending(component: marker)
        return try directory(url) { _ in
            guard try FileManager.default.contentsOfDirectory(atPath: url.path).isEmpty
            else { throw StorageFailure.corrupt }
            return id
        }
    }

    @discardableResult
    func catalog(
        in root: URL, instance: UUID, preparing: Bool = false,
        protection: (permit: SessionPermit, owner: UUID)? = nil,
        expectedCapture: Capture? = nil, verifyContents: Bool = true,
        snapshot: (db: OpaquePointer, root: URL)? = nil,
        inspect: (OpaquePointer) throws -> Void = { _ in }, visit: (ImportedBody) -> Void = { _ in }
    ) throws -> Capture {
        let folder = root.appending(component: protection == nil ? "Ordinary.noindex" : "Protected.noindex")
        return try directory(folder) { fd in
            let file = "catalog.sqlite"
            // SQLite on macOS may keep both WAL sidecars after closing the last connection.
            var names = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
            if protection != nil {
                guard names.remove("setup." + instance.uuidString) != nil
                else { throw StorageFailure.conflict }
            }
            var bodies = names.subtracting([file, file + "-wal", file + "-shm"])
            guard bodies.allSatisfy(ImportedBody.isBodyName), !preparing || bodies.isEmpty
            else { throw StorageFailure.corrupt }
            var empty = true
            for name in names {
                var info = stat()
                guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
                    info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1
                else { throw StorageFailure.corrupt }
                if name == file { empty = info.st_size == 0 }
            }
            // Only a never-published empty database can be initialized. A sidecar may
            // contain committed state even when the main file is empty.
            var create = preparing && empty && names.isSubset(of: [file])
            guard create || !empty else { throw StorageFailure.corrupt }
            guard let resolved = realpath(folder.path, nil) else { throw Self.ioFailure() }
            defer { free(resolved) }
            let path = String(cString: resolved) + "/" + file
            if preparing && !empty && snapshot == nil {
                create = try uncommittedSetup(at: path)
            }
            // Reject foreign stores without checkpointing their WAL on close.
            let access = create ? SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE : SQLITE_OPEN_READONLY
            let flags = access | SQLITE_OPEN_NOFOLLOW
            var connection: OpaquePointer?
            defer { if let connection { sqlite3_close(connection) } }
            try check(sqlite3_open_v2(path, &connection, flags, nil))
            guard let db = connection else { throw StorageFailure.unavailable }
            func encodedCapture(_ manifest: Capture) throws -> String {
                guard let protection else { return manifest.record }
                return try protection.permit.encode(Data(manifest.record.utf8), for: .library, in: .protected)
                    .base64EncodedString()
            }
            if let snapshot {
                guard create, let expectedCapture else { throw StorageFailure.conflict }
                guard let copy = sqlite3_backup_init(db, "main", snapshot.db, "main")
                else { throw StorageFailure.unavailable }
                let result = sqlite3_backup_step(copy, -1)
                try check(sqlite3_backup_finish(copy))
                guard result == SQLITE_DONE else { throw StorageFailure.unavailable }
                try check(
                    sqlite3_exec(
                        db, "UPDATE library SET capture='\(try encodedCapture(expectedCapture))'", nil, nil,
                        nil))
                try check(sqlite3_wal_checkpoint_v2(db, nil, SQLITE_CHECKPOINT_TRUNCATE, nil, nil))
                let input = snapshot.root.appending(component: folder.lastPathComponent)
                let entries = try FileManager.default.contentsOfDirectory(atPath: input.path)
                for name in entries where ImportedBody.isBodyName(name) {
                    try Task.checkCancellation()
                    let path = folder.appending(component: name)
                    guard
                        copyfile(
                            input.appending(component: name).path, path.path, nil,
                            copyfile_flags_t(COPYFILE_DATA | COPYFILE_EXCL | COPYFILE_NOFOLLOW)) == 0
                    else { throw Self.ioFailure() }
                    let handle = try FileHandle(forWritingTo: path)
                    try handle.synchronize()
                    try handle.close()
                    bodies.insert(name)
                }
                guard fsync(fd) == 0 else { throw Self.ioFailure() }
            } else if create {
                let manifest =
                    try expectedCapture ?? Capture(kind: .live, id: UUID(), home: homeIdentity(for: instance))
                let proof: String
                if let protection {
                    let bytes = Self.privateProof(owner: protection.owner, setup: instance)
                    proof = try protection.permit.encode(bytes, for: .library, in: .protected)
                        .base64EncodedString()
                } else {
                    proof = instance.uuidString
                }
                try check(
                    sqlite3_exec(
                        db,
                        """
                        PRAGMA journal_mode=WAL;
                        PRAGMA synchronous=FULL;
                        BEGIN IMMEDIATE;
                        PRAGMA application_id=1430408265;
                        PRAGMA user_version=1;
                        \(Self.schema);
                        \(ImportedBody.schema);
                        INSERT INTO library VALUES ('\(proof)', '\(try encodedCapture(manifest))');
                        COMMIT;
                        """, nil, nil, nil))
                try check(sqlite3_wal_checkpoint_v2(db, nil, SQLITE_CHECKPOINT_TRUNCATE, nil, nil))
                guard fsync(fd) == 0 else { throw Self.ioFailure() }
            }
            guard try value(db, "PRAGMA application_id") == "1430408265",
                try value(db, "PRAGMA user_version") == "1",
                try value(db, "SELECT count(*) FROM sqlite_schema WHERE sql IS NOT NULL") == "2",
                try value(db, "SELECT sql FROM sqlite_schema WHERE type='table' AND name='bodies'")
                    == ImportedBody.schema,
                try value(db, "SELECT sql FROM sqlite_schema WHERE type='table' AND name='library'")
                    == Self.schema
            else { throw StorageFailure.incompatible }
            guard try value(db, "PRAGMA quick_check") == "ok" else { throw StorageFailure.corrupt }
            let generation = try capture(db, permit: protection?.permit)
            if let expectedCapture, expectedCapture != generation { throw StorageFailure.conflict }
            let proof = try value(db, "SELECT instance FROM library")
            if let protection {
                guard let sealed = Data(base64Encoded: proof),
                    try protection.permit.decode(sealed, for: .library, in: .protected)
                        == Self.privateProof(owner: protection.owner, setup: instance)
                else { throw StorageFailure.corrupt }
            } else if proof != instance.uuidString {
                throw StorageFailure.corrupt
            }
            if generation.kind == .live, protection == nil {
                guard try generation.home == homeIdentity(for: instance) else {
                    throw StorageFailure.conflict
                }
            }
            try verify(fd, at: folder)
            let files = ManagedFiles(root: root, scope: protection == nil ? .ordinary : .protected)
            try ImportedBody.verify(
                in: db, instance: instance, files: files, names: bodies,
                permit: protection?.permit ?? SessionPermit(), verifyContents: verifyContents, visit: visit)
            try inspect(db)
            return generation
        }
    }

    /// WAL mode can leave a one-page SQLite header before the first transaction
    /// commits. Inspect it read-only and never use this path for a published store.
    private func uncommittedSetup(at path: String) throws -> Bool {
        var connection: OpaquePointer?
        defer { if let connection { sqlite3_close(connection) } }
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOFOLLOW
        try check(sqlite3_open_v2(path, &connection, flags, nil))
        guard let db = connection else { throw StorageFailure.unavailable }
        return try value(db, "PRAGMA application_id") == "0"
            && value(db, "PRAGMA user_version") == "0"
            && value(db, "PRAGMA journal_mode") == "wal"
            && value(db, "PRAGMA page_count") == "1"
            && value(db, "SELECT count(*) FROM sqlite_schema") == "0"
            && value(db, "PRAGMA quick_check") == "ok"
    }

    private func value(_ db: OpaquePointer, _ query: String) throws -> String {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        try check(sqlite3_prepare_v2(db, query, -1, &statement, nil))
        guard sqlite3_step(statement) == SQLITE_ROW, let text = sqlite3_column_text(statement, 0)
        else { throw StorageFailure.corrupt }
        let result = String(cString: text)
        guard sqlite3_step(statement) == SQLITE_DONE else { throw StorageFailure.corrupt }
        return result
    }

    func check(_ code: Int32) throws {
        switch code {
        case SQLITE_OK: return
        case SQLITE_FULL: throw StorageFailure.outOfSpace
        case SQLITE_BUSY, SQLITE_LOCKED: throw StorageFailure.conflict
        case SQLITE_CORRUPT, SQLITE_NOTADB: throw StorageFailure.corrupt
        default: throw StorageFailure.unavailable
        }
    }
}
