import Foundation
import Network
import Testing
import os

@testable import UnboundCore

@Test func oneAddressLookupYieldsOnlyNumericSocketDestinationsAndKeepsTheTLSIdentity() async throws {
    let calls = OSAllocatedUnfairLock(initialState: 0)
    let route = PublicRoute { _, _ in
        let first = calls.withLock { count in
            count += 1
            return count == 1
        }
        return first ? ["8.8.8.8", "2606:4700:4700::1111", "8.8.8.8"] : ["127.0.0.1"]
    }
    let source = try PublisherURL("https://manuals.example.com:8443/path?opaque=1")
    let plan = try await route.endpoints(for: source, permit: SessionPermit())
    let ipv4 = try #require(IPv4Address("8.8.8.8"))
    let ipv6 = try #require(IPv6Address("2606:4700:4700::1111"))
    #expect(plan.name == source.host)
    #expect(
        plan.destinations == [
            .hostPort(host: .ipv4(ipv4), port: 8443), .hostPort(host: .ipv6(ipv6), port: 8443),
        ])
    let auto = plan.parameters(automatic: true)
    #expect(auto.prohibitExpensivePaths && auto.prohibitConstrainedPaths && auto.preferNoProxies)
    let explicit = plan.parameters(automatic: false)
    #expect(
        !explicit.prohibitExpensivePaths && !explicit.prohibitConstrainedPaths && explicit.preferNoProxies)
    #expect(calls.withLock { $0 } == 1)
    await #expect(throws: LinkFailure.nonpublic) {
        try await route.endpoints(for: source, permit: SessionPermit())
    }
    #expect(calls.withLock { $0 } == 2)
}

@Test func noConnectionPlanIsProducedForAnEmptyOrMixedAnswer() async throws {
    let source = try PublisherURL("https://manuals.example.com/path")
    let mixed = PublicRoute { _, _ in ["8.8.8.8", "fe80::1"] }
    let empty = PublicRoute { _, _ in [] }
    await #expect(throws: LinkFailure.nonpublic) {
        try await mixed.endpoints(for: source, permit: SessionPermit())
    }
    await #expect(throws: LinkFailure.resolutionFailed) {
        try await empty.endpoints(for: source, permit: SessionPermit())
    }
}
