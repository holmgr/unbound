import AppKit
import Testing
import UnboundCore
import UnboundFixtures
import UniformTypeIdentifiers

@testable import UnboundRendering

@MainActor
private func waitForDrop(_ reader: ReaderWindow) async throws {
    let deadline = ContinuousClock.now.advanced(by: .seconds(4))
    while reader.isOpening && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(!reader.isOpening)
}

@Test @MainActor
func fileDropLoadsAnOrdinaryDocumentWithoutImportingOrOverwritingIt() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: "Gauge № 2.pdf")
    let content = ReferenceManual.pdf(.original)
    try content.write(to: file)
    let reader = ReaderWindow(session: WindowSession(scope: .ordinary))
    defer { reader.close() }
    let item = NSItemProvider(object: file as NSURL)
    #expect(reader.acceptFileDrop([item]))
    #expect(reader.isOpening)
    try await waitForDrop(reader)
    #expect(reader.display.fileName == "Gauge № 2.pdf")
    #expect(reader.display.reading?.summary.pageCount == 4)
    #expect(try Data(contentsOf: file) == content)
    let previous = reader.display.reading?.revision
    #expect(!reader.acceptFileDrop([item, item]))
    #expect(reader.problem == .drop)
    #expect(!reader.canRetry)
    #expect(reader.display.reading?.revision == previous)
    reader.dismissProblem()
    #expect(!reader.acceptFileDrop([NSItemProvider(object: "sample" as NSString)]))
    #expect(reader.problem == .drop)
    #expect(reader.display.reading?.revision == previous)
}

@Test @MainActor
func fileDropRejectsUnsupportedGrantsAndIgnoresDelayedOffers() async throws {
    let file = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let item = NSItemProvider(object: file as NSURL)
    let reader = ReaderWindow(session: WindowSession(scope: .ordinary))
    #expect(reader.acceptFileDrop([item]))
    reader.cancelOpen()
    try await Task.sleep(for: .milliseconds(50))
    #expect(!reader.isOpening && reader.problem == nil)
    let bad = NSItemProvider()
    bad.registerDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier, visibility: .all) { reply in
        reply(Data("https://unbound.invalid/bad.pdf".utf8), nil)
        return nil
    }
    #expect(reader.acceptFileDrop([bad]))
    try await waitForDrop(reader)
    #expect(reader.problem == .drop && !reader.canRetry)
    #expect(reader.acceptFileDrop([item]))
    reader.close()
    #expect(!reader.isOpening && reader.problem == nil)
    #expect(!reader.acceptFileDrop([item]))
    let locked = ReaderWindow(session: WindowSession(scope: .protected))
    #expect(!locked.acceptFileDrop([item]))
    #expect(locked.problem == nil && !locked.isOpening)
}

@Test(.readerFixture) @MainActor
func browserDropCreatesOneLocalDraftAndNeverUpgradesAnOfferIntoAFileGrant() async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = LibraryStore(root: root, scope: .ordinary)
    let server = try await ReaderFixture.publisher([.init(200, body: ReferenceManual.pdf(.original))])
    defer { server.stop() }
    let reader = ReaderWindow(
        session: WindowSession(scope: .ordinary), client: LinkedLibrary(store: store, route: server.route))
    defer { reader.close() }
    let link = try #require(URL(string: "https://manuals.example.com/book?version=1"))
    let item = NSItemProvider(object: link as NSURL)
    reader.showsDropTarget = true
    try #require(reader.acceptFileDrop([item]))
    #expect(!reader.showsDropTarget && reader.isOpening)
    try await waitForDrop(reader)
    let draft = try #require(reader.linkDraft)
    #expect(draft.text == link.absoluteString && draft.host == "manuals.example.com")
    #expect(reader.problem == nil && server.requests.isEmpty)
    #expect(!reader.acceptFileDrop([item]))
    #expect(reader.linkDraft === draft && reader.problem == nil)
    try draft.choose(.manualOnly)
    let transfer = try #require(reader.submitLink(draft))
    await transfer.value
    let reading = try #require(reader.display.reading)
    #expect(reading.origin == .linked && server.requests.count == 1)
    let loopback = try #require(URL(string: "https://127.0.0.1/manual.pdf"))
    try #require(reader.acceptFileDrop([NSItemProvider(object: loopback as NSURL)]))
    try await waitForDrop(reader)
    let invalid = try #require(reader.linkDraft)
    #expect(reader.submitLink(invalid) == nil && invalid.failure == .nonpublic)
    reader.dismissLink(invalid)
    #expect(reader.display.reading?.revision == reading.revision && server.requests.count == 1)
    let forged = NSItemProvider()
    forged.registerDataRepresentation(forTypeIdentifier: UTType.url.identifier, visibility: .all) { reply in
        reply(Data("file:///must-never-be-read.pdf".utf8), nil)
        return nil
    }
    try #require(reader.acceptFileDrop([forged]))
    try await waitForDrop(reader)
    #expect(reader.problem == .drop && !reader.canRetry && reader.linkDraft == nil)
    #expect(reader.display.reading?.revision == reading.revision)
    #expect(await reader.finishWrites())
}

