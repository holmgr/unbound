import Foundation

/// A removed download can be recognized by a subsequent full response.
/// This has no storage location or capability to reuse a response.
struct DetachedIdentity: Codable, Hashable, Sendable {
    let digest: Data
    let byteCount: Int
}

extension StoredRevision {
    var storedIdentity: DetachedIdentity? {
        guard response.policy.allowsStorage else { return nil }
        if let body { return DetachedIdentity(digest: body.digest, byteCount: body.byteCount) }
        return detached
    }

    mutating func detachDownload() {
        if let body, response.policy.allowsStorage {
            detached = DetachedIdentity(digest: body.digest, byteCount: body.byteCount)
        }
        body = nil
    }
}
