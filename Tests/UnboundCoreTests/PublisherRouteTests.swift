import Foundation
import Testing
import UnboundFixtures
import os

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
    let mixed = PublicRoute { _, _ in ["8.8.8.8", "192.168.1.3"] }
    let link = try PublisherURL("https://manuals.example.com/guide")
    await #expect(throws: LinkFailure.nonpublic) {
        try await mixed.socket(for: link, automatic: false, permit: SessionPermit())
    }
    let normal = PublicRoute { _, _ in ["8.8.8.8"] }
    let endpoints = try await normal.endpoints(for: link, permit: SessionPermit())
    #expect(endpoints.name == link.host)
    let socket = try await normal.socket(for: link, automatic: false, permit: SessionPermit())
    #expect(socket.endpoints == endpoints.destinations)
    try socket.validate(using: normal)
    #expect(throws: LinkFailure.nonpublic) { try normal.checkPeer("127.0.0.1") }
    #expect(throws: LinkFailure.resolutionFailed) { try normal.checkPeer(nil) }
    try normal.checkPeer("8.8.8.8")
    let answers = try await AddressLookup.resolve("127.0.0.1", permit: SessionPermit())
    #expect(Set(answers) == ["127.0.0.1"])
}

@Test @MainActor func lookupDeadlineAndCancellationDoNotWaitForSystemResolver() async throws {
    let stalled = DispatchSemaphore(value: 0)
    defer { stalled.signal() }
    await #expect(throws: TransportFailure.timedOut) {
        try await AddressLookup.run(limit: .milliseconds(50), permit: SessionPermit()) {
            _ = stalled.wait(timeout: .now() + 2)
            return ["127.0.0.1"]
        }
    }
    let cancelled = Task { @MainActor in try await AddressLookup.resolve("127.0.0.1", permit: SessionPermit())
    }
    cancelled.cancel()
    await #expect(throws: CancellationError.self) { try await cancelled.value }
}

@Test @MainActor
func queuedPublisherLookupsCannotStartAfterRevocationOrUndeliveredExpiry() async throws {
    enum Trigger { case lockWhileQueued, lockThenDispatch, expireThenDispatch }
    for trigger in [Trigger.lockWhileQueued, .lockThenDispatch, .expireThenDispatch] {
        let clock = FixtureWindowClock()
        let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
        defer { owner.close() }
        let protection = WindowProtection(session: owner, clock: clock, visible: { true }, cover: {})
        let policy = try #require(protection)
        await policy.unlock()?.value
        let grant = try owner.permit()
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let queue = OperationQueue()
        queue.isSuspended = true
        defer { queue.isSuspended = false }
        let route = PublicRoute { _, permit in
            try await AddressLookup.run(limit: .seconds(3), permit: permit, queue: queue) {
                calls.withLock { $0 += 1 }
                throw LinkFailure.resolutionFailed
            }
        }
        let source = try PublisherURL("https://book.example.org/file")
        let http = PublisherHTTP(route: route)
        let lookup = Task { try await http.transfer(from: source, automatic: true, permit: grant) }
        defer { lookup.cancel() }
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while queue.operationCount == 0 {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
        if trigger == .expireThenDispatch {
            clock.advance(.seconds(300), deliver: false)
        } else {
            policy.lock()
        }
        if trigger != .lockWhileQueued { queue.isSuspended = false }
        await #expect(throws: ReadingError.stale) { try await lookup.value }
        queue.isSuspended = false
        await withCheckedContinuation { done in queue.addBarrierBlock { done.resume() } }
        #expect(calls.withLock { $0 } == 0)
    }
}
