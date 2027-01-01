import Darwin
import Foundation
import SQLite3

/// Isolated ordinary store. Only explicit setup can create a catalog.
/// The existing reader and its cache recovery never use this root.
package struct ImportedLibrary: Sendable {
    package init(support: URL) {
        self.support = support
    }

    let support: URL
    private static let schema = "CREATE TABLE library (instance TEXT PRIMARY KEY NOT NULL) STRICT"
    private let live = "UnboundLibrary.noindex"
    private let preparing = "UnboundLibrary.setup.noindex"

    package func create(beforePublish: (UUID) throws -> Void = { _ in }) throws -> UUID {
        try Task.checkCancellation()
        return try directory(support) { parent in
            var info = stat()
            guard fstatat(parent, live, &info, AT_SYMLINK_NOFOLLOW) != 0, errno == ENOENT else {
                throw StorageFailure.conflict
            }
            let fresh = mkdirat(parent, preparing, 0o700) == 0
            guard fresh || errno == EEXIST else { throw Self.ioFailure() }
            let stage = support.appending(component: preparing)
            return try directory(stage, exclusive: true) { root in
                if fresh {
                    try writeIdentity(in: root)
                    guard mkdirat(root, "Ordinary.noindex", 0o700) == 0, fsync(root) == 0,
                        fsync(parent) == 0
                    else { throw Self.ioFailure() }
                }
                let id = try identity(in: root)
                if fresh { try catalog(in: stage, instance: id, create: true) }
                if !fresh { try validateStage(stage, instance: id) }
                try beforePublish(id)
                guard try identity(in: root) == id else { throw StorageFailure.corrupt }
                try validateStage(stage, instance: id)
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
        try withWriter { $0 }
    }

    func withWriter<T>(_ work: (UUID) throws -> T) throws -> T {
        try Task.checkCancellation()
        let url = support.appending(component: live)
        return try directory(url, exclusive: true) { root in
            let id = try identity(in: root)
            try catalog(in: url, instance: id, create: false)
            try verify(root, at: url)
            return try work(id)
        }
    }

    private func directory<T>(_ url: URL, exclusive: Bool = false, _ body: (Int32) throws -> T) throws -> T {
        let fd = Darwin.open(url.path, O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else { throw Self.ioFailure() }
        defer { Darwin.close(fd) }
        if exclusive {
            guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw Self.ioFailure() }
            try verify(fd, at: url)
        }
        return try body(fd)
    }

    private func verify(_ fd: Int32, at url: URL) throws {
        var held = stat()
        var path = stat()
        guard fstat(fd, &held) == 0, lstat(url.path, &path) == 0,
            held.st_dev == path.st_dev, held.st_ino == path.st_ino
        else { throw StorageFailure.conflict }
    }

    private static func ioFailure() -> StorageFailure {
        switch errno {
        case ENOENT: .notFound
        case ENOSPC, EDQUOT: .outOfSpace
        case EEXIST, EWOULDBLOCK: .conflict
        default: .unavailable
        }
    }

    private func writeIdentity(in root: Int32) throws {
        let fd = openat(root, "instance", O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Self.ioFailure() }
        defer { Darwin.close(fd) }
        let bytes = Array(UUID().uuidString.utf8)
        let count = bytes.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
        guard count >= 0 else { throw Self.ioFailure() }
        guard count == bytes.count else { throw StorageFailure.unavailable }
        guard fsync(fd) == 0 else { throw Self.ioFailure() }
    }

    private func identity(in root: Int32) throws -> UUID {
        let fd = openat(root, "instance", O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw StorageFailure.corrupt }
        defer { Darwin.close(fd) }
        var info = stat()
        var bytes = [UInt8](repeating: 0, count: 36)
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
            info.st_size == 36, Darwin.read(fd, &bytes, 36) == 36,
            let id = UUID(uuidString: String(decoding: bytes, as: UTF8.self))
        else { throw StorageFailure.corrupt }
        return id
    }

    private func validateStage(_ stage: URL, instance: UUID) throws {
        let entries = try FileManager.default.contentsOfDirectory(atPath: stage.path)
        guard Set(entries) == ["instance", "Ordinary.noindex"] else { throw StorageFailure.corrupt }
        try catalog(in: stage, instance: instance, create: false)
    }

    private func catalog(in root: URL, instance: UUID, create: Bool) throws {
        let folder = root.appending(component: "Ordinary.noindex")
        return try directory(folder) { fd in
            let file = "catalog.sqlite"
            // SQLite on macOS may keep both WAL sidecars after closing the last connection.
            let names = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
            if create {
                guard names.isEmpty else { throw StorageFailure.conflict }
            } else {
                guard names.contains(file), names.isSubset(of: [file, file + "-wal", file + "-shm"])
                else { throw StorageFailure.corrupt }
                for name in names {
                    var info = stat()
                    guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
                        info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
                        name != file || info.st_size > 0
                    else { throw StorageFailure.corrupt }
                }
            }
            guard let resolved = realpath(folder.path, nil) else { throw Self.ioFailure() }
            defer { free(resolved) }
            let path = String(cString: resolved) + "/" + file
            // Reject foreign stores without checkpointing their WAL on close.
            let access = create ? SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE : SQLITE_OPEN_READONLY
            let flags = access | SQLITE_OPEN_NOFOLLOW
            var connection: OpaquePointer?
            defer { if let connection { sqlite3_close(connection) } }
            try check(sqlite3_open_v2(path, &connection, flags, nil))
            guard let db = connection else { throw StorageFailure.unavailable }
            if create {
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
                        INSERT INTO library VALUES ('\(instance.uuidString)');
                        COMMIT;
                        """, nil, nil, nil))
                try check(sqlite3_wal_checkpoint_v2(db, nil, SQLITE_CHECKPOINT_TRUNCATE, nil, nil))
                guard fsync(fd) == 0 else { throw Self.ioFailure() }
            }
            guard try value(db, "PRAGMA application_id") == "1430408265",
                try value(db, "PRAGMA user_version") == "1",
                try value(db, "SELECT count(*) FROM sqlite_schema WHERE sql IS NOT NULL") == "1",
                try value(db, "SELECT sql FROM sqlite_schema WHERE type='table' AND name='library'")
                    == Self.schema
            else { throw StorageFailure.incompatible }
            guard try value(db, "PRAGMA quick_check") == "ok",
                try value(db, "SELECT instance FROM library") == instance.uuidString
            else { throw StorageFailure.corrupt }
            try verify(fd, at: folder)
        }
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
