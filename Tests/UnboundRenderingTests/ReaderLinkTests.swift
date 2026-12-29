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

@Test(.readerFixture) @MainActor
func readerOpensOnlySubmittedAddressesAndRestoresWithoutAPageTurnOrNetwork() async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = LibraryStore(root: root, scope: .ordinary)
    let server = try await ReaderFixture.publisher([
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
    let readingStatus = try #require(fresh.link.inspect())
    await readingStatus.value
    #expect(fresh.link.item?.revision == page.revision)
    #expect(fresh.link.item?.reuse == .offline && fresh.link.host == "manuals.example.com")
    #expect(await fresh.finishWrites())
    #expect(server.requests.count == 1)
}

@Test(.readerFixture) @MainActor
func publisherFailuresKeepTheReadingAndRetryUsesTheSameApprovedRequest() async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = LibraryStore(root: root, scope: .ordinary)
    let server = try await ReaderFixture.publisher([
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
    #expect(reader.link.status == .temporary && reader.link.host == "manuals.example.com")
    #expect(reader.link.item == nil && reader.link.choices.isEmpty && reader.link.inspect() == nil)
    #expect(try await store.documentIDs(permit: reader.session.permit()) == [before.document])
    #expect(server.requests.count == 3)
}

@Test(.readerFixture, arguments: [false, true]) @MainActor
func stoppingAnOpeningTransferClearsProgressAndTheGrantCannotBeReused(lock: Bool) async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = LibraryStore(root: root, scope: .protected)
    let server = try await ReaderFixture.publisher([.init(200, body: Data([1]), hold: true)])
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

@Test(.readerFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func readerReviewsWebLocationsBeforeAnyConnectionAndRetainsPriorReading(scope: Protection) async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = LibraryStore(root: root.appending(component: "Store"), scope: scope)
    let server = try await ReaderFixture.publisher([.init(200, body: ReferenceManual.pdf(.inserted))])
    defer { server.stop() }
    let owner = WindowSession(scope: scope, authenticator: scope == .protected ? LinkOwner() : nil)
    let reader = ReaderWindow(session: owner, client: LinkedLibrary(store: store, route: server.route))
    defer { reader.close() }
    let file = root.appending(component: "Guide.webloc")
    if scope == .protected { try await owner.unlock() }
    let original = root.appending(component: "Local.pdf")
    try ReferenceManual.pdf(.original).write(to: original)
    await reader.openFile(original).value
    let reading = try #require(reader.display.reading)
    try Data("invalid".utf8).write(to: file)
    await reader.openFile(file).value
    #expect(reader.problem == .webLocation && reader.canRetry && reader.linkDraft == nil)
    #expect(reader.display.reading?.revision == reading.revision)
    let bytes = try PropertyListSerialization.data(
        fromPropertyList: ["URL": manualAddress], format: .binary, options: 0)
    try bytes.write(to: file)
    let retry = try #require(reader.retry())
    await retry.value
    let draft = try #require(reader.linkDraft)
    #expect(draft.host == "manuals.example.com")
    #expect(reader.problem == nil && !reader.isOpening && server.requests.isEmpty)
    #expect(reader.display.reading?.revision == reading.revision)
    reader.dismissLink(draft)
    #expect(reader.linkDraft == nil && reader.display.reading?.revision == reading.revision)
    let cancelled = reader.openFile(file)
    reader.cancelOpen()
    await cancelled.value
    #expect(reader.linkDraft == nil && reader.problem == nil && server.requests.isEmpty)
    if scope == .protected {
        let work = reader.openFile(file)
        owner.lock()
        await work.value
        #expect(reader.linkDraft == nil && reader.problem == nil && reader.display.reading == nil)
        try await owner.unlock()
    }
    await reader.openFile(file).value
    let accepted = try #require(reader.linkDraft)
    try accepted.choose(.manualOnly)
    let transfer = try #require(reader.submitLink(accepted))
    await transfer.value
    #expect(server.requests.count == 1 && reader.display.reading?.origin == .linked)
    #expect(reader.localItems.isEmpty)
    #expect(try Data(contentsOf: file) == bytes)
    #expect(await reader.finishWrites())
}

@Test(.readerFixture) @MainActor
func browserDropClearsItsOfferOnCancellationOrRevocation() async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = LibraryStore(root: root, scope: .protected)
    let server = try await ReaderFixture.publisher([.init(404)])
    defer { server.stop() }
    let owner = WindowSession(scope: .protected, authenticator: LinkOwner())
    let reader = ReaderWindow(session: owner, client: LinkedLibrary(store: store, route: server.route))
    defer { reader.close() }
    let url = try #require(URL(string: manualAddress))
    let source = NSItemProvider(object: url as NSURL)
    #expect(!reader.acceptFileDrop([source]))
    try await owner.unlock()
    try #require(reader.acceptFileDrop([source]))
    reader.cancelOpen()
    try await Task.sleep(for: .milliseconds(50))
    #expect(reader.linkDraft == nil && reader.problem == nil && !reader.isOpening)
    try #require(reader.acceptFileDrop([source]))
    owner.lock()
    try await owner.unlock()
    try await Task.sleep(for: .milliseconds(50))
    #expect(reader.linkDraft == nil && reader.problem == nil && !reader.isOpening)
    #expect(server.requests.isEmpty)
}

@Test @MainActor
func welcomePasteIsLimitedToOnePrivateGrant() async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = LibraryStore(root: root, scope: .protected)
    let owner = WindowSession(scope: .protected, authenticator: LinkOwner())
    let reader = ReaderWindow(session: owner, store: store)
    defer { reader.close() }
    let text = NSItemProvider(object: manualAddress as NSString)
    #expect(!reader.pasteLink([text]))
    try await owner.unlock()
    try #require(reader.pasteLink([text]))
    owner.lock()
    try await owner.unlock()
    try await Task.sleep(for: .milliseconds(50))
    #expect(reader.linkDraft == nil && reader.problem == nil && !reader.isOpening)
    try #require(reader.pasteLink([text]))
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    while reader.isOpening && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }
    let draft = try #require(reader.linkDraft)
    #expect(draft.host == "manuals.example.com")
    owner.lock()
    #expect(reader.linkDraft == nil && draft.text.isEmpty && draft.host == nil)
    #expect(!FileManager.default.fileExists(atPath: root.path))
}

