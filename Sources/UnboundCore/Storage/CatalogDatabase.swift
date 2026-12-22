import Darwin
import Foundation
import SQLite3

enum CatalogKind: Int, Sendable {
    case document = 1
    case recovery = 2
    case local = 3
    case window = 4

    func record(_ id: UUID) -> StoredRecord {
        switch self {
        case .document: .catalog(id)
        case .recovery: .recovery(id)
        case .local: .local(id)
        case .window: .window(id)
        }
    }
}

/// Short, synchronous transactions on the library executor. No SQL parameter ever sees
/// unsealed protected metadata. The only interpolated values are internal integers and UUIDs.
final class CatalogDatabase {
    enum Access { case read, write }

    private static let applicationID = 0x5542_5047
    private static let proof = Data("Unbound private library".utf8)
    private static let maximum = 16 * 1024 * 1024
    private let db: OpaquePointer
    private let permit: SessionPermit
    private let scope: Protection
    private let access: Access
    private var active = true

    private init(db: OpaquePointer, scope: Protection, permit: SessionPermit, access: Access) {
        self.db = db
        self.scope = scope
        self.permit = permit
        self.access = access
    }

    static func transaction<T: Sendable>(
        _ files: ManagedFiles, _ access: Access, permit: SessionPermit,
        didCommit: () -> Void = {}, _ work: (CatalogDatabase) throws -> T
    ) throws -> T {
        try permit.require(files.scope)
        try Task.checkCancellation()
        try files.prepare()
        var connection: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_NOFOLLOW
        // SQLite refuses even the system /var alias under NOFOLLOW. Resolve only the prepared
        // parent and let SQLite reject a link at the actual database path.
        guard let parent = realpath(files.directory.path, nil) else { throw StorageFailure.unavailable }
        defer { free(parent) }
        let path = String(cString: parent) + "/catalog.sqlite"
        let status = sqlite3_open_v2(path, &connection, flags, nil)
        defer { if let connection { sqlite3_close_v2(connection) } }
        guard status == SQLITE_OK, let connection else { throw failure(status) }
        let catalog = CatalogDatabase(db: connection, scope: files.scope, permit: permit, access: access)
        defer { catalog.active = false }
        try catalog.prepare(files)
        try catalog.execute(access == .write ? "BEGIN IMMEDIATE" : "BEGIN")
        do {
            try catalog.validate()
            if files.scope == .protected { try catalog.verifyLibraryKey() }
            let result = try work(catalog)
            try catalog.validate()
            try catalog.execute("COMMIT")
            if access == .write {
                // A cancelled task cannot undo a successful SQLite commit. Its caller
                // still needs the durable result to advance the consenting window.
                didCommit()
                try permit.require(files.scope)
            } else {
                try catalog.validate()
            }
            return result
        } catch {
            if sqlite3_get_autocommit(connection) == 0 { try? catalog.execute("ROLLBACK") }
            throw error
        }
    }

    private func prepare(_ files: ManagedFiles) throws {
        sqlite3_busy_timeout(db, 1500)
        sqlite3_limit(db, SQLITE_LIMIT_LENGTH, Int32(Self.maximum + 4096))
        try execute("PRAGMA trusted_schema = OFF; PRAGMA temp_store = MEMORY; PRAGMA secure_delete = ON")
        let version = try number("PRAGMA user_version")
        let app = try number("PRAGMA application_id")
        if version == 0 {
            guard try files.inventory().bodies.isEmpty else { throw StorageFailure.corrupt }
            guard app == 0, try number("SELECT COUNT(*) FROM sqlite_schema") == 0 else {
                throw StorageFailure.incompatible
            }
        } else {
            guard version == 1, app == Self.applicationID else { throw StorageFailure.incompatible }
        }
        try execute("PRAGMA fullfsync = ON; PRAGMA synchronous = FULL; PRAGMA journal_mode = WAL")
        guard try number("PRAGMA secure_delete") == 1, try number("PRAGMA fullfsync") == 1,
            try number("PRAGMA synchronous") == 2,
            try number("SELECT journal_mode = 'wal' FROM pragma_journal_mode") == 1
        else { throw StorageFailure.unavailable }
        if version == 0 {
            try execute(
                """
                BEGIN IMMEDIATE;
                CREATE TABLE objects(
                    kind INTEGER NOT NULL,
                    id TEXT NOT NULL,
                    payload BLOB NOT NULL,
                    PRIMARY KEY(kind, id)
                ) STRICT, WITHOUT ROWID;
                PRAGMA application_id = \(Self.applicationID);
                PRAGMA user_version = 1;
                """)
            if scope == .protected { try bindLibraryKey() }
            try permit.require(scope)
            try Task.checkCancellation()
            try execute("COMMIT")
        }
        if access == .read { try execute("PRAGMA query_only = ON") }
    }

    // Bind even an empty protected library. Create the proof in the same transaction
    // as the schema. A missing proof must never be recreated with a new credential.
    private func bindLibraryKey() throws {
        try execute(
            "CREATE TABLE library_key(id INTEGER PRIMARY KEY CHECK(id=1), proof BLOB NOT NULL) STRICT")
        let safe = try permit.encode(Self.proof, for: .library, in: scope)
        try safe.withUnsafeBytes { bytes in
            let statement = try prepareStatement("INSERT INTO library_key VALUES(1, ?)")
            defer { sqlite3_finalize(statement) }
            let bound = sqlite3_bind_blob(statement, 1, bytes.baseAddress, Int32(bytes.count), nil)
            guard bound == SQLITE_OK else { throw Self.failure(bound) }
            let status = sqlite3_step(statement)
            guard status == SQLITE_DONE else { throw Self.failure(status) }
        }
    }

