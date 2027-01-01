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
    private static let schema = "CREATE TABLE library (instance TEXT PRIMARY KEY NOT NULL) STRICT"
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
        try withWriter(verifyContents: true) { $0 }
    }

    func withWriter<T>(verifyContents: Bool = false, _ work: (UUID) throws -> T) throws -> T {
        try Task.checkCancellation()
        let url = support.appending(component: live)
        return try directory(url, exclusive: true) { root in
            let id = try identity(in: url)
            try catalog(in: url, instance: id, verifyContents: verifyContents)
            try verify(root, at: url)
            return try work(id)
        }
    }

    /// Internal ordinary-only recovery. Never merge into a live destination or
    /// take a partial snapshot when another collection or a move is present.
    func snapshot(into destination: ImportedLibrary) throws {
        let source = support.appending(component: live)
        try directory(source, exclusive: true) { root in
            let id = try identity(in: source)
            let entries = try FileManager.default.contentsOfDirectory(atPath: source.path)
            guard Set(entries) == ["instance." + id.uuidString, "Ordinary.noindex"]
            else { throw StorageFailure.conflict }
            try catalog(in: source, instance: id) { db in
                try verify(root, at: source)
                try destination.installSnapshot(db, instance: id)
            }
        }
    }

    private func installSnapshot(_ source: OpaquePointer, instance: UUID) throws {
        let staging = snapshotStage
        try directory(support, exclusive: true) { parent in
            for name in [live, preparing] {
                var info = stat()
                guard fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) != 0, errno == ENOENT
                else { throw StorageFailure.conflict }
            }
            guard mkdirat(parent, staging, 0o700) == 0 else { throw Self.ioFailure() }
            let stage = support.appending(component: staging)
            try directory(stage, exclusive: true) { root in
                guard mkdirat(root, "instance." + instance.uuidString, 0o700) == 0,
                    mkdirat(root, "Ordinary.noindex", 0o700) == 0, fsync(root) == 0
                else { throw Self.ioFailure() }
                try catalog(in: stage, instance: instance, preparing: true, snapshot: source)
                try catalog(in: stage, instance: instance)
                try Task.checkCancellation()
                try verify(root, at: stage)
                guard renameatx_np(parent, staging, parent, live, UInt32(RENAME_EXCL)) == 0,
                    fsync(parent) == 0
                else { throw Self.ioFailure() }
            }
        }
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

    func catalog(
        in root: URL, instance: UUID, preparing: Bool = false,
        protection: (permit: SessionPermit, owner: UUID)? = nil,
        verifyContents: Bool = true, snapshot: OpaquePointer? = nil,
        inspect: (OpaquePointer) throws -> Void = { _ in }
    ) throws {
        let folder = root.appending(component: protection == nil ? "Ordinary.noindex" : "Protected.noindex")
        return try directory(folder) { fd in
            let file = "catalog.sqlite"
            // SQLite on macOS may keep both WAL sidecars after closing the last connection.
            var names = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
            if protection != nil {
                guard snapshot == nil, names.remove("setup." + instance.uuidString) != nil
                else { throw StorageFailure.conflict }
            }
            let bodies = names.subtracting([file, file + "-wal", file + "-shm"])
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
            if let snapshot {
                guard create else { throw StorageFailure.conflict }
                guard let copy = sqlite3_backup_init(db, "main", snapshot, "main")
                else { throw StorageFailure.unavailable }
                let result = sqlite3_backup_step(copy, -1)
                try check(sqlite3_backup_finish(copy))
                guard result == SQLITE_DONE else { throw StorageFailure.unavailable }
                guard fsync(fd) == 0 else { throw Self.ioFailure() }
            } else if create {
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
                        INSERT INTO library VALUES ('\(proof)');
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
            let proof = try value(db, "SELECT instance FROM library")
            if let protection {
                guard let sealed = Data(base64Encoded: proof),
                    try protection.permit.decode(sealed, for: .library, in: .protected)
                        == Self.privateProof(owner: protection.owner, setup: instance)
                else { throw StorageFailure.corrupt }
            } else if proof != instance.uuidString {
                throw StorageFailure.corrupt
            }
            try verify(fd, at: folder)
            let files = ManagedFiles(root: root, scope: protection == nil ? .ordinary : .protected)
            try ImportedBody.verify(
                in: db, instance: instance, files: files, names: bodies,
                permit: protection?.permit ?? SessionPermit(), verifyContents: verifyContents)
            try inspect(db)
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

    private func check(_ code: Int32) throws {
        switch code {
        case SQLITE_OK: return
        case SQLITE_FULL: throw StorageFailure.outOfSpace
        case SQLITE_BUSY, SQLITE_LOCKED: throw StorageFailure.conflict
        case SQLITE_CORRUPT, SQLITE_NOTADB: throw StorageFailure.corrupt
        default: throw StorageFailure.unavailable
        }
    }
}
