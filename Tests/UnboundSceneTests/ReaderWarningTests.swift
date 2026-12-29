import AppKit
import PDFKit
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@Test(.hostedScene, arguments: ["the two readings", "painted scale"]) @MainActor
func returningFromAGraphicsWarningRestoresTheExactFindSelection(phrase: String) async throws {
    let scene = OrdinaryScene(dark: phrase == "painted scale", width: 580, toolbar: true)
    defer { scene.close() }
    let display = scene.reader.display
    try await display.session.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    try await display.presentCurrent()
    let finder = scene.reader.finder
    try finder.begin()
    try finder.edit(phrase)
    try await finder.search().value
    finder.dismiss()
    let source = try #require(display.reading?.anchor)
    try #require(source.page == (phrase == "painted scale" ? 2 : 1) && source.offset > 0)
    try await scene.settle { scene.child(NativeReader.self)?.selectionStart == source }
    let text = try #require(scene.child(NSTextView.self))
    try #require((text.string as NSString).substring(with: text.selectedRange()) == phrase)
    let slice = try #require(display.slice)
    let flow = try display.session.read(slice)
    let warning = try #require(flow.items.first { $0.warning == .graphics })
    let index = warning.range.location
    try #require(index < text.string.utf16.count)
    let link = try #require(text.textStorage?.attribute(.link, at: index, effectiveRange: nil))
    text.clicked(onLink: link, at: index)
    try await scene.settle { scene.child(OriginalReader.self)?.pageIndex == 2 }
    #expect(display.reading?.anchor.page == 2)
    #expect(scene.child(PDFView.self)?.currentSelection == nil)

    let picker = try #require(scene.child(NSSegmentedControl.self))
    try #require(picker.selectedSegment == 1 && picker.isEnabled(forSegment: 0))
    picker.selectedSegment = 0
    try #require(picker.sendAction(picker.action, to: picker.target))
    try await scene.settle { display.reading?.mode == .reader && !display.isExpanding }
    #expect(try display.session.perform(.read).anchor == source)
    #expect(display.reading?.anchor == source)
    #expect(display.focus?.position == source)
    #expect(display.focus?.selectionLength == phrase.utf16.count)
    try await scene.settle { scene.child(NativeReader.self)?.selectionStart == source }
    let restored = try #require(scene.child(NSTextView.self))
    try await scene.settle { scene.window.firstResponder === restored }
    #expect((restored.string as NSString).substring(with: restored.selectedRange()) == phrase)
    let line = restored.firstRect(forCharacterRange: restored.selectedRange(), actualRange: nil)
    let local = restored.convert(scene.window.convertFromScreen(line), from: nil)
    #expect(restored.visibleRect.intersects(local))
    #expect(scene.reader.problem == nil)
}

@Test(
    .hostedScene,
    arguments: [
        (ReadingMode.original, "painted scale"), (.reader, "painted scale"), (.reader, "At the harbor wall"),
    ]
) @MainActor
func selectingTextOnTheDiagramSupersedesTheWarningOnReturnAndReopen(
    savedMode: ReadingMode, phrase: String
) async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: "Guide.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let root = directory.appending(component: "library")
    let window: UUID
    let chosen: SourcePosition
    do {
        let scene = OrdinaryScene(dark: true, store: LibraryStore(root: root, scope: .ordinary))
        defer { scene.close() }
        let reader = scene.reader
        let display = reader.display
        window = reader.session.id
        await reader.openFile(file).value
        await reader.remember()?.value
        let match = try #require(try await reader.session.find("the two readings"))
        try await display.visit(match)
        try await scene.settle { scene.child(NativeReader.self)?.selectionStart == match.position }
        let origin = try #require(display.focus)
        try await display.inspectOriginal(on: 2, from: origin)
        try await scene.settle { scene.child(OriginalReader.self)?.pageIndex == 2 }
        let pdf = try #require(scene.child(PDFView.self))
        let page = try #require(pdf.document?.page(at: 2))
        let range = (try #require(page.string) as NSString).range(of: phrase)
        try #require(range.location != NSNotFound && range.location > 0)
        chosen = SourcePosition(page: 2, offset: range.location)
        let selection = try #require(page.selection(for: range))
        pdf.currentSelection = selection
        try #require(pdf.currentSelection?.string == phrase)
        try await scene.settle { display.reading?.anchor == chosen }
        #expect(try reader.session.perform(.read).anchor == chosen)
        if savedMode == .reader {
            try await display.setMode(.reader)
            try #require(display.reading?.anchor == chosen)
            try await scene.settle { scene.child(NativeReader.self)?.selectionStart == chosen }
            #expect(display.focus?.selectionLength == 0)
        }
        try #require(await reader.finishWrites())
        #expect(reader.problem == nil)
    }

    let restored = ReaderWindow(
        session: WindowSession(scope: .ordinary, id: window),
        store: LibraryStore(root: root, scope: .ordinary))
    defer { restored.close() }
    await restored.restoreWindow(window)?.value
    #expect(restored.display.reading?.mode == savedMode)
    #expect(restored.display.reading?.anchor == chosen)
    try await restored.display.setMode(.reader)
    #expect(restored.display.focus?.position == chosen && restored.display.focus?.selectionLength == 0)
    #expect(await restored.finishWrites())
}

