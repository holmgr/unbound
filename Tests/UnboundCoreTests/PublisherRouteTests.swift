import Foundation
import Testing

@testable import UnboundCore

@Test func redirectResolutionRechecksEveryDestinationAndLimitsCyclesAndHops() throws {
    let source = try PublisherURL("https://manuals.example.com/folder/read?secret=1")
    var route = Redirects(source)
    try route.follow("../editions/latest?file=A%2Fb#page=1")
    #expect(route.current.url.absoluteString == "https://manuals.example.com/editions/latest?file=A%2Fb")
    try route.follow("//cdn.example.com/edition")
    #expect(route.current.host == "cdn.example.com")
    #expect(throws: TransportFailure.redirectLimit) { try route.follow(source.url.absoluteString) }
    for entry in [
        "http://archive.example.com", "https://127.0.0.1/a", "//192.168.1.1",
        "https://user:pass@manuals.example.com/", "file:///tmp/x", "", " /path\nbad", #"\\evil.example.com"#,
    ] {
        #expect(throws: (any Error).self) { try route.follow(entry) }
    }
    for i in 1...3 { try route.follow("/\(i)") }
    #expect(throws: TransportFailure.redirectLimit) { try route.follow("/six") }
}

@Test func publisherRoutesCheckAllAddressesAndFailClosedOnUnreportedPeers() async throws {
    let mixed = PublicRoute { _ in ["8.8.8.8", "192.168.1.3"] }
    let link = try PublisherURL("https://manuals.example.com/guide")
    await #expect(throws: LinkFailure.nonpublic) { try await mixed.socket(for: link, automatic: false) }
    let normal = PublicRoute { _ in ["8.8.8.8"] }
    let endpoints = try await normal.endpoints(for: link)
    #expect(endpoints.name == link.host)
    let socket = try await normal.socket(for: link, automatic: false)
    #expect(socket.endpoints == endpoints.destinations)
    try socket.validate(using: normal)
    #expect(throws: LinkFailure.nonpublic) { try normal.checkPeer("127.0.0.1") }
    #expect(throws: LinkFailure.resolutionFailed) { try normal.checkPeer(nil) }
    try normal.checkPeer("8.8.8.8")
    let answers = try await AddressLookup.resolve("127.0.0.1")
    #expect(Set(answers) == ["127.0.0.1"])
}

@Test @MainActor func lookupDeadlineAndCancellationDoNotWaitForSystemResolver() async throws {
    let stalled = DispatchSemaphore(value: 0)
    defer { stalled.signal() }
    await #expect(throws: TransportFailure.timedOut) {
        try await AddressLookup.run(limit: .milliseconds(50)) {
            _ = stalled.wait(timeout: .now() + 2)
            return ["127.0.0.1"]
        }
    }
    let cancelled = Task { @MainActor in try await AddressLookup.resolve("127.0.0.1") }
    cancelled.cancel()
    await #expect(throws: CancellationError.self) { try await cancelled.value }
}
