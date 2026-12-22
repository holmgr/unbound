import Darwin
import Foundation

public enum LinkFailure: String, Error, Sendable {
    case invalidLink, httpsRequired, credentials, nonpublic, resolutionFailed
}

/// All user entry points and redirects share this syntax gate. DNS checks are also required before a request.
public struct PublisherURL: Sendable, Hashable, Codable, CustomStringConvertible, CustomDebugStringConvertible
{
    package let url: URL
    public let host: String
    public var description: String { "[publisher]" }
    public var debugDescription: String { description }

    public init(_ value: String) throws {
        let input = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, input.utf8.count <= 16_384, !input.contains("\\"),
            input.rangeOfCharacter(from: .controlCharacters) == nil
        else { throw LinkFailure.invalidLink }
        guard input.prefix(8).lowercased() == "https://" else { throw LinkFailure.httpsRequired }
        let authority = input.dropFirst(8).prefix { !"/?#".contains($0) }
        guard !authority.contains("@") else { throw LinkFailure.credentials }
        guard !authority.contains("%"), !authority.hasSuffix(":"),
            let parsed = URL(string: input),
            var parts = URLComponents(url: parsed, resolvingAgainstBaseURL: false),
            let host = parsed.host?.lowercased(), !host.isEmpty, host.utf8.count <= 253,
            parts.user == nil, parts.password == nil, parts.scheme?.lowercased() == "https"
        else { throw LinkFailure.invalidLink }
        if authority.contains(":") && !authority.hasSuffix("]") {
            guard let port = parts.port, (1...65535).contains(port) else { throw LinkFailure.invalidLink }
        }
        try Self.checkHost(host)
        parts.scheme = "https"
        parts.host = host.contains(":") ? "[\(host)]" : host
        parts.fragment = nil
        guard let url = parts.url, url.host?.lowercased() == host, url.user == nil, url.password == nil else {
            throw LinkFailure.invalidLink
        }
        self.url = url
        self.host = host
    }

    static let locationByteLimit = 65_536

    public init(webLocation: Data) throws {
        guard webLocation.count <= Self.locationByteLimit,
            let dictionary = try? PropertyListSerialization.propertyList(from: webLocation, format: nil)
                as? [String: Any], let string = dictionary["URL"] as? String
        else { throw LinkFailure.invalidLink }
        try self.init(string)
    }

    public init(from decoder: any Decoder) throws {
        try self.init(decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(url.absoluteString)
    }

    private static func checkHost(_ host: String) throws {
        if host.contains(":") || host.utf8.allSatisfy({ (48...57).contains($0) || $0 == 46 }) {
            guard let address = PublicAddress(host), address.isPublic else { throw LinkFailure.nonpublic }
            return
        }
        let name = host.hasSuffix(".") ? String(host.dropLast()) : host
        let labels = name.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count > 1, let last = labels.last,
            ![
                "localhost", "local", "internal", "invalid", "test", "example", "onion", "lan", "localdomain",
                "arpa",
            ].contains(String(last)),
            last.utf8.contains(where: { (97...122).contains($0) }), !last.hasPrefix("0x")
        else { throw LinkFailure.nonpublic }
        guard
            labels.allSatisfy({ label in
                (1...63).contains(label.utf8.count) && label.first != "-" && label.last != "-"
                    && label.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
            })
        else { throw LinkFailure.invalidLink }
    }

    func validate(resolved: [String]) throws {
        guard !resolved.isEmpty else { throw LinkFailure.resolutionFailed }
        guard resolved.allSatisfy({ PublicAddress($0)?.isPublic == true }) else {
            throw LinkFailure.nonpublic
        }
    }
}

/// Conservative subset of routable unicast addresses. Never accept mapped, scoped or transition literals.
struct PublicAddress {
    private let bytes: [UInt8]

    init?(_ string: String) {
        guard !string.utf8.contains(0), !string.contains("%") else { return nil }
        var ipv4 = in_addr()
        var ipv6 = in6_addr()
        if inet_pton(AF_INET, string, &ipv4) == 1 {
            let raw = withUnsafeBytes(of: ipv4) { Array($0) }
            guard raw.map(String.init).joined(separator: ".") == string else { return nil }
            bytes = raw
        } else if inet_pton(AF_INET6, string, &ipv6) == 1 {
            bytes = withUnsafeBytes(of: ipv6) { Array($0) }
        } else {
            return nil
        }
    }

    var isPublic: Bool {
        let a = bytes[0]
        let b = bytes[1]
        let c = bytes[2]
        if bytes.count == 4 {
            switch (a, b, c) {
            case (0, _, _), (10, _, _), (100, 64...127, _), (127, _, _), (169, 254, _), (172, 16...31, _),
                (192, 0, 0), (192, 0, 2), (192, 88, 99), (192, 168, _), (198, 18...19, _),
                (198, 51, 100), (203, 0, 113), (224...255, _, _):
                return false
            default: return true
            }
        }
        guard a & 0xE0 == 0x20 else { return false }
        if a == 0x20 && b == 0x01 && (c < 2 || (c == 0x0d && bytes[3] == 0xb8)) { return false }
        if a == 0x20 && b == 0x02 { return false }
        if a == 0x3f && b == 0xff && c < 0x10 { return false }
        return true
    }
}
