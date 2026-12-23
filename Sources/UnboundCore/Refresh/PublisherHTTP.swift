import Foundation

struct PublisherHTTP: Sendable {
    let route: any PublisherRoute
    let timeout: TimeInterval
    let limit: Int
    private let pace = TransferPace()

    init(
        route: any PublisherRoute = PublicRoute(), timeout: TimeInterval = 30,
        limit: Int = SourcePDF.byteLimit
    ) {
        self.route = route
        self.timeout = timeout
        self.limit = min(limit, SourcePDF.byteLimit)
    }
    func configuration(automatic: Bool) -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.allowsExpensiveNetworkAccess = !automatic
        config.allowsConstrainedNetworkAccess = !automatic
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = pace.deadline(after: limit)
        config.httpMaximumConnectionsPerHost = 2
        return config
    }

    /// Build a new request on every hop. Never forward a redirect's proposed request or its headers.
    func request(_ url: URL, conditions: [String: String]) -> URLRequest {
        var request = URLRequest(
            url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpShouldHandleCookies = false
        request.setValue("application/pdf, application/octet-stream;q=0.8", forHTTPHeaderField: "Accept")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.setValue("Unbound/1", forHTTPHeaderField: "User-Agent")
        for field in ["If-None-Match", "If-Modified-Since"] {
            if let value = conditions[field], value.utf8.count <= 4096,
                value.utf8.allSatisfy({ (32...126).contains($0) })
            {
                request.setValue(value, forHTTPHeaderField: field)
            }
        }
        return request
    }
}

struct HTTPHead: Sendable {
    let status: Int
    let fields: [String: String]
    let redirect: String?
    let expectedBytes: Int?

    init(_ response: HTTPURLResponse, limit: Int) throws {
        status = response.statusCode
        switch status {
        case 200, 304: redirect = nil
        case 301, 302, 303, 307, 308:
            guard let location = response.value(forHTTPHeaderField: "Location"), !location.isEmpty else {
                throw TransportFailure.invalidResponse
            }
            redirect = location
        case 401, 403, 407: throw TransportFailure.authentication
        case 404, 410: throw TransportFailure.notFound
        case 429, 500...599: throw TransportFailure.unavailable
        default: throw TransportFailure.invalidResponse
        }
        var values: [String: String] = [:]
        for field in ["cache-control", "vary", "age", "date", "expires", "etag", "last-modified"] {
            if let value = response.value(forHTTPHeaderField: field) {
                guard value.utf8.count <= 32_768 else { throw TransportFailure.invalidResponse }
                values[field] = value
            }
        }
        fields = values
        guard status == 200 else {
            expectedBytes = nil
            return
        }
        guard response.value(forHTTPHeaderField: "Content-Range") == nil,
            (response.value(forHTTPHeaderField: "Content-Encoding")?.lowercased() ?? "identity") == "identity"
        else { throw TransportFailure.invalidResponse }
        if let type = response.mimeType?.lowercased(), type == "text/html" || type == "application/xhtml+xml"
        {
            throw TransportFailure.notPDF
        }
        if let length = response.value(forHTTPHeaderField: "Content-Length") {
            guard length.utf8.allSatisfy({ (48...57).contains($0) }), let count = Int(length), count > 0
            else {
                throw TransportFailure.invalidResponse
            }
            guard count <= limit else { throw TransportFailure.tooLarge }
            expectedBytes = count
        } else {
            expectedBytes = nil
        }
    }
}
