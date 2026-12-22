import CryptoKit
import Foundation
import Testing
import UnboundCore
import UnboundFixtures

@testable import UnboundRendering

@MainActor private final class LinkOwner: SessionAuthenticating {
    let key = SymmetricKey(size: .bits256)
    func authenticate() async throws -> SymmetricKey { key }
    func cancel() {}
}

private let manualAddress = "https://manuals.example.com/current"

@Test @MainActor
func readerOpensOnlySubmittedAddressesAndRestoresWithoutAPageTurnOrNetwork() async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = LibraryStore(root: root, scope: .ordinary)
    let server = try await LocalPublisher.start([
        .init(200, headers: ["ETag": "\"a\""], body: ReferenceManual.pdf(.original))
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let reader = ReaderWindow(session: WindowSession(scope: .ordinary), client: client)
    defer { reader.close() }
    let invalid = try #require(reader.enterLink("http://manuals.example.com"))
    #expect(reader.submitLink(invalid) == nil && invalid.failure == .httpsRequired)
    #expect(!reader.isOpening && server.requests.isEmpty)
    reader.dismissLink(invalid)
    let entry = try #require(reader.enterLink(manualAddress))
    reader.dismissLink(invalid)
    #expect(reader.linkDraft === entry && reader.submitLink(invalid) == nil)
    #expect(server.requests.isEmpty)
    try entry.choose(.manualOnly)
    let task = try #require(reader.submitLink(entry))
    #expect(reader.linkDraft == nil && entry.text.isEmpty && reader.isOpening)
    await task.value
    #expect(reader.problem == nil && !reader.isOpening && reader.transfer == nil)
    let page = try #require(reader.display.reading)
    #expect(page.origin == .linked && !reader.canRemember && reader.rememberedDocument == nil)
    #expect(await reader.finishWrites())
    #expect(try await store.item(page.document, permit: reader.session.permit()).updates == .manualOnly)
    let scene = reader.session.id
    reader.close()
    let fresh = ReaderWindow(session: WindowSession(scope: .ordinary, id: scene), client: client)
    defer { fresh.close() }
    let restored = try #require(fresh.restoreWindow(scene))
    await restored.value
    #expect(fresh.display.reading?.revision == page.revision)
    #expect(fresh.display.progress.document == page.document && fresh.problem == nil)
    #expect(await fresh.finishWrites())
    #expect(server.requests.count == 1)
}

@Test @MainActor
func publisherFailuresKeepTheReadingAndRetryUsesTheSameApprovedRequest() async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = LibraryStore(root: root, scope: .ordinary)
    let server = try await LocalPublisher.start([
        .init(200, body: ReferenceManual.pdf(.original)), .init(404),
        .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.inserted)),
    ])
    defer { server.stop() }
    let reader = ReaderWindow(
        session: WindowSession(scope: .ordinary),
        client: LinkedLibrary(store: store, route: server.route))
    defer { reader.close() }
    let first = try #require(reader.enterLink(manualAddress))
    let open = try #require(reader.submitLink(first))
    await open.value
    let before = try #require(reader.display.reading)
    let second = try #require(reader.enterLink(manualAddress + "?second"))
    let failure = try #require(reader.submitLink(second))
    await failure.value
    #expect(reader.problem == .publisher(.missing) && reader.canRetry && reader.transfer == nil)
    #expect(reader.display.reading?.revision == before.revision)
    let retry = try #require(reader.retry())
    await retry.value
    #expect(reader.display.reading?.origin == .onlineOnly && reader.display.reading?.summary.pageCount == 5)
    #expect(!reader.canRemember && !reader.canRetry && reader.problem == nil)
    #expect(reader.display.progress.status == .inactive)
    #expect(try await store.documentIDs(permit: reader.session.permit()) == [before.document])
    #expect(server.requests.count == 3)
}

@Test(arguments: [false, true]) @MainActor
func stoppingAnOpeningTransferClearsProgressAndTheGrantCannotBeReused(lock: Bool) async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = LibraryStore(root: root, scope: .protected)
    let server = try await LocalPublisher.start([.init(200, body: Data([1]), hold: true)])
    defer { server.stop() }
    let owner = WindowSession(scope: .protected, authenticator: LinkOwner())
    let reader = ReaderWindow(session: owner, client: LinkedLibrary(store: store, route: server.route))
    defer { reader.close() }
    #expect(reader.enterLink() == nil)
    try await owner.unlock()
    let draft = try #require(reader.enterLink(manualAddress))
    let work = try #require(reader.submitLink(draft))
    try await server.waitForRequest(1)
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    while reader.transfer != .receiving(bytes: 1, total: 2), ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(reader.transfer == .receiving(bytes: 1, total: 2))
    #expect(reader.openingHost == "manuals.example.com")
    if lock { owner.lock() } else { reader.cancelOpen() }
    #expect(reader.openingHost == nil && reader.transfer == nil && !reader.isOpening)
    await work.value
    #expect(reader.display.reading == nil && reader.problem == nil && !reader.canRetry)
    if lock { try await owner.unlock() }
    #expect(reader.submitLink(draft) == nil)
    let current = try #require(reader.enterLink(manualAddress))
    owner.lock()
    #expect(reader.linkDraft == nil && current.text.isEmpty && server.requests.count == 1)
}
