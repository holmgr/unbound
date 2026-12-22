import CryptoKit
import Foundation

/// Kept in the scoped catalog. Neither the digest nor a plaintext length appears in a protected file name.
public struct BodyReceipt: Codable, Hashable, Sendable {
    public let id: UUID
    public let scope: Protection
    public let byteCount: Int
    public let digest: Data
    let chunks: Int
}

/// One writer per new immutable object. Each emit is safe for the store to persist as-is.
/// Failed writes are terminal. Start a new object for every retry.
struct BodyStream {
    static let chunkSize = 256 * 1024
    static let maxChunks = 65_536
    let scope: Protection
    let limit: Int
    let id = UUID()
    private var hash = SHA256()
    private var byteCount = 0
    private var chunks = 0
    private var stopped = false

    init(scope: Protection, limit: Int) {
        self.scope = scope
        self.limit = min(limit, SourcePDF.byteLimit)
    }

    mutating func append(_ bytes: Data, permit: SessionPermit, emit: (Data) throws -> Void) throws {
        try permit.require(scope)
        guard !stopped else { throw StorageFailure.conflict }
        stopped = true
        try Task.checkCancellation()
        guard limit >= byteCount, bytes.count <= limit - byteCount else { throw StorageFailure.tooLarge }
        var pending = bytes[...]
        while !pending.isEmpty {
            guard chunks < Self.maxChunks else { throw StorageFailure.tooLarge }
            let part = pending.prefix(Self.chunkSize)
            let safe = try permit.encode(part, for: .chunk(id, chunks), in: scope)
            try emit(frame(safe))
            try permit.check()
            try Task.checkCancellation()
            hash.update(data: part)
            byteCount += part.count
            chunks += 1
            pending = pending.dropFirst(part.count)
        }
        stopped = false
    }

    mutating func finish(permit: SessionPermit, emit: (Data) throws -> Void) throws -> BodyReceipt {
        try permit.require(scope)
        guard !stopped else { throw StorageFailure.conflict }
        stopped = true
        guard chunks > 0 else { throw StorageFailure.corrupt }
        let digest = Data(hash.finalize())
        let tail = try permit.encode(digest, for: .end(id, chunks), in: scope)
        try emit(frame(tail))
        try permit.check()
        try Task.checkCancellation()
        return BodyReceipt(id: id, scope: scope, byteCount: byteCount, digest: digest, chunks: chunks)
    }

    private func frame(_ bytes: Data) -> Data {
        var length = UInt32(bytes.count).bigEndian
        var output = withUnsafeBytes(of: &length) { Data($0) }
        output.append(bytes)
        return output
    }
}

extension BodyReceipt {
    /// Read at most one bounded record at a time. Never publish a prefix before verifying the terminal record.
    func open(permit: SessionPermit, read: (Int) throws -> Data) throws -> Data {
        try permit.require(scope)
        try Task.checkCancellation()
        guard (1...SourcePDF.byteLimit).contains(byteCount),
            (1...BodyStream.maxChunks).contains(chunks), digest.count == SHA256.byteCount
        else { throw StorageFailure.corrupt }
        func frame(for record: StoredRecord) throws -> Data {
            try permit.check()
            try Task.checkCancellation()
            let header = try read(4)
            let count = header.reduce(0) { ($0 << 8) | Int($1) }
            guard header.count == 4, (1...(BodyStream.chunkSize + 28)).contains(count) else {
                throw StorageFailure.corrupt
            }
            let next = try read(count)
            guard next.count == count else { throw StorageFailure.corrupt }
            return try permit.decode(next, for: record, in: scope)
        }

        guard var bytes = try? SnapshotBuffer(count: byteCount) else { throw StorageFailure.unavailable }
        var hash = SHA256()
        for index in 0..<chunks {
            let part = try frame(for: .chunk(id, index))
            guard !part.isEmpty, part.count <= BodyStream.chunkSize, part.count <= byteCount - bytes.count
            else { throw StorageFailure.corrupt }
            hash.update(data: part)
            try part.withUnsafeBytes { try bytes.append($0) }
        }
        guard bytes.count == byteCount, try frame(for: .end(id, chunks)) == digest,
            Data(hash.finalize()) == digest, try read(1).isEmpty
        else { throw StorageFailure.corrupt }
        try permit.check()
        try Task.checkCancellation()
        return try bytes.finish()
    }
}
