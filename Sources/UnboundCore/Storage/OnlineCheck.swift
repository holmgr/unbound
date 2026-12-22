import CryptoKit
import Foundation

extension LibraryStore {
    /// Automatic checks never retain a restricted response for a later View Update command.
    /// If it describes different bytes, the only new state is the time to offer a fresh request.
    func finishOnlineCheck(_ attempt: RefreshAttempt, response: Representation, bytes: Data) async throws
        -> RefreshResult
    {
        try attempt.permit.require(scope)
        guard !response.policy.allowsStorage else { throw ReadingError.restricted }
        _ = try await SourcePDF.validate(data: bytes, permit: attempt.permit)
        var hash = SHA256()
        var start = bytes.startIndex
        while start < bytes.endIndex {
            try attempt.permit.check()
            try Task.checkCancellation()
            let end = min(start + BodyStream.chunkSize, bytes.endIndex)
            hash.update(data: bytes[start..<end])
            start = end
        }
        return try finishRestricted(
            attempt, verified: response.policy.verifiedAt, match: .bytes(Data(hash.finalize())))
    }

    enum RestrictedMatch {
        case validator
        case bytes(Data)

        func identifies(_ revision: StoredRevision) -> Bool {
            switch self {
            case .validator: true
            case .bytes(let digest):
                revision.body?.digest == digest || !revision.response.policy.allowsStorage
            }
        }
    }

    /// Commit the denial, delete quotes and detach the only body reference atomically.
    /// A crash or failed unlink then leaves an unreachable object for authenticated recovery.
    func finishRestricted(_ attempt: RefreshAttempt, verified: Date, match: RestrictedMatch) throws
        -> RefreshResult
    {
        let recorded = { [checkpoint] in checkpoint(.recordedOnlinePolicy) }
        let orphan: UUID? = try CatalogDatabase.transaction(
            files, .write, permit: attempt.permit, didCommit: recorded
        ) { db in
            var record = try db.current(attempt)
            var previous = try record.revision(attempt.publisher)
            guard previous.response == attempt.response else { throw ReadingError.stale }
            var body: UUID?
            if match.identifies(previous) {
                if let receipt = previous.body {
                    guard receipt.scope == scope else { throw StorageFailure.corrupt }
                    body = receipt.id
                }
                previous.body = nil
                previous.response = Representation(
                    effective: record.source, headers: ["Cache-Control": "no-store"],
                    requested: verified, received: verified)
                record.revisions[previous.id] = previous
                if record.defaultRevision == previous.id { record.pinned = false }
                record.limitMetadata(for: previous.id)
                record.onlineChange = nil
            } else {
                record.onlineChange = verified
            }
            record.refreshID = nil
            record.lastFailure = nil
            try db.save(record)
            return body
        }
        if let orphan {
            try files.remove(orphan, staged: false)
            checkpoint(.removedRevokedBody)
        }
        try attempt.permit.require(scope)
        return .onlineOnly
    }
}
