import Darwin
import Foundation
import SQLite3

/// No path, bookmark or file grant survives selection. Retain the request
/// until the caller has reconciled any lost reply, even after a restart.
package struct ImportRequest: Codable, Sendable {
    let instance: UUID
    let operation: UUID
    let digest: Data
}

package struct SelectedPDF: Sendable {
    package let request: ImportRequest
    fileprivate let bytes: Data
}

package actor FileImport {
    package static let guidance =
        "Keep separate originals, including downloads. Library and Private don’t offer PDF export."
    package enum Step: Sendable { case writing, installed, committed }
    private let library: ImportedLibrary
    private let files: ManagedFiles

    package init(library: ImportedLibrary) {
        self.library = library
        files = ManagedFiles(root: library.support.appending(component: library.live), scope: .ordinary)
    }

    package func select(
        _ url: URL, using source: LocalFiles, permit: SessionPermit,
        retry: ImportRequest? = nil
    ) async throws -> SelectedPDF {
        try permit.require(.ordinary)
        if let retry, let saved = try outcome(retry, permit: permit) {
            return SelectedPDF(request: retry, bytes: saved.data)
        }
        let instance = try library.withWriter { $0 }
        if let retry, retry.instance != instance { throw StorageFailure.conflict }
        let snapshot = try await source.read(url, permit: permit)
        if let retry, retry.digest != snapshot.source.digest { throw StorageFailure.conflict }
        _ = try await SourcePDF.validate(data: snapshot.bytes, permit: permit)
        try permit.require(.ordinary)
        try Task.checkCancellation()
        let request =
            retry ?? ImportRequest(instance: instance, operation: UUID(), digest: snapshot.source.digest)
        return SelectedPDF(request: request, bytes: snapshot.bytes)
    }

    private func read(_ body: ImportedBody, permit: SessionPermit) throws -> OpenPDF {
        guard !body.staged else { throw StorageFailure.conflict }
        let bytes = try files.read(body.receipt, staged: false, permit: permit)
        try permit.require(.ordinary)
        return OpenPDF(data: bytes, document: body.document, revision: body.receipt.id)
    }

    /// Only a separate Open Existing choice uses this path. Import always
    /// allocates an independent document for a new request.
    package func existing(_ selection: SelectedPDF, permit: SessionPermit) throws -> OpenPDF? {
        try permit.require(.ordinary)
        var matches: [ImportedBody] = []
        func observe(_ body: ImportedBody) {
            if !body.staged && body.operation != nil && body.receipt.digest == selection.request.digest {
                matches.append(body)
            }
        }
        return try library.withCatalog(visit: observe) { instance, _ in
            guard instance == selection.request.instance else { throw StorageFailure.conflict }
            try permit.require(.ordinary)
            for match in matches.sorted(by: { $0.document.uuidString < $1.document.uuidString }) {
                do {
                    let saved = try read(match, permit: permit)
                    if saved.data == selection.bytes { return saved }
                } catch StorageFailure.corrupt {
                    continue
                }
            }
            guard matches.isEmpty else { throw StorageFailure.corrupt }
            return nil
        }
    }

    private func withRequest<T>(
        _ request: ImportRequest, permit: SessionPermit,
        _ work: (ImportedBody?) throws -> T
    ) throws -> T {
        try permit.require(.ordinary)
        var previous: ImportedBody?
        func observe(_ body: ImportedBody) {
            if body.operation == request.operation { previous = body }
        }
        return try library.withCatalog(visit: observe) { instance, _ in
            try permit.require(.ordinary)
            guard instance == request.instance, previous == nil || previous?.receipt.digest == request.digest
            else { throw StorageFailure.conflict }
            return try work(previous)
        }
    }

    package func outcome(_ request: ImportRequest, permit: SessionPermit) throws -> OpenPDF? {
        try withRequest(request, permit: permit) { previous in
            guard let previous, !previous.staged else { return nil }
            return try read(previous, permit: permit)
        }
    }

    package func save(
        _ selection: SelectedPDF, permit: SessionPermit,
        checkpoint: @Sendable (Step) throws -> Void = { _ in }
    ) throws -> OpenPDF {
        let request = selection.request
        try withRequest(request, permit: permit) { previous in
            if let previous, !previous.staged { return }
            if let previous {
                // A durable intent owns just these two possible names. Keep the
                // record valid even if freeing the interrupted attempt fails.
                try files.remove(previous.receipt.id, staged: true)
                try files.remove(previous.receipt.id, staged: false)
                try library.directory(files.directory) { fd in
                    guard fsync(fd) == 0 else { throw ImportedLibrary.ioFailure() }
                }
            }
            var stream = BodyStream(scope: .ordinary, limit: SourcePDF.byteLimit)
            let bytes = selection.bytes
            let expected = BodyReceipt(
                id: stream.id, scope: .ordinary, byteCount: bytes.count,
                digest: request.digest,
                chunks: (bytes.count + BodyStream.chunkSize - 1) / BodyStream.chunkSize)
            let document = previous?.document ?? UUID()
            func record(staged: Bool) -> ImportedBody {
                ImportedBody(
                    instance: request.instance, document: document, receipt: expected,
                    staged: staged, operation: request.operation)
            }
            try persist(record(staged: true), replacing: previous, permit: permit)
            let handle = try files.create(stream.id)
            defer { try? handle.close() }
            try stream.append(bytes, permit: permit) {
                try files.write($0, handle: handle)
                try checkpoint(.writing)
            }
            let receipt = try stream.finish(permit: permit) { try files.write($0, handle: handle) }
            guard receipt == expected else { throw StorageFailure.corrupt }
            try files.finish(handle)
            try files.install(receipt.id)
            try checkpoint(.installed)
            guard try files.read(receipt, staged: false, permit: permit) == bytes else {
                throw StorageFailure.corrupt
            }
            try persist(record(staged: false), replacing: record(staged: true), permit: permit)
            try checkpoint(.committed)
        }
        guard let saved = try outcome(request, permit: permit), saved.data == selection.bytes else {
            throw StorageFailure.corrupt
        }
        return saved
    }

    // One SQLite statement publishes the document, its initial default
    // revision and the retry result under the same exclusive directory lease.
    private func persist(_ body: ImportedBody, replacing prior: ImportedBody?, permit: SessionPermit) throws {
        var connection: OpaquePointer?
        defer { sqlite3_close(connection) }
        guard let parent = realpath(files.directory.path, nil) else { throw ImportedLibrary.ioFailure() }
        defer { free(parent) }
        let path = String(cString: parent) + "/catalog.sqlite"
        try library.check(
            sqlite3_open_v2(path, &connection, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW, nil))
        try library.check(
            sqlite3_exec(connection, "PRAGMA synchronous=FULL; PRAGMA fullfsync=ON", nil, nil, nil))
        let hex = try body.encoded(using: permit).map { String(format: "%02x", $0) }.joined()
        let id = body.receipt.id.uuidString
        let sql: String
        if let prior {
            sql = "UPDATE bodies SET id='\(id)', record=X'\(hex)' WHERE id='\(prior.receipt.id.uuidString)'"
        } else {
            sql = "INSERT INTO bodies VALUES ('\(id)',X'\(hex)')"
        }
        try Task.checkCancellation()
        try permit.require(.ordinary)
        try library.check(sqlite3_exec(connection, sql, nil, nil, nil))
        guard sqlite3_changes(connection) == 1 else { throw StorageFailure.conflict }
    }
}

extension WindowSession {
    package func importPDF(_ selection: SelectedPDF, into store: FileImport) async throws -> ReadingSnapshot {
        let grant = try permit()
        try grant.require(.ordinary)
        let ticket = try beginOpen()
        defer { if (try? requirePending(ticket)) != nil { cancelOpen() } }
        let saved = try await duringOpen(ticket) { try await store.save(selection, permit: grant) }
        try validate(grant)
        return try await open(saved, ticket: ticket)
    }
}
