import Foundation
import SQLite3

/// Retention is independent of which edition a reader is displaying. A lookup
/// must match the collection, the receipt and the exact installed file.
struct ImportedBody: Codable {
    static let schema = "CREATE TABLE bodies (id TEXT PRIMARY KEY NOT NULL, record BLOB NOT NULL) STRICT"
    let instance: UUID
    let document: UUID
    let receipt: BodyReceipt
    let staged: Bool

    func encoded(using permit: SessionPermit) throws -> Data {
        try permit.encode(JSONEncoder().encode(self), for: .catalog(receipt.id), in: receipt.scope)
    }

    static func isBodyName(_ name: String) -> Bool {
        guard let id = UUID(uuidString: String(name.prefix(36))) else { return false }
        return name == id.uuidString + ".body" || name == id.uuidString + ".partial"
    }

    static func verify(
        in db: OpaquePointer, instance: UUID, files: ManagedFiles, names: Set<String>,
        permit: SessionPermit, verifyContents: Bool
    ) throws {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, "SELECT id, record FROM bodies", -1, &statement, nil) == SQLITE_OK
        else { throw StorageFailure.corrupt }
        var remaining = names
        while true {
            try permit.check()
            try Task.checkCancellation()
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { break }
            guard status == SQLITE_ROW, sqlite3_column_bytes(statement, 0) == 36,
                let text = sqlite3_column_text(statement, 0),
                let id = UUID(uuidString: String(cString: text)), id.uuidString == String(cString: text),
                (1...4096).contains(sqlite3_column_bytes(statement, 1)),
                let bytes = sqlite3_column_blob(statement, 1)
            else { throw StorageFailure.corrupt }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 1)))
            let decoded = try permit.decode(data, for: .catalog(id), in: files.scope)
            guard let body = try? JSONDecoder().decode(Self.self, from: decoded),
                body.instance == instance, body.receipt.scope == files.scope, body.receipt.id == id,
                remaining.remove(files.path(id, staged: body.staged).lastPathComponent) != nil
            else { throw StorageFailure.corrupt }
            if verifyContents {
                _ = try files.read(body.receipt, staged: body.staged, permit: permit)
            }
        }
        guard remaining.isEmpty else { throw StorageFailure.corrupt }
    }
}
