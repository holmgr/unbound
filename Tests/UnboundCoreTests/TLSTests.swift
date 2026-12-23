import Foundation
import Network
import Testing
import UnboundFixtures

@testable import UnboundCore

/// Only the local destination changes. There is deliberately no trust delegate in this test.
private struct TLSRoute: PublisherRoute {
    let port: UInt16
    func socket(for source: PublisherURL, automatic: Bool, permit: SessionPermit) async throws
        -> PublisherSocket
    {
        let target = NWEndpoint.hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(integerLiteral: port))
        return PublisherSocket(endpoints: [target]) { endpoint in
            NWConnection(
                to: endpoint,
                using: PublisherEndpoints.parameters(serverName: "127.0.0.1", automatic: automatic))
        }
    }
    func checkPeer(_ address: String?) throws {
        guard address == "127.0.0.1" else { throw LinkFailure.nonpublic }
    }
}

private struct TLSProcess: Sendable {
    let child: Process
    let route: TLSRoute

    static func start(trusted: Bool, named: Bool = false) async throws -> Self {
        try await withCheckedThrowingContinuation { opened in
            DispatchQueue.global().async {
                let script = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                    .appending(path: "Driver/https_fixture.py")
                let child = Process()
                let result = Pipe()
                let content = Pipe()
                child.standardInput = content
                child.executableURL = URL(filePath: "/usr/bin/python3")
                child.arguments = [
                    "-I", "-B", script.path, trusted ? "trusted" : (named ? "named" : "untrusted"),
                ]
                child.standardError = FileHandle.nullDevice
                child.standardOutput = result
                do {
                    try child.run()
                    if trusted {
                        try content.fileHandleForWriting.write(contentsOf: ReferenceManual.pdf(.original))
                    }
                    try content.fileHandleForWriting.close()
                    let port = result.fileHandleForReading.readData(ofLength: 2)
                    guard port.count == 2 else { throw TransportFailure.unavailable }
                    let value = UInt16(port[0]) << 8 | UInt16(port[1])
                    guard value > 1024 else { throw TransportFailure.unavailable }
                    opened.resume(returning: Self(child: child, route: TLSRoute(port: value)))
                } catch {
                    if child.isRunning { child.terminate() }
                    opened.resume(throwing: TransportFailure.unavailable)
                }
            }
        }
    }

    func completed() async -> Bool {
        await withCheckedContinuation { stopped in
            DispatchQueue.global().async {
                child.waitUntilExit()
                stopped.resume(returning: child.terminationStatus == 0 && child.terminationReason == .exit)
            }
        }
    }
}

@Test(.libraryFixture) @MainActor
func platformTLSRejectsAnUntrustedLoopbackPeerBeforeAnyHTTPBytes() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let source = try PublisherURL("https://manuals.example.com/guide")
    let server = try await TLSProcess.start(trusted: false)
    let client = PublisherHTTP(route: server.route, timeout: 4)
    await #expect(throws: TransportFailure.untrusted) {
        try await client.transfer(from: source, permit: owner.permit())
    }
    #expect(await server.completed())
    if ProcessInfo.processInfo.environment["UNBOUND_REQUIRE_TRUSTED_FIXTURE"] == "1" {
        let trusted = try await TLSProcess.start(trusted: true)
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let secure = LinkedLibrary(
            store: LibraryStore(root: space.root, scope: .ordinary), route: trusted.route, timeout: 4)
        let result = try await owner.openLink(source, using: secure)
        #expect(result.reading.summary.pageCount == 4 && result.reading.origin == .onlineOnly)
        #expect(space.files.isEmpty)
        #expect(await trusted.completed())
    }
}

@Test func platformTLSRejectsUntrustedNumericConnectionsWithTheOriginalServerName() async throws {
    let source = try PublisherURL("https://manuals.example.com/guide")
    let server = try await TLSProcess.start(trusted: false, named: true)
    let target = NWEndpoint.hostPort(
        host: .ipv4(.loopback), port: NWEndpoint.Port(integerLiteral: server.route.port))
    let socket = PublisherSocket(endpoints: [target]) { endpoint in
        NWConnection(
            to: endpoint, using: PublisherEndpoints.parameters(serverName: source.host, automatic: false))
    }
    await #expect(throws: TransportFailure.untrusted) {
        try await socket.stream(
            URLRequest(url: source.url), source: source, limit: 32, timeout: 4, permit: SessionPermit()
        ) { _ in Issue.record("No application bytes may be delivered") }
    }
    #expect(await server.completed())
}
