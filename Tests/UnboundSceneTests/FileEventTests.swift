import AppKit
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering
import UniformTypeIdentifiers

@testable import UnboundViews

@Test @MainActor
func filePanelAcceptsWebLocationsOnlyForNewSelections() throws {
    let location = try #require(UTType(filenameExtension: "webloc"))
    #expect(location.identifier == "com.apple.web-internet-location")
    #expect(ReaderWindow.fileTypes(relinking: nil) == [.pdf, location])
    #expect(ReaderWindow.fileTypes(relinking: UUID()) == [.pdf])
}

@Test @MainActor
func externalEventsReserveEachFileForOneOrdinaryWindow() async throws {
    let events = FileEvents()
    let temp = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: temp) }
    let file = temp.appending(component: "Guide.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let other = temp.appending(component: "Second.pdf")
    try ReferenceManual.pdf(.inserted).write(to: other)
    let unsupported = try #require(URL(string: "https://unbound.invalid/unsupported"))
    var requests: [UUID] = []
    let first = ReaderWindow(session: WindowSession(scope: .ordinary))
    events.attach(first, request: nil)
    events.receive([file, unsupported, other])
    events.present { requests.append($0) }
    events.present { requests.append($0) }
    #expect(events.pending.isEmpty)
    #expect(first.isOpening)
    let token = try #require(requests.first)
    #expect(requests.count == 1)
    let locked = ReaderWindow(session: WindowSession(scope: .protected))
    events.attach(locked, request: token)
    #expect(!locked.isOpening)
    let second = ReaderWindow(session: WindowSession(scope: .ordinary))
    events.attach(second, request: token)
    #expect(second.isOpening)
    let third = ReaderWindow(session: WindowSession(scope: .ordinary))
    events.attach(third, request: token)
    #expect(!third.isOpening)
    let deadline = ContinuousClock.now.advanced(by: .seconds(4))
    while (first.display.reading == nil || second.display.reading == nil) && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(first.display.fileName == "Guide.pdf")
    #expect(second.display.fileName == "Second.pdf")
    #expect(!third.isOpening && third.display.reading == nil)
    for window in [first, second, third, locked] { window.close() }
}

@Test @MainActor
func externalEventsQueueBeforeTheFirstSceneAndAfterClosing() throws {
    let events = FileEvents()
    let file = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    events.receive([file, file])
    var requests: [UUID] = []
    events.present { requests.append($0) }
    #expect(Set(requests).count == 2)
    let empty = ReaderWindow(session: WindowSession(scope: .ordinary))
    events.attach(empty, request: nil)
    empty.close()
    events.receive([file])
    #expect(events.pending.count == 1)
    events.present { requests.append($0) }
    #expect(Set(requests).count == 3)
    #expect(!empty.isOpening)
}

@Test @MainActor
func externalEventsPreserveAnAddressWaitingForApproval() throws {
    let events = FileEvents()
    let temp = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: temp) }
    let reader = ReaderWindow(
        session: WindowSession(scope: .ordinary), store: LibraryStore(root: temp, scope: .ordinary))
    defer { reader.close() }
    events.attach(reader, request: nil)
    let draft = try #require(reader.enterLink("https://manuals.example.com/book"))
    events.receive([temp.appending(component: "book.webloc")])
    #expect(events.pending.count == 1)
    #expect(reader.linkDraft === draft && !reader.isOpening)
    #expect(draft.host == "manuals.example.com")
}

@Test(.hostedScene) @MainActor
func ordinarySceneFileDropShowsATargetInBothAppearances() async throws {
    for dark in [false, true] {
        let scene = OrdinaryScene(dark: dark, width: 480, height: 420)
        defer { scene.close() }
        scene.reader.showsDropTarget = true
        try await scene.settle { scene.view.bounds.width >= 480 }
        let prompt = try #require(scene.element("open.drop"))
        #expect(prompt.accessibilityLabel?() == "Drop a PDF or a link to a PDF")
        let instruction: Any? = prompt.accessibilityValue?()
        #expect(prompt.accessibilityRole?() == .staticText)
        #expect(instruction as? String == "Release to open the file or review the address.")
        let frame = try scene.snapshot("file-drop")
        var rim = [Int](repeating: 0, count: 4)
        var base = rim
        let scale = frame.pixelsWide / 480
        frame.getPixel(&base, atX: 8 * scale, y: frame.pixelsHigh / 2)
        frame.getPixel(&rim, atX: 17 * scale, y: frame.pixelsHigh / 2)
        #expect(zip(rim, base).contains { abs($0 - $1) > 40 })
        scene.reader.showsDropTarget = false
        try await scene.settle { scene.view.bounds.width >= 480 }
        let reset = try scene.snapshot("after-drop")
        reset.getPixel(&rim, atX: 17 * scale, y: reset.pixelsHigh / 2)
        #expect(rim == base)
    }
}