@MainActor private final class TransferUpdates {
    var counts: [Int] = []

    func observe(_ reader: ReaderWindow) {
        withObservationTracking {
            _ = reader.transfer
        } onChange: { [weak self, weak reader] in
            MainActor.assumeIsolated {
                guard let self, let reader else { return }
                // Observation calls us before the next value replaces this one.
                if case .receiving(let count, _) = reader.transfer { self.counts.append(count) }
                self.observe(reader)
            }
        }
    }
}

@Test(.readerFixture) @MainActor
func readerThrottlesTransferUpdatesButIncludesTheFirstBytesAndCompletion() async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    // One percent of this response exceeds the 64 KiB maximum socket read.
    // The body need not parse as a PDF to reach the verification step.
    let server = try await ReaderFixture.publisher([
        .init(200, headers: ["Cache-Control": "no-store"], body: Data(count: 10_000_000))
    ])
    defer { server.stop() }
    let store = LibraryStore(root: root, scope: .ordinary)
    let reader = ReaderWindow(
        session: WindowSession(scope: .ordinary), client: LinkedLibrary(store: store, route: server.route))
    defer { reader.close() }
    let updates = TransferUpdates()
    updates.observe(reader)
    let draft = try #require(reader.enterLink(manualAddress))
    let work = try #require(reader.submitLink(draft))
    await work.value
    let counts = updates.counts
    #expect(counts.first == 0 && counts.last == 10_000_000)
    try #require(counts.count > 3)
    #expect((1...65_536).contains(counts[1]))
    for (prior, next) in zip(counts.dropFirst(), counts.dropFirst(2).dropLast()) {
        #expect((100_000..<165_536).contains(next - prior))
    }
    #expect(reader.transfer == nil && !reader.isOpening)
}

@Test(.readerFixture) @MainActor
func openingStatusWithdrawsPrivateTransferDetailsBeforeTheIdleAlarm() async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = LibraryStore(root: root, scope: .protected)
    let server = try await ReaderFixture.publisher([.init(200, body: Data([1]), hold: true)])
    defer { server.stop() }
    let session = WindowSession(scope: .protected, authenticator: LinkOwner())
    let reader = ReaderWindow(session: session, client: LinkedLibrary(store: store, route: server.route))
    defer { reader.close() }
    let clock = FixtureWindowClock()
    let controller = WindowProtection(session: session, clock: clock, visible: { true }, cover: {})
    let protection = try #require(controller)
    await protection.unlock()?.value
    let draft = try #require(reader.enterLink(manualAddress))
    let work = try #require(reader.submitLink(draft))
    try await server.waitForRequest(1)
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    while reader.transfer != .receiving(bytes: 1, total: 2), ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }
    clock.advance(.seconds(299), deliver: false)
    let visible = reader.openingHost != nil && reader.transfer != nil
    try #require(visible)
    clock.advance(.seconds(1), deliver: false)
    let showsHost = reader.openingHost != nil
    let showsProgress = reader.transfer != nil
    #expect(protection.state == .unlocked)
    #expect(!showsHost)
    #expect(!showsProgress)
    protection.lock()
    await work.value
    #expect(reader.display.reading == nil && reader.problem == nil && !reader.isOpening)
    #expect(server.requests.count == 1)
}