    private func verifyLibraryKey() throws {
        guard try number("SELECT COUNT(*) FROM sqlite_schema WHERE type='table' AND name='library_key'") == 1
        else { throw StorageFailure.incompatible }
        var matched = false
        try rows("SELECT proof FROM library_key WHERE id=1") { row in
            let count = Int(sqlite3_column_bytes(row, 0))
            guard !matched, count == Self.proof.count + 28, let bytes = sqlite3_column_blob(row, 0)
            else { throw StorageFailure.corrupt }
            let opened = try permit.decode(Data(bytes: bytes, count: count), for: .library, in: scope)
            matched = opened == Self.proof
        }
        guard matched else { throw StorageFailure.corrupt }
    }

    /// Derive the inventory from the database, so a damaged discriminator
    /// cannot hide a retained body from the recovery pass.
    func kinds() throws -> [CatalogKind] {
        try validate()
        var kinds: [CatalogKind] = []
        try rows("SELECT DISTINCT kind FROM objects") { row in
            try validate()
            guard sqlite3_column_type(row, 0) == SQLITE_INTEGER,
                let value = Int(exactly: sqlite3_column_int64(row, 0)),
                let kind = CatalogKind(rawValue: value)
            else { throw StorageFailure.corrupt }
            kinds.append(kind)
        }
        return kinds
    }

    func ids(_ kind: CatalogKind) throws -> [UUID] {
        try validate()
        var result: [UUID] = []
        try rows("SELECT id FROM objects WHERE kind = \(kind.rawValue) ORDER BY id") { row in
            try validate()
            guard let raw = sqlite3_column_text(row, 0), sqlite3_column_bytes(row, 0) == 36,
                let id = UUID(uuidString: String(cString: raw))
            else { throw StorageFailure.corrupt }
            result.append(id)
        }
        return result
    }

    func read(_ id: UUID, kind: CatalogKind = .document) throws -> Data? {
        try validate()
        var result: Data?
        try rows("SELECT payload FROM objects WHERE kind = \(kind.rawValue) AND id = '\(id.uuidString)'") {
            row in
            let count = Int(sqlite3_column_bytes(row, 0))
            guard count > 0, count <= Self.maximum + 28, let bytes = sqlite3_column_blob(row, 0)
            else { throw StorageFailure.corrupt }
            result = try permit.decode(Data(bytes: bytes, count: count), for: kind.record(id), in: scope)
        }
        return result
    }

    func put(_ data: Data, id: UUID, kind: CatalogKind = .document) throws {
        try validate(write: true)
        guard !data.isEmpty, data.count <= Self.maximum else { throw StorageFailure.tooLarge }
        let safe = try permit.encode(data, for: kind.record(id), in: scope)
        try safe.withUnsafeBytes { bytes in
            let sql = """
                INSERT INTO objects (kind, id, payload) VALUES (\(kind.rawValue), '\(id.uuidString)', ?)
                ON CONFLICT(kind, id) DO UPDATE SET payload=excluded.payload
                """
            let statement = try prepareStatement(sql)
            // SQLITE_STATIC is valid until finalization inside this buffer's lifetime.
            defer { sqlite3_finalize(statement) }
            let bound = sqlite3_bind_blob(statement, 1, bytes.baseAddress, Int32(bytes.count), nil)
            guard bound == SQLITE_OK else { throw Self.failure(bound) }
            let status = sqlite3_step(statement)
            guard status == SQLITE_DONE else { throw Self.failure(status) }
        }
    }

    func remove(_ id: UUID, kind: CatalogKind = .document) throws {
        try validate(write: true)
        try execute("DELETE FROM objects WHERE kind = \(kind.rawValue) AND id = '\(id.uuidString)'")
    }

    private func validate(write: Bool = false) throws {
        try permit.require(scope)
        try Task.checkCancellation()
        guard active && (!write || access == .write) else { throw StorageFailure.conflict }
    }

    private func execute(_ sql: String) throws {
        let status = sqlite3_exec(db, sql, nil, nil, nil)
        guard status == SQLITE_OK else { throw Self.failure(status) }
    }

    private func number(_ query: String) throws -> Int {
        var result: Int?
        try rows(query) { result = Int(sqlite3_column_int64($0, 0)) }
        guard let result else { throw StorageFailure.corrupt }
        return result
    }

    private func prepareStatement(_ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        let status = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        guard status == SQLITE_OK, let statement else { throw Self.failure(status) }
        return statement
    }

    private func rows(_ sql: String, each: (OpaquePointer) throws -> Void) throws {
        let statement = try prepareStatement(sql)
        defer { sqlite3_finalize(statement) }
        while true {
            let status = sqlite3_step(statement)
            switch status {
            case SQLITE_DONE: return
            case SQLITE_ROW: try each(statement)
            default: throw Self.failure(status)
            }
        }
    }

    private static func failure(_ status: Int32) -> StorageFailure {
        switch status {
        case SQLITE_CORRUPT, SQLITE_NOTADB: .corrupt
        case SQLITE_BUSY, SQLITE_LOCKED, SQLITE_CONSTRAINT: .conflict
        case SQLITE_FULL: .outOfSpace
        case SQLITE_TOOBIG: .tooLarge
        default: .unavailable
        }
    }
}
