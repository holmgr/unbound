import Foundation

/// A single, non-pipelined HTTP/1.x GET. No redirects, authentication, cookies,
/// cache, compression or embedded resource fetching at this layer.
struct HTTPWire {
    let source: PublisherURL
    let limit: Int
    private enum Phase {
        case head
        case fixed(Int)
        case untilClose, chunkLine
        case chunk(Int)
        case endChunk, finalLine, done
    }
    private var phase = Phase.head
    private var buffer = Data()
    private var scanned = 0
    private var informational = 0
    private var bodyLimit: Int
    private var framingBudget = 8 * 1024 * 1024

    var complete: Bool {
        if case .done = phase { return true }
        return false
    }

    init(source: PublisherURL, limit: Int) {
        self.source = source
        self.limit = limit
        bodyLimit = limit
    }

    struct Batch: Sendable {
        var response: HTTPURLResponse?
        var body = Data()
    }

    private static let fixedFields = ["Accept", "Accept-Encoding", "User-Agent"]
    private static let conditionalFields = ["If-None-Match", "If-Modified-Since"]

    /// Lowercase names whose value, or absence, is the same in every request.
    static let unvaryingFields = Set(fixedFields.map { $0.lowercased() }).union([
        "origin", "access-control-request-headers", "access-control-request-method",
    ])

    static func get(_ request: URLRequest, for source: PublisherURL) throws -> Data {
        guard request.url == source.url, request.httpMethod == "GET",
            let parts = URLComponents(url: source.url, resolvingAgainstBaseURL: false)
        else { throw LinkFailure.invalidLink }
        var target = parts.percentEncodedPath.isEmpty ? "/" : parts.percentEncodedPath
        if let query = parts.percentEncodedQuery { target += "?" + query }
        guard target.first == "/", target.utf8.allSatisfy({ (33...126).contains($0) })
        else { throw LinkFailure.invalidLink }
        var authority = source.host.contains(":") ? "[\(source.host)]" : source.host
        if let port = source.url.port { authority += ":\(port)" }
        var lines = ["GET \(target) HTTP/1.1", "Host: \(authority)", "Connection: close"]
        for field in fixedFields + conditionalFields {
            guard let value = request.value(forHTTPHeaderField: field) else { continue }
            guard value.utf8.count <= 4096, value.utf8.allSatisfy({ (32...126).contains($0) }) else {
                throw LinkFailure.invalidLink
            }
            lines.append(field + ": " + value)
        }
        let bytes = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        guard bytes.count <= 32_768 else { throw LinkFailure.invalidLink }
        return bytes
    }

