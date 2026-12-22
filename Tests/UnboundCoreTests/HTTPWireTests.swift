import Foundation
import Testing

@testable import UnboundCore

@Test func socketRequestRetainsTheExactAuthorityAndOnlyApprovedHTTPFields() throws {
    let link = try PublisherURL("https://Böcker.se:8443/path%20a?x=%2F%2b+%0D%0A#drop")
    var request = PublisherHTTP().request(link.url, conditions: ["If-None-Match": "\"a\""])
    for key in ["Authorization", "Proxy-Authorization", "Cookie", "X-File", "Host", "Connection"] {
        request.setValue("unsolicited", forHTTPHeaderField: key)
    }
    let bytes = try HTTPWire.get(request, for: link)
    let sent = String(decoding: bytes, as: UTF8.self)
    #expect(sent.hasPrefix("GET /path%20a?x=%2F%2b+%0D%0A HTTP/1.1\r\nHost: xn--bcker-jua.se:8443\r\n"))
    #expect(sent.hasSuffix("\r\n\r\n") && sent.contains("\r\nConnection: close\r\n"))
    #expect(
        sent.contains("\r\nIf-None-Match: \"a\"\r\n") && sent.contains("\r\nAccept-Encoding: identity\r\n"))
    #expect(!sent.contains("unsolicited") && !sent.contains("drop"))
    let other = try PublisherURL("https://manuals.example.com/")
    #expect(throws: LinkFailure.invalidLink) { try HTTPWire.get(request, for: other) }
    request.httpMethod = "POST"
    #expect(throws: LinkFailure.invalidLink) { try HTTPWire.get(request, for: link) }
}

@Test func streamingHeadersAndChunkFramingSurviveEveryBoundary() throws {
    let link = try PublisherURL("https://manuals.example.com/text")
    let message =
        "HTTP/1.1 103 Early Hints\r\nLink: <ignored>\r\n\r\n"
        + "HTTP/1.1 200 OK\r\ncache-control: private\r\nCACHE-Control: no-store\r\n"
        + "Set-Cookie: hidden\r\nTransfer-Encoding: chunked\r\n\r\n"
        + "3;extension=one\r\nabc\r\n4\r\nd\r\ne\r\n0\r\n\r\n"
    let bytes = Data(message.utf8)
    for stride in [1, 2, 7, 37, bytes.count] {
        var decoder = HTTPWire(source: link, limit: 32)
        var responses = [HTTPURLResponse]()
        var body = Data()
        var start = 0
        while start < bytes.count {
            let end = min(start + stride, bytes.count)
            let batch = try decoder.receive(bytes[start..<end], end: end == bytes.count)
            if let response = batch.response { responses.append(response) }
            body.append(batch.body)
            start = end
        }
        #expect(decoder.complete && responses.count == 1)
        let response = try #require(responses.first)
        #expect(response.value(forHTTPHeaderField: "Cache-Control") == "private, no-store")
        #expect(response.value(forHTTPHeaderField: "Set-Cookie") == nil)
        #expect(response.statusCode == 200 && body == Data("abcd\r\ne".utf8))
    }
}

@Test func fixedCloseAndNotModifiedResponsesUseDistinctBoundaries() throws {
    let link = try PublisherURL("https://manuals.example.com/text")
    var sized = HTTPWire(source: link, limit: 12)
    let first = try sized.receive(Data("HTTP/1.1 200 OK\r\nContent-Length: 4\r\n\r\nab".utf8))
    #expect(first.body == Data("ab".utf8) && !sized.complete)
    let last = try sized.receive(Data("cd".utf8))
    #expect(last.body == Data("cd".utf8) && sized.complete)
    var close = HTTPWire(source: link, limit: 12)
    _ = try close.receive(Data("HTTP/1.0 200 OK\r\n\r\nab".utf8))
    #expect(!close.complete)
    _ = try close.receive(Data(), end: true)
    #expect(close.complete)
    var validation = HTTPWire(source: link, limit: 12)
    let head = try validation.receive(Data("HTTP/1.1 304 Not Modified\r\nContent-Length: 9000\r\n\r\n".utf8))
    #expect(head.response?.statusCode == 304 && validation.complete && head.body.isEmpty)
}

@Test func ambiguousFramingOversizeAndTruncationFailClosed() throws {
    let link = try PublisherURL("https://manuals.example.com/text")
    let chunked = "Transfer-Encoding: chunked\r\n"
    let cases: [(String, TransportFailure)] = [
        ("Content-Length: 1\r\ncontent-length: 1\r\n\r\nx", .invalidResponse),
        (chunked + "Content-Length: 1\r\n\r\n", .invalidResponse),
        ("Transfer-Encoding: gzip\r\n\r\n", .invalidResponse),
        ("Content-Length: 5\r\n\r\nabc", .truncated),
        ("Content-Length: 1\r\n\r\nabc", .invalidResponse),
        ("Content-Length: 100\r\n\r\n", .tooLarge),
        ("Content-Length: 1\r\n Cache-Control: no-store\r\n\r\na", .invalidResponse),
        ("X-Foo: " + String(repeating: "x", count: 65536), .tooLarge),
        ("ETag: a\r\nETag: b\r\n\r\nx", .invalidResponse),
        (chunked + "\r\n9\r\nabc", .tooLarge),
        (chunked + "\r\n2\r\nabXY0\r\n\r\n", .invalidResponse),
        (chunked + "\r\n2\r\na", .truncated),
        (chunked + "\r\n0\r\nCache-Control: no-store\r\n\r\n", .invalidResponse),
        (chunked + "\r\nFFFFFFFFFFFFFFFFFFFFFFFFF\r\n", .invalidResponse),
        ("\r\nabcdefghi", .tooLarge),
    ]
    for (message, expected) in cases {
        var decoder = HTTPWire(source: link, limit: 8)
        #expect(throws: expected) {
            try decoder.receive(Data(("HTTP/1.1 200 OK\r\n" + message).utf8), end: true)
        }
    }
}

@Test func binaryChunksAreIndependentOfRecordSizesAndReaderLimits() throws {
    let source = try PublisherURL("https://manuals.example.com/")
    var input = Data("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n".utf8)
    var expected = Data()
    for i in 1...96 {
        let bytes = Data((0..<(i * 193)).map { UInt8(truncatingIfNeeded: $0 + i) })
        input.append(Data((String(bytes.count, radix: 16) + "\r\n").utf8))
        input.append(bytes)
        input.append(Data("\r\n".utf8))
        expected.append(bytes)
    }
    input.append(Data("0\r\n\r\n".utf8))
    var decoder = HTTPWire(source: source, limit: expected.count)
    var start = 0
    var actual = Data()
    while start < input.count {
        let end = min(start + 1 + (start &* 7 &+ 113) % 65_536, input.count)
        let batch = try decoder.receive(input[start..<end])
        actual.append(batch.body)
        start = end
    }
    let intact = actual == expected
    #expect(decoder.complete && intact)
    #expect(throws: TransportFailure.invalidResponse) { try decoder.receive(Data([1])) }
}
