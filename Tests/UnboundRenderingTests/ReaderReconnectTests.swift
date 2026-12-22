import CryptoKit
import Foundation
import Testing
import UnboundCore
import UnboundFixtures

@testable import UnboundRendering

@MainActor private final class ReconnectOwner: SessionAuthenticating {
    let key = SymmetricKey(size: .bits256)
    func authenticate() async throws -> SymmetricKey { key }
    func cancel() {}
}

@MainActor private final class SavedReader {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let server: LocalPublisher
    let scope: Protection
    private let owner = ReconnectOwner()
    let window = UUID()
    let address = "https://manuals.example.com/current?personal=1"

    init(_ replies: [LocalPublisher.Reply], scope: Protection = .ordinary, policy: String = "no-cache")
        async throws
    {
        self.scope = scope
        server = try await LocalPublisher.start(
            [
                .init(
                    200, headers: ["Cache-Control": policy, "ETag": "\"a\""],
                    body: ReferenceManual.pdf(.original))
            ] + replies)
    }

    func close() {
        server.stop()
        try? FileManager.default.removeItem(at: root)
    }

    func cold(_ id: UUID? = nil) async throws -> ReaderWindow {
        let session = WindowSession(scope: scope, id: id ?? window, authenticator: owner)
        if scope == .protected { try await session.unlock() }
        let store = LibraryStore(root: root, scope: scope)
        return ReaderWindow(session: session, client: LinkedLibrary(store: store, route: server.route))
    }

    func save(check: Bool = false, focused: Bool = true) async throws -> ReadingSnapshot {
        let reader = try await cold()
        defer { reader.close() }
        reader.checkFocus { focused }
        let input = try #require(reader.enterLink(address))
        try input.choose(.manualOnly)
        let opening = try #require(reader.submitLink(input))
        await opening.value
        try await reader.display.go(to: 1)
        let focus = try #require(reader.display.focus)
        try await reader.display.follow(SourcePosition(page: 1, offset: 334), from: focus)
        #expect(await reader.finishWrites())
        if check {
            await reader.link.inspect()?.value
            let check = try #require(reader.link.check())
            await check.value
        }
        return try #require(reader.display.reading)
    }
}

@Test(arguments: [Protection.ordinary, .protected]) @MainActor
func readerReconnectDoesNotContactThePublisherUntilTheReaderRequestsIt(scope: Protection) async throws {
    let fixture = try await SavedReader([.init(404), .init(304)], scope: scope)
    defer { fixture.close() }
    let reading = try await fixture.save()
    let reader = try await fixture.cold()
    defer { reader.close() }
    let restore = try #require(reader.restoreWindow(fixture.window))
    await restore.value
    #expect(reader.problem == .publisher(.restricted) && reader.canRetry && reader.display.reading == nil)
    #expect(reader.reconnectHost == "manuals.example.com" && fixture.server.requests.count == 1)
    let attempt = try #require(reader.retry())
    await attempt.value
    #expect(reader.problem == .publisher(.missing) && reader.reconnectHost == "manuals.example.com")
    #expect(reader.display.reading == nil && fixture.server.requests.count == 2)
    let retry = try #require(reader.retry())
    await retry.value
    #expect(reader.problem == nil && reader.reconnectHost == nil && !reader.canRetry)
    #expect(
        reader.display.reading?.revision == reading.revision
            && reader.display.reading?.anchor == reading.anchor)
    #expect(fixture.server.requests.map { $0.fields["if-none-match"] } == [nil, "\"a\"", "\"a\""])
    #expect(await reader.finishWrites())
}

@Test @MainActor
func readerReconnectRequiresTheSameGrantAndARecordedSource() async throws {
    let fixture = try await SavedReader([.init(304)], scope: .protected)
    defer { fixture.close() }
    let reading = try await fixture.save()
    let reader = try await fixture.cold()
    defer { reader.close() }
    let restore = try #require(reader.restoreWindow(fixture.window))
    await restore.value
    #expect(reader.reconnectHost == "manuals.example.com")
    reader.session.lock()
    #expect(
        reader.reconnectHost == nil && reader.retry() == nil && reader.reopenLinked(reading.document) == nil)
    try await reader.session.unlock()
    #expect(reader.retry() == nil && fixture.server.requests.count == 1)
    let missing = try #require(reader.reopenLinked(UUID()))
    await missing.value
    #expect(reader.reconnectHost == nil && reader.problem != nil && fixture.server.requests.count == 1)
    let open = try #require(reader.reopenLinked(reading.document))
    await open.value
    #expect(
        reader.display.reading?.revision == reading.revision
            && reader.display.reading?.anchor == reading.anchor)
    #expect(fixture.server.requests.count == 2)
}

@Test @MainActor
func readerReconnectNeverRequestsAnEligibleOfflineCopy() async throws {
    let fixture = try await SavedReader([], policy: "public")
    defer { fixture.close() }
    let a = try await fixture.save()
    let reader = try await fixture.cold(UUID())
    defer { reader.close() }
    let open = try #require(reader.reopenLinked(a.document))
    await open.value
    #expect(reader.display.reading?.revision == a.revision && reader.display.reading?.anchor == a.anchor)
    #expect(reader.problem == nil && reader.reconnectHost == nil && fixture.server.requests.count == 1)
}

@Test @MainActor
func readerReconnectDoesNotPromoteABackgroundWindowsPosition() async throws {
    let fixture = try await SavedReader([], policy: "public")
    defer { fixture.close() }
    let a = try await fixture.save(focused: false)
    let fresh = try await fixture.cold(UUID())
    defer { fresh.close() }
    let open = try #require(fresh.reopenLinked(a.document))
    await open.value
    #expect(fresh.display.reading?.page.index == 0)
    let previous = try await fixture.cold()
    defer { previous.close() }
    let restore = try #require(previous.restoreWindow(fixture.window))
    await restore.value
    #expect(previous.display.reading?.anchor == a.anchor && fixture.server.requests.count == 1)
}

@Test @MainActor
func readerReconnectDistinguishesEntryFailuresAndForgetsTheRetryOnDismissal() async throws {
    let fixture = try await SavedReader(
        [
            .init(200, headers: ["Content-Type": "text/html"], body: Data("html".utf8)), .init(401),
        ], policy: "public")
    defer { fixture.close() }
    let previous = try await fixture.save()
    let reader = try await fixture.cold()
    defer { reader.close() }
    let restored = try #require(reader.restoreWindow(fixture.window))
    await restored.value
    let focus = try #require(reader.display.focus)
    let draft = try #require(reader.enterLink(fixture.address + "&another"))
    let submit = try #require(reader.submitLink(draft))
    await submit.value
    #expect(reader.problem == .invalid && reader.canRetry && reader.reconnectHost == nil)
    #expect(reader.display.reading?.revision == previous.revision && reader.display.focus?.id == focus.id)
    let retry = try #require(reader.retry())
    await retry.value
    #expect(reader.problem == .publisher(.authentication) && reader.canRetry && reader.reconnectHost == nil)
    #expect(reader.display.reading?.revision == previous.revision && reader.display.focus?.id == focus.id)
    reader.dismissProblem()
    #expect(reader.problem == nil && reader.retry() == nil && fixture.server.requests.count == 3)
}