@Test(.hostedScene, arguments: ["upward arrow", "the two"]) @MainActor
func originalFindAlignmentAndRedrawPreserveTheMatchUntilAnotherSelection(phrase: String) async throws {
    let scene = OrdinaryScene(dark: false)
    defer { scene.close() }
    let display = scene.reader.display
    try await display.session.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    try await display.presentCurrent()
    let hit = try #require(try await display.session.find("the two readings"))
    try await display.visit(hit)
    try await display.setMode(.original)
    try await scene.settle { scene.child(PDFView.self)?.currentSelection?.string == "the two readings" }
    let pdf = try #require(scene.child(PDFView.self))
    let page = try #require(pdf.document?.page(at: hit.position.page))
    try scene.reader.setDimming(true)
    try await scene.settle { scene.child(OriginalReader.self)?.isDimmed == true }
    NotificationCenter.default.post(name: .PDFViewSelectionChanged, object: pdf)
    #expect(display.reading?.anchor == hit.position)
    #expect(display.focus?.selectionLength == hit.utf16Count)
    #expect(pdf.currentSelection?.string == "the two readings")
    let next = try #require(try await display.session.find(phrase))
    let range = NSRange(location: next.position.offset, length: next.utf16Count)
    let before = pdf.documentView?.visibleRect
    pdf.currentSelection = page.selection(for: range)
    try #require(pdf.currentSelection?.string == phrase)
    try await scene.settle { display.reading?.anchor == next.position }
    try scene.reader.setDimming(false)
    try await scene.settle { scene.child(OriginalReader.self)?.isDimmed == false }
    #expect(pdf.documentView?.visibleRect == before && pdf.currentSelection?.string == phrase)
    try await display.setMode(.reader)
    try await scene.settle { scene.child(NativeReader.self)?.selectionStart == next.position }
    #expect(display.focus?.selectionLength == 0 && scene.reader.problem == nil)
}

@Test(.hostedScene) @MainActor
func lockingOriginalDiscardsTheSelectionAndItsCallbacks() async throws {
    let owner = WindowSession(scope: .protected, authenticator: SceneOwner())
    let display = ReadingPresentation(session: owner)
    let host = ShieldedHost(dark: true) {
        ReaderCanvas(
            display: display, dimOriginal: false, onOriginal: { _ in Issue.record("Unexpected warning") },
            onFailure: { Issue.record("Unexpected display failure") })
    }
    defer {
        owner.close()
        host.window.close()
    }
    let request = OpenPDF(data: ReferenceManual.pdf(.original), mode: .original)
    try await owner.unlock()
    try await owner.open(request)
    try await display.presentCurrent()
    let hit = try #require(try await owner.find("the two readings"))
    try await display.visit(hit)
    try await host.settle { host.child(PDFView.self)?.currentSelection != nil }
    let pdf = try #require(host.child(PDFView.self))
    let choice = try #require(try await owner.find("upward arrow"))
    let range = NSRange(location: choice.position.offset, length: choice.utf16Count)
    pdf.currentSelection = pdf.document?.page(at: choice.position.page)?.selection(for: range)
    try #require(display.reading?.anchor == choice.position)
    owner.lock()
    #expect(pdf.currentSelection == nil && pdf.document == nil && display.focus == nil)
    NotificationCenter.default.post(name: .PDFViewSelectionChanged, object: pdf)
    try await host.settle { host.child(PDFView.self) == nil }
    try await owner.unlock()
    let reopened = try await owner.open(request)
    try await display.presentCurrent()
    try await host.settle { host.child(PDFView.self)?.document != nil }
    NotificationCenter.default.post(name: .PDFViewSelectionChanged, object: pdf)
    #expect(host.child(PDFView.self)?.currentSelection == nil)
    #expect(display.reading?.anchor == reopened.anchor && display.focus?.selectionLength == 0)
}

@Test(.hostedScene, arguments: [false, true]) @MainActor
func scrollingOverAGraphicOrAVisibleMatchPreservesTheExactPassage(inspecting: Bool) async throws {
    let scene = OrdinaryScene(dark: inspecting, width: 1120, height: 420)
    defer { scene.close() }
    let display = scene.reader.display
    try await display.session.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    try await display.presentCurrent()
    let hit = try #require(try await display.session.find("the two readings"))
    try await display.visit(hit)
    if inspecting {
        let origin = try #require(display.focus)
        try await display.inspectOriginal(on: 2, from: origin)
    } else {
        try await display.setMode(.original)
    }
    let current = try #require(display.reading)
    try await scene.settle { scene.child(OriginalReader.self)?.pageIndex == current.page.index }
    let pdf = try #require(scene.child(PDFView.self))
    let page = try #require(pdf.document?.page(at: current.page.index))
    let surface = try #require(pdf.documentView)
    let scroll = try #require(surface.enclosingScrollView)
    if inspecting {
        // Center the synthetic harbor gauge between the paragraph and caption.
        let point = surface.convert(pdf.convert(CGPoint(x: 210, y: 440), from: page), from: pdf)
        let visible = surface.visibleRect
        surface.scroll(NSPoint(x: visible.minX, y: point.y - visible.height / 2))
    }
    let before = pdf.convert(pdf.visibleRect, to: page)
    // Reproduce the clip change and live-scroll notification without desktop input.
    let visible = surface.visibleRect
    surface.scroll(NSPoint(x: visible.minX, y: visible.minY + (surface.isFlipped ? 8 : -8)))
    NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: scroll)
    let after = pdf.convert(pdf.visibleRect, to: page)
    try #require(after.maxY < before.maxY)
    if inspecting {
        let lines = current.page.blocks.flatMap(\.fragments)
        #expect(!lines.contains { after.intersects($0.bounds) } && pdf.currentSelection == nil)
    } else {
        let selection = try #require(pdf.currentSelection)
        #expect(after.contains(selection.bounds(for: page)) && selection.string == "the two readings")
    }
    await Task.yield()
    #expect(display.reading?.anchor == current.anchor)
    try await display.setMode(.reader)
    try await scene.settle { scene.child(NativeReader.self)?.selectionStart == hit.position }
    #expect(display.focus?.selectionLength == hit.utf16Count && scene.reader.problem == nil)
}
