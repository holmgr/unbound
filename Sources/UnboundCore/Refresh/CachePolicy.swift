import Foundation

public enum Reuse: Sendable, Equatable {
    case offline
    case offlineUntil(Date)
    case connectionRequired
    case onlineOnly
}

/// Private HTTP cache semantics for a single representation. Only Accept and Accept-Encoding
/// have fixed request values. Never retain a representation varying on an uncontrolled field.
public struct CachePolicy: Sendable, Codable, Equatable {
    public let verifiedAt: Date
    private let directives: Directives
    private let controlledVariant: Bool
    private let expires: Date?
    let freshUntil: Date

    public var allowsStorage: Bool { controlledVariant && !directives.noStore }
    public var allowsQuotedAnchors: Bool {
        allowsStorage && !directives.mustRevalidate && !directives.noCache
    }

    public init(headers: [String: String], requested: Date, received: Date) {
        self.init(fields: ResponseFields(headers), requested: requested, received: received, previous: nil)
    }

    /// Only call after matching a 304 to an existing representation and its validator.
    public func updating(headers: [String: String], requested: Date, received: Date) -> Self {
        Self(fields: ResponseFields(headers), requested: requested, received: received, previous: self)
    }

    private init(fields: ResponseFields, requested: Date, received: Date, previous: Self?) {
        verifiedAt = received
        directives = fields["cache-control"].map(Directives.init) ?? previous?.directives ?? Directives("")
        if let vary = fields["vary"] {
            controlledVariant = vary.lowercased().split(separator: ",").allSatisfy {
                ["accept", "accept-encoding"].contains($0.trimmingCharacters(in: .whitespaces))
            }
        } else {
            controlledVariant = previous?.controlledVariant ?? true
        }
        if let raw = fields["expires"] {
            expires = HTTPDate.parse(raw) ?? .distantPast
        } else {
            expires = previous?.expires
        }

        // RFC 9111 section 4.2.3. Revalidation uses new age metadata, never the old Age.
        guard let age = seconds(fields["age"] ?? "0"),
            let date = fields["date"].map(HTTPDate.parse) ?? received,
            received >= requested
        else {
            freshUntil = received
            return
        }
        let lifetime = directives.maxAge ?? max(0, expires?.timeIntervalSince(date) ?? 0)
        let apparentAge = max(0, received.timeIntervalSince(date))
        let initialAge = max(apparentAge, age + received.timeIntervalSince(requested))
        freshUntil = received.addingTimeInterval(max(0, lifetime - initialAge))
    }

    /// A concurrent validation can advance age metadata during the first
    /// request. It cannot grant an offline interval to a no-cache response.
    func reconfirmsNoCache(_ earlier: CachePolicy) -> Bool {
        allowsStorage && earlier.allowsStorage && directives.noCache
            && directives == earlier.directives && expires == earlier.expires
            && verifiedAt >= earlier.verifiedAt
    }

    public func reuse(at now: Date) -> Reuse {
        guard allowsStorage else { return .onlineOnly }
        if directives.noCache { return .connectionRequired }
        if directives.mustRevalidate {
            return isFresh(at: now) ? .offlineUntil(freshUntil) : .connectionRequired
        }
        return .offline
    }

    public func isFresh(at now: Date) -> Bool { now >= verifiedAt && now < freshUntil }
    public func mayPin(at now: Date) -> Bool {
        switch reuse(at: now) {
        case .offline, .offlineUntil: true
        case .connectionRequired, .onlineOnly: false
        }
    }
}

struct ResponseFields {
    private var values: [String: String] = [:]
    init(_ headers: [String: String]) {
        for (key, value) in headers {
            let name = key.lowercased()
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            values[name] = values[name].map { $0 + "," + trimmed } ?? trimmed
        }
    }
    subscript(_ name: String) -> String? { values[name] }
}

private struct Directives: Sendable, Codable, Equatable {
    var maxAge: TimeInterval?
    var noStore = false
    var noCache = false
    var mustRevalidate = false

    init(_ value: String) {
        guard value.utf8.count <= 32_768 else {
            noStore = true
            return
        }
        var part = ""
        var quoted = false
        var escaped = false
        for char in value {
            if char.isNewline {
                noStore = true
                return
            }
            if escaped {
                escaped = false
            } else if char == "\\" && quoted {
                escaped = true
            } else if char == "\"" {
                quoted.toggle()
            } else if !quoted && char == "," {
                apply(part)
                part.removeAll(keepingCapacity: true)
                continue
            } else if !quoted && char == ";" {
                noStore = true
            }
            part.append(char)
        }
        if quoted { noStore = true }
        apply(part)
    }

    private mutating func apply(_ value: String) {
        let parts = value.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        guard let first = parts.first else { return }
        let key = first.trimmingCharacters(in: .whitespaces).lowercased()
        switch key {
        case "no-store", "must-understand": noStore = true
        case "no-cache": noCache = true
        case "must-revalidate": mustRevalidate = true
        case "max-age":
            guard maxAge == nil, parts.count == 2 else {
                maxAge = 0
                return
            }
            var argument = parts[1].trimmingCharacters(in: .whitespaces)
            if argument.count >= 2 && argument.hasPrefix("\"") && argument.hasSuffix("\"") {
                argument = String(argument.dropFirst().dropLast())
            }
            maxAge = seconds(argument) ?? 0
        default:
            if key.contains(where: { $0.isWhitespace || $0 == "\"" }) { noStore = true }
        }
    }
}

private func seconds(_ digits: String) -> TimeInterval? {
    guard !digits.isEmpty, digits.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
    return min(TimeInterval(digits) ?? 2_147_483_648, 2_147_483_648)
}

enum HTTPDate {
    private static let parsers: [DateFormatter] = [
        "EEE',' dd MMM yyyy HH':'mm':'ss 'GMT'", "EEEE',' dd-MMM-yy HH':'mm':'ss 'GMT'",
        "EEE MMM d HH':'mm':'ss yyyy",
    ].map { format in
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.timeZone = TimeZone(secondsFromGMT: 0)
        date.isLenient = false
        date.dateFormat = format
        return date
    }

    static func parse(_ raw: String) -> Date? {
        guard raw.utf8.count <= 64 else { return nil }
        return parsers.lazy.compactMap { $0.date(from: raw) }.first
    }
}
