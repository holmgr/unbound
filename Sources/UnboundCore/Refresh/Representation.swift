import Foundation

/// Validator state belongs to one final URL with a fixed, credential-free request variant.
public struct Representation: Codable, Sendable, Equatable {
    public let effective: PublisherURL
    public private(set) var policy: CachePolicy
    private var entityTag: String?
    private var lastModified: String?

    public init(effective: PublisherURL, headers: [String: String], requested: Date, received: Date) {
        self.effective = effective
        policy = CachePolicy(headers: headers, requested: requested, received: received)
        let fields = ResponseFields(headers)
        if policy.allowsStorage {
            entityTag = fields["etag"].flatMap(Self.safeTag)
            lastModified = fields["last-modified"].flatMap(Self.safeDate)
        }
    }

    func conditions(for destination: PublisherURL) -> [String: String] {
        guard destination == effective && policy.allowsStorage else { return [:] }
        var values: [String: String] = [:]
        values["If-None-Match"] = entityTag.flatMap(Self.safeTag)
        values["If-Modified-Since"] = lastModified.flatMap(Self.safeDate)
        return values
    }

    /// The caller also checks that the original request actually sent these conditions
    /// and that the associated body is still available.
    func validated(at destination: PublisherURL, headers: [String: String], requested: Date, received: Date)
        -> Self?
    {
        guard !conditions(for: destination).isEmpty else { return nil }
        let fields = ResponseFields(headers)
        var next = self
        if let tag = fields["etag"] {
            guard Self.safeTag(tag) != nil else { return nil }
            if let entityTag, Self.opaquePart(tag) != Self.opaquePart(entityTag) { return nil }
            next.entityTag = tag
        }
        if let modified = fields["last-modified"] {
            guard Self.safeDate(modified) != nil else { return nil }
            if entityTag == nil && modified != lastModified { return nil }
            next.lastModified = modified
        }
        next.policy = policy.updating(headers: headers, requested: requested, received: received)
        if !next.policy.allowsStorage {
            next.entityTag = nil
            next.lastModified = nil
        }
        return next
    }

    private static func opaquePart(_ value: String) -> Substring {
        value.dropFirst(value.hasPrefix("W/") ? 2 : 0)
    }

    private static func safeTag(_ value: String) -> String? {
        let bytes = opaquePart(value).utf8
        guard value.utf8.count <= 4096, bytes.count >= 2, bytes.first == 34, bytes.last == 34,
            bytes.dropFirst().dropLast().allSatisfy({ $0 == 33 || (35...126).contains($0) })
        else { return nil }
        return value
    }

    private static func safeDate(_ value: String) -> String? {
        guard value.utf8.allSatisfy({ (32...126).contains($0) }), HTTPDate.parse(value) != nil else {
            return nil
        }
        return value
    }
}