    mutating func receive(_ data: Data, end: Bool = false) throws -> Batch {
        guard !complete else { throw TransportFailure.invalidResponse }
        guard data.count <= BodyStream.chunkSize else { throw TransportFailure.tooLarge }
        buffer.append(data)
        var batch = Batch()
        parse: while !buffer.isEmpty {
            switch phase {
            case .head:
                guard let bytes = try prefix(through: Self.separator, maximum: 65_536) else { break parse }
                batch.response = try parseHead(bytes)
            case .fixed(let left):
                let count = min(left, buffer.count)
                try consume(count, into: &batch)
                phase = left == count ? .done : .fixed(left - count)
            case .untilClose:
                try consume(buffer.count, into: &batch)
            case .chunkLine:
                guard let line = try prefix(through: Self.newline, maximum: 1024) else { break parse }
                framingBudget -= line.count + 4
                guard framingBudget >= 0 else { throw TransportFailure.tooLarge }
                let size = line.prefix(while: { $0 != 59 })
                guard !size.isEmpty, size.count <= 16,
                    line.allSatisfy({ (32...126).contains($0) }),
                    size.allSatisfy({
                        (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
                    }),
                    let count = Int(String(decoding: size, as: UTF8.self), radix: 16)
                else { throw TransportFailure.invalidResponse }
                guard count <= bodyLimit else { throw TransportFailure.tooLarge }
                phase = count == 0 ? .finalLine : .chunk(count)
            case .chunk(let left):
                let count = min(left, buffer.count)
                try consume(count, into: &batch)
                phase = left == count ? .endChunk : .chunk(left - count)
            case .endChunk, .finalLine:
                guard buffer.count >= 2 else { break parse }
                // Refuse trailers. A later field must never change policy after storage began.
                guard buffer.starts(with: Self.newline) else { throw TransportFailure.invalidResponse }
                buffer.removeFirst(2)
                if case .finalLine = phase { phase = .done } else { phase = .chunkLine }
            case .done: throw TransportFailure.invalidResponse
            }
        }
        if end {
            if case .untilClose = phase { phase = .done }
            guard complete else { throw TransportFailure.truncated }
        }
        return batch
    }

    private static let separator = Data("\r\n\r\n".utf8)
    private static let newline = Data("\r\n".utf8)

    private mutating func prefix(through mark: Data, maximum: Int) throws -> Data? {
        let start = buffer.startIndex + max(0, scanned - mark.count + 1)
        guard let range = buffer.range(of: mark, in: start..<buffer.endIndex) else {
            guard buffer.count < maximum else { throw TransportFailure.tooLarge }
            scanned = buffer.count
            return nil
        }
        guard range.upperBound - buffer.startIndex <= maximum else { throw TransportFailure.tooLarge }
        scanned = 0
        let result = buffer[..<range.lowerBound]
        buffer.removeFirst(range.upperBound - buffer.startIndex)
        return result
    }

    private mutating func consume(_ count: Int, into batch: inout Batch) throws {
        guard count <= bodyLimit else { throw TransportFailure.tooLarge }
        batch.body.append(buffer.prefix(count))
        bodyLimit -= count
        buffer.removeFirst(count)
    }

    private mutating func parseHead(_ bytes: Data) throws -> HTTPURLResponse? {
        let lines = String(decoding: bytes, as: UTF8.self).components(separatedBy: "\r\n")
        guard lines.count <= 256, let first = lines.first,
            first.utf8.allSatisfy({ (32...126).contains($0) })
        else { throw TransportFailure.invalidResponse }
        let status = first.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
        guard status.count >= 2, ["HTTP/1.1", "HTTP/1.0"].contains(status[0]),
            status[1].count == 3, let code = Int(status[1]), (100...599).contains(code)
        else { throw TransportFailure.invalidResponse }
        var fields: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":"), colon != line.startIndex,
                line[..<colon].utf8.allSatisfy(Self.isToken)
            else { throw TransportFailure.invalidResponse }
            let key = line[..<colon].lowercased()
            let raw = line[line.index(after: colon)...]
            guard raw.utf8.allSatisfy({ $0 == 9 || ($0 >= 32 && $0 != 127) })
            else { throw TransportFailure.invalidResponse }
            guard Self.accepted.contains(key) else { continue }
            guard raw.utf8.allSatisfy({ $0 < 128 }) else { throw TransportFailure.invalidResponse }
            let value = raw.trimmingCharacters(in: .whitespaces)
            if let previous = fields[key] {
                guard key == "cache-control" || key == "vary" else { throw TransportFailure.invalidResponse }
                fields[key] = previous + ", " + value
            } else {
                fields[key] = value
            }
        }
        let length = fields["content-length"]
        let transfer = fields["transfer-encoding"]?.lowercased()
        guard fields["trailer"] == nil, transfer == nil || (transfer == "chunked" && length == nil) else {
            throw TransportFailure.invalidResponse
        }
        if code < 200 {
            guard [100, 102, 103].contains(code), informational < 4, length == nil, transfer == nil
            else { throw TransportFailure.invalidResponse }
            informational += 1
            return nil
        }
        guard
            let response = HTTPURLResponse(
                url: source.url, statusCode: code, httpVersion: String(status[0]), headerFields: fields)
        else { throw TransportFailure.invalidResponse }
        let head = try HTTPHead(response, limit: limit)
        if code == 304 {
            phase = .done
        } else {
            if head.redirect != nil { bodyLimit = 65_536 }
            if let length {
                guard !length.isEmpty, length.utf8.allSatisfy({ (48...57).contains($0) }),
                    let count = Int(length)
                else { throw TransportFailure.invalidResponse }
                guard count <= bodyLimit else { throw TransportFailure.tooLarge }
                phase = count == 0 ? .done : .fixed(count)
            } else {
                phase = transfer == nil ? .untilClose : .chunkLine
            }
        }
        return response
    }

    private static let accepted: Set<String> = [
        "cache-control", "vary", "age", "date", "expires", "etag", "last-modified", "location",
        "transfer-encoding", "trailer", "content-type", "content-encoding", "content-range", "content-length",
    ]

    private static func isToken(_ byte: UInt8) -> Bool {
        (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
            || "!#$%&'*+-.^_|~".utf8.contains(byte) || byte == 96
    }
}