@Test(.readerFixture) @MainActor
func welcomePasteReviewsOneTextOrBrowserAddressWithoutConsumingTheSystemClipboard() async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = LibraryStore(root: root, scope: .ordinary)
    let server = try await ReaderFixture.publisher([.init(200, body: ReferenceManual.pdf(.original))])
    defer { server.stop() }
    let reader = ReaderWindow(
        session: WindowSession(scope: .ordinary), client: LinkedLibrary(store: store, route: server.route))
    defer { reader.close() }
    let link = try #require(URL(string: "https://manuals.example.com/book?version=1"))
    let text = NSItemProvider(object: "  \(link.absoluteString)\n" as NSString)
    let web = NSItemProvider(object: link as NSURL)
    let file = NSItemProvider(object: root.appending(component: "book.pdf") as NSURL)
    let invalid = NSItemProvider(object: "https://localhost/book" as NSString)
    let words = NSItemProvider(object: "plain clipboard text" as NSString)
    for offers in [[], [web, text], [file], [NSItemProvider()]] {
        #expect(!reader.pasteLink(offers))
        #expect(reader.problem == .paste && !reader.isOpening && reader.linkDraft == nil)
        reader.dismissProblem()
    }
    let multiple = NSItemProvider(object: "\(link.absoluteString)\r\n\(link.absoluteString)" as NSString)
    let oversized = NSItemProvider(
        object: (link.absoluteString + String(repeating: "a", count: 16_384)) as NSString)
    let misleading = NSItemProvider()
    misleading.registerDataRepresentation(forTypeIdentifier: UTType.url.identifier, visibility: .all) {
        reply in
        reply(Data("file:///must-never-be-read.pdf".utf8), nil)
        return nil
    }
    for unsupported in [words, multiple, oversized, misleading] {
        try #require(reader.pasteLink([unsupported]))
        try await waitForDrop(reader)
        #expect(reader.problem == .paste && !reader.canRetry && reader.linkDraft == nil)
    }
    try #require(reader.pasteLink([invalid]))
    try await waitForDrop(reader)
    let rejected = try #require(reader.linkDraft)
    #expect(reader.submitLink(rejected) == nil && rejected.failure == .nonpublic)
    reader.dismissLink(rejected)
    try #require(reader.pasteLink([text]))
    try await waitForDrop(reader)
    let draft = try #require(reader.linkDraft)
    #expect(draft.text == link.absoluteString && draft.host == "manuals.example.com")
    #expect(!reader.pasteLink([web]) && reader.linkDraft === draft)
    reader.dismissLink(draft)
    try #require(reader.pasteLink([web]))
    try await waitForDrop(reader)
    let address = try #require(reader.linkDraft)
    #expect(address.text == link.absoluteString && reader.problem == nil && server.requests.isEmpty)
    try address.choose(.manualOnly)
    let transfer = try #require(reader.submitLink(address))
    await transfer.value
    #expect(reader.display.reading?.origin == .linked && server.requests.count == 1)
    #expect(!reader.pasteLink([text]) && reader.problem == nil && reader.linkDraft == nil)
    #expect(await reader.finishWrites())
}

@Test @MainActor
func browserDropChecksTheOriginalTextOfAnInferredWebAddress() async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = LibraryStore(root: root, scope: .ordinary)
    let reader = ReaderWindow(session: WindowSession(scope: .ordinary), store: store)
    defer { reader.close() }
    // Some drag sources include a generated URL alongside the literal text.
    let item = NSItemProvider()
    item.registerDataRepresentation(forTypeIdentifier: UTType.utf8PlainText.identifier, visibility: .all) {
        reply in
        reply(Data("https://manuals.example.com/book\nhttps://manuals.example.com/other".utf8), nil)
        return nil
    }
    item.registerDataRepresentation(forTypeIdentifier: UTType.url.identifier, visibility: .all) { reply in
        reply(Data("https://manuals.example.com/book".utf8), nil)
        return nil
    }
    try #require(reader.acceptFileDrop([item]))
    try await waitForDrop(reader)
    #expect(reader.problem == .drop && reader.linkDraft == nil)
    #expect(reader.display.reading == nil && !reader.canRetry)
    let namedLink = NSItemProvider()
    namedLink.registerDataRepresentation(forTypeIdentifier: UTType.url.identifier, visibility: .all) {
        reply in
        reply(Data("https://manuals.example.com/book".utf8), nil)
        return nil
    }
    namedLink.registerDataRepresentation(forTypeIdentifier: UTType.utf8PlainText.identifier, visibility: .all)
    { reply in
        reply(Data("A Field Guide".utf8), nil)
        return nil
    }
    try #require(reader.acceptFileDrop([namedLink]))
    try await waitForDrop(reader)
    #expect(reader.problem == nil && reader.linkDraft?.host == "manuals.example.com")
    #expect(!FileManager.default.fileExists(atPath: root.path))
}

@Test @MainActor
func fileDropTimesOutAfterFifteenSecondsAndCancelsTheProvider() async throws {
    let reader = ReaderWindow(session: WindowSession(scope: .ordinary))
    defer { reader.close() }
    let item = NSItemProvider()
    let progress = Progress(totalUnitCount: 1)
    item.registerDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier, visibility: .all) { reply in
        progress.cancellationHandler = { reply(nil, CancellationError()) }
        return progress
    }
    let start = ContinuousClock.now
    try #require(reader.acceptFileDrop([item]))
    // Exercise the real deadline. A provider can stop replying altogether.
    while reader.isOpening && start.duration(to: .now) < .seconds(20) {
        try await Task.sleep(for: .milliseconds(50))
    }
    #expect(start.duration(to: .now) >= .seconds(15))
    #expect(!reader.isOpening && reader.problem == .drop && !reader.canRetry)
    #expect(progress.isCancelled)
    reader.dismissProblem()
    #expect(reader.canReceiveDrop && reader.display.reading == nil)
}
