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
        let digest = Data(hash.finalize())
        return try CatalogDatabase.transaction(files, .write, permit: attempt.permit) { db in
            var record = try db.current(attempt)
            var previous = try record.revision(attempt.publisher)
            if previous.body?.digest == digest || !previous.response.policy.allowsStorage {
                try discardBody(&previous, from: &record, permit: attempt.permit)
                previous.response = Representation(
                    effective: record.source, headers: ["Cache-Control": "no-store"],
                    requested: response.policy.verifiedAt, received: response.policy.verifiedAt)
                record.revisions[previous.id] = previous
                record.limitMetadata(for: previous.id)
                record.onlineChange = nil
            } else {
                record.onlineChange = response.policy.verifiedAt
            }
            record.refreshID = nil
            record.lastFailure = nil
            try db.save(record)
            return .onlineOnly
        }
    }
}
