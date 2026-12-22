import Foundation

/// A removed download can be recognized by a subsequent full response.
/// This has no storage location or capability to reuse a response.
struct DetachedIdentity: Codable, Sendable {
    let digest: Data
    let byteCount: Int
}

extension StoredRevision {
    mutating func detachDownload() {
        if let body, response.policy.allowsStorage {
            detached = DetachedIdentity(digest: body.digest, byteCount: body.byteCount)
        }
        body = nil
    }
}
