import CryptoKit
import Foundation
import Testing
import UnboundCore
import UnboundFixtures
import os

@testable import UnboundRendering

private let address = "https://manuals.example.com/current"

@MainActor private final class RecheckOwner: SessionAuthenticating {
    let key = SymmetricKey(size: .bits256)
    func authenticate() async throws -> SymmetricKey { key }
    func cancel() {}
}

@MainActor private func recheckUntil(_ ready: () -> Bool) async throws {
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    while !ready() {
        guard ContinuousClock.now < deadline else { throw TransportFailure.timedOut }
        try await Task.sleep(for: .milliseconds(10))
    }
}

@Test(arguments: [false, true]) @MainActor
func readerRechecksAStaleSavedLinkAfterShowingTheOfflinePage(restoring: Bool) async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_744_170_000))
    let store = LibraryStore(root: root, scope: .ordinary, now: { clock.withLock { $0 } })
    let server = try await LocalPublisher.start([
        .init(200, headers: ["ETag": "\"a\""], body: ReferenceManual.pdf(.original)),
        .init(200, body: Data([1]), hold: true),
        .init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.inserted)),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let first = ReaderWindow(session: WindowSession(scope: .ordinary), client: client)
    let window = first.session.id
    let draft = try #require(first.enterLink(address))
    await first.submitLink(draft)?.value
    try await first.display.go(to: 1)
    let before = try #require(first.display.reading)
    #expect(await first.finishWrites())
    first.close()
    #expect(server.requests.count == 1)
    clock.withLock { $0.addTimeInterval(60) }
    let reader = ReaderWindow(session: WindowSession(scope: .ordinary, id: window), client: client)
    defer { reader.close() }
    if restoring {
        let open = try #require(reader.restoreWindow(window))
        await open.value
    } else {
        let approved = try #require(reader.enterLink(address))
        let open = try #require(reader.submitLink(approved))
        await open.value
    }
    #expect(!reader.isOpening && reader.display.reading?.revision == before.revision)
    #expect(reader.display.reading?.anchor.page == (restoring ? 1 : 0))
    let focus = try #require(reader.display.focus)
    try await server.waitForRequest(2)
    #expect(reader.link.isChecking && reader.transfer == nil && reader.problem == nil)
    #expect(server.requests.last?.fields["if-none-match"] == "\"a\"")
    reader.link.cancelCheck()
    try await recheckUntil { !reader.link.isChecking }
    #expect(reader.link.failure == .interrupted && reader.display.focus?.id == focus.id)
    let retry = try #require(reader.link.check())
    await retry.value
    #expect(reader.link.failure == nil && reader.link.choices.first?.action == .viewUpdate)
    #expect(reader.display.reading?.revision == before.revision && reader.display.focus?.id == focus.id)
    #expect(server.requests.count == 3 && reader.problem == nil)
    #expect(await reader.finishWrites())
}

@Test @MainActor
func readerRechecksOnlyAfterAnAuthorizedPrivateRestoreAndStopsOnLock() async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_744_170_000))
    let store = LibraryStore(root: root, scope: .protected, now: { clock.withLock { $0 } })
    let server = try await LocalPublisher.start([
        .init(
            200, headers: ["ETag": "\"a\"", "Cache-Control": "max-age=90"],
            body: ReferenceManual.pdf(.original)),
        .init(200, hold: true),
    ])
    defer { server.stop() }
    let owner = WindowSession(scope: .protected, authenticator: RecheckOwner())
    let reader = ReaderWindow(session: owner, client: LinkedLibrary(store: store, route: server.route))
    defer { reader.close() }
    try await owner.unlock()
    let draft = try #require(reader.enterLink(address))
    await reader.submitLink(draft)?.value
    #expect(await reader.finishWrites())
    owner.lock()
    clock.withLock { $0.addTimeInterval(60) }
    #expect(reader.restoreWindow(owner.id) == nil)
    try await owner.unlock()
    await reader.restoreWindow(owner.id)?.value
    try await recheckUntil { reader.link.item?.isFresh == true }
    #expect(!reader.link.isChecking && server.requests.count == 1)
    #expect(await reader.finishWrites())
    owner.lock()
    clock.withLock { $0.addTimeInterval(30) }
    #expect(reader.restoreWindow(owner.id) == nil && server.requests.count == 1)
    try await owner.unlock()
    await reader.restoreWindow(owner.id)?.value
    try await server.waitForRequest(2)
    #expect(reader.link.isChecking && reader.display.reading != nil)
    owner.lock()
    #expect(!reader.link.isChecking && reader.display.reading == nil && reader.link.item == nil)
    #expect(reader.link.check() == nil && server.requests.count == 2)
}

@Test @MainActor
func readerSkipsAnImmediateExtraRequestAfterDownloadOrForegroundRevalidation() async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    // Time advances on every read so a duplicate check would be due, even
    // if validation and display occur within the same real clock tick.
    let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_744_170_000))
    let store = LibraryStore(
        root: root, scope: .ordinary,
        now: {
            clock.withLock { instant in
                instant.addTimeInterval(1)
                return instant
            }
        })
    let server = try await LocalPublisher.start([
        .init(
            200, headers: ["ETag": "\"a\"", "Cache-Control": "no-cache"], body: ReferenceManual.pdf(.original)
        ),
        .init(304),
    ])
    defer { server.stop() }
    let reader = ReaderWindow(
        session: WindowSession(scope: .ordinary),
        client: LinkedLibrary(store: store, route: server.route))
    defer { reader.close() }
    for count in 1...2 {
        let draft = try #require(reader.enterLink(address))
        let action = try #require(reader.submitLink(draft))
        await action.value
        try await recheckUntil { reader.link.item != nil && !reader.link.isChecking }
        #expect(reader.problem == nil && reader.link.failure == nil)
        #expect(reader.link.item?.reuse == .connectionRequired && server.requests.count == count)
        #expect(await reader.finishWrites())
    }
    #expect(server.requests.last?.fields["if-none-match"] == "\"a\"")
}
