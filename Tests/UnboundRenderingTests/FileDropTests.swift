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
