import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test func privateRequestConfigurationNeverCarriesCookiesCredentialStorageOrAURLCache() throws {
    let source = try PublisherURL("https://manuals.example.com/book?secret=1")
    let client = PublisherHTTP()
    let config = client.configuration(automatic: true)
    #expect(config.urlCache == nil && config.urlCredentialStorage == nil && config.httpCookieStorage == nil)
    #expect(!config.httpShouldSetCookies && config.httpCookieAcceptPolicy == .never)
    #expect(!config.allowsExpensiveNetworkAccess && !config.allowsConstrainedNetworkAccess)
    #expect(config.timeoutIntervalForRequest == 30)
    #expect(config.requestCachePolicy == .reloadIgnoringLocalCacheData)
    #expect(client.configuration(automatic: false).allowsExpensiveNetworkAccess)
    let request = client.request(
        source.url,
        conditions: [
            "If-None-Match": "\"a\"", "If-Modified-Since": "Fri, 10 Oct 2025 09:00:00 GMT",
            "Authorization": "secret", "Cookie": "session",
        ])
    #expect(request.httpMethod == "GET" && !request.httpShouldHandleCookies)
    #expect(
        request.value(forHTTPHeaderField: "Cookie") == nil
            && request.value(forHTTPHeaderField: "Authorization") == nil)
    #expect(request.value(forHTTPHeaderField: "If-None-Match") == "\"a\"")
    #expect(request.value(forHTTPHeaderField: "If-Modified-Since") != nil)
    #expect(request.value(forHTTPHeaderField: "Accept-Encoding") == "identity")
    #expect(request.value(forHTTPHeaderField: "Accept")?.contains("application/pdf") == true)
}

@Test func transferHeadersRejectOversizePartialUnsupportedAndLoginResponsesBeforeStorage() throws {
    func head(_ status: Int = 200, _ fields: [String: String] = [:]) throws -> HTTPHead {
        let target = try PublisherURL("https://manuals.example.com/book")
        let response = try #require(
            HTTPURLResponse(
                url: target.url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: fields))
        return try HTTPHead(response, limit: 64)
    }
    #expect(
        try head(200, ["Content-Length": "32", "Content-Type": "application/pdf;charset=binary"])
            .expectedBytes == 32)
    #expect(try head().expectedBytes == nil)
    #expect(try head(200, ["Set-Cookie": "id", "ETag": "\"good\""]).fields == ["etag": "\"good\""])
    #expect(throws: TransportFailure.tooLarge) { try head(200, ["Content-Length": "65"]) }
    #expect(throws: TransportFailure.invalidResponse) { try head(200, ["Content-Length": "-1"]) }
    #expect(throws: TransportFailure.invalidResponse) { try head(200, ["Content-Length": "30, 50"]) }
    #expect(throws: TransportFailure.invalidResponse) { try head(200, ["Content-Range": "bytes 2-4/10"]) }
    #expect(throws: TransportFailure.invalidResponse) { try head(200, ["Content-Encoding": "gzip"]) }
    #expect(throws: TransportFailure.notPDF) { try head(200, ["Content-Type": "text/html; charset=utf-8"]) }
    #expect(throws: TransportFailure.invalidResponse) { try head(206) }
    #expect(throws: TransportFailure.notFound) { try head(404) }
    #expect(throws: TransportFailure.authentication) { try head(401) }
    #expect(throws: TransportFailure.unavailable) { try head(503) }
    #expect(throws: TransportFailure.invalidResponse) { try head(302) }
    #expect(try head(307, ["Location": "../new"]).redirect == "../new")
    #expect(try head(304, ["Content-Length": "50000"]).expectedBytes == nil)
}

@Test func aSteadySlowTransferOfTheLargestPDFFitsTheOverallTimeout() {
    let slowest = 64.0 * 1024
    let largest = PublisherHTTP().configuration(automatic: false)
    #expect(largest.timeoutIntervalForResource >= Double(SourcePDF.byteLimit) / slowest)
    let small = PublisherHTTP(limit: 1024).configuration(automatic: false)
    #expect(small.timeoutIntervalForResource < 181)
}

@Test func everyUnconditionalRequestFieldIsAFixedVariant() throws {
    let source = try PublisherURL("https://manuals.example.com/current")
    let sent = try #require(PublisherHTTP().request(source.url, conditions: [:]).allHTTPHeaderFields)
    #expect(sent.count == 3 && sent["Origin"] == nil)
    for field in sent.keys {
        let policy = CachePolicy(headers: ["Vary": field], requested: .now, received: .now)
        #expect(policy.allowsStorage, "\(field)")
    }
}
