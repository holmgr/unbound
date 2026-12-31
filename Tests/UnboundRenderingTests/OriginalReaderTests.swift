import AppKit
import PDFKit
import Testing

@testable import UnboundCore
@testable import UnboundFixtures
@testable import UnboundRendering

@Test(arguments: [false, true], [false, true]) @MainActor
func overlappingOriginalPageAndSelectionKeepTheMostPreciseMappedPosition(
    turnFirst: Bool, omittedHeader: Bool
) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    try await display.presentCurrent()
    let match = try #require(try await owner.find("the two readings"))
    try await display.visit(match)
    try await display.inspectOriginal(on: 2, from: #require(display.focus))
    let diagram = try #require(display.focus)
    let notebook = try #require(try await owner.find("station log"))
    let page = SourcePosition(page: 3, offset: 0)
    try #require(notebook.position.page == page.page && notebook.position.offset > 0)
    let choice = omittedHeader ? page : notebook.position
    func turn() {
        display.observeOriginalPage(page, from: diagram) { Issue.record("Unexpected page failure") }
    }
    var accepted: [SourcePosition] = []
    func select() throws {
        try display.selectInOriginal(choice, from: diagram) { accepted.append($0.position) }
    }

    let gate = ExtractionGate()
    defer { gate.release() }
    gate.close()
    if turnFirst { turn() } else { try select() }
    // Let the first task reach the closed extraction queue before the other notification.
    try await Task {
        if turnFirst { try select() } else { turn() }
    }.value
    try #require(display.hasPendingOriginalPosition && display.reading?.anchor == diagram.position)
    gate.release()
    try await display.setMode(.reader)
    #expect(accepted == (omittedHeader ? [] : [notebook.position]))
    #expect(try owner.perform(.read).anchor == choice)
    #expect(display.reading?.anchor == choice && display.focus?.selectionLength == 0)
    #expect(!display.hasPendingOriginalPosition)
}

@Test @MainActor
func aLaterCenterSupersedesThePageBehindARejectedOriginalSelection() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original), mode: .original))
    try await display.presentCurrent()
    let first = try #require(display.focus)
    let diagram = SourcePosition(page: 2, offset: 0)
    let notebook = SourcePosition(page: 3, offset: 0)
    display.observeOriginalPage(diagram, from: first) { Issue.record("Unexpected page failure") }
    try display.selectInOriginal(notebook, from: first) { _ in
        Issue.record("The omitted header became a selection.")
    }

    // Let the header mapping fail and hold its fallback extraction. The user
    // now centers the notebook itself, replacing the earlier diagram turn.
    let gate = ExtractionGate()
    defer { gate.release() }
    await withCheckedContinuation { ready in
        DispatchQueue.main.async {
            SourcePDF.workQueue.async {
                gate.close()
                DispatchQueue.main.async { ready.resume() }
            }
        }
    }
    try #require(display.hasPendingOriginalPosition && display.reading?.anchor == first.position)
    display.observeOriginalPage(notebook, from: first) { Issue.record("Unexpected page failure") }
    gate.release()
    try await display.setMode(.reader)
    #expect(try owner.perform(.read).anchor == notebook)
    #expect(display.reading?.anchor == notebook && display.focus?.selectionLength == 0)
}

@Test(arguments: ["painted scale", "At the harbor wall", "station log"]) @MainActor
func selectingInOriginalSupersedesAWarningReturnDuringExtraction(phrase: String) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    try await display.presentCurrent()
    let match = try #require(try await owner.find("the two readings"))
    try await display.visit(match)
    try await display.inspectOriginal(on: 2, from: #require(display.focus))
    let diagram = try #require(display.focus)
    let choice = try #require(try await owner.find(phrase)).position
    try #require(match.position.page != choice.page)

    // The selection can run on the main actor only after setMode suspends.
    let gate = ExtractionGate()
    var selected: ReadingFocus?
    gate.close()
    let selection = Task {
        defer { gate.release() }
        try display.selectInOriginal(choice, from: diagram) { selected = $0 }
        if choice.page == diagram.position.page { #expect(selected?.position == choice) }
    }
    do {
        try await display.setMode(.reader)
        Issue.record("The superseded warning return completed.")
    } catch ReadingError.stale {}
    try await selection.value
    // A queued observation must wait for the other page's mapping, then
    // reject the old focus without scrolling back to the diagram.
    await #expect(throws: ReadingError.stale) { try await display.follow(diagram.position, from: diagram) }
    let current = try owner.perform(.read)
    #expect(current.anchor == choice && current.mode == .original)
    #expect(display.reading?.anchor == choice && display.focus?.id == selected?.id)
    #expect(selected?.position == choice && selected?.selectionLength == 0)
    try await display.setMode(.reader)
    #expect(display.reading?.anchor == choice && display.focus?.selectionLength == 0)
}

@Test(arguments: [false, true]) @MainActor
func aLatePageChangeDuringAWarningReturnKeepsTheNewPage(mappingSelection: Bool) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    try await display.presentCurrent()
    let match = try #require(try await owner.find("the two readings"))
    try await display.visit(match)
    try await display.inspectOriginal(on: 2, from: #require(display.focus))
    let diagram = try #require(display.focus)
    let notebook = try #require(try await owner.find("station log"))
    let page = SourcePosition(page: 0, offset: 0)
    let gate = ExtractionGate()
    defer { gate.release() }
    gate.close()
    if mappingSelection {
        try display.selectInOriginal(notebook.position, from: diagram) { _ in
            Issue.record("The superseded selection was applied.")
        }
    }
    // Let the page notification arrive only once the mode switch suspends.
    let turn = Task {
        defer { gate.release() }
        display.observeOriginalPage(page, from: diagram) { Issue.record("Unexpected page failure") }
    }
    do {
        try await display.setMode(.reader)
    } catch ReadingError.stale {
        Issue.record("The page change prevented the return to Reader.")
        return
    }
    await turn.value
    let current = try owner.perform(.read)
    #expect(current.mode == .reader && current.anchor == page)
    #expect(display.reading?.anchor == page && display.focus?.selectionLength == 0)
}

@Test @MainActor
func anOriginalSelectionDoesNotConsumeADelayedCenterChange() async throws {
    _ = NSApplication.shared
    let owner = WindowSession(scope: .ordinary)
    let opened = try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original), mode: .original))
    let diagram = try await owner.showPage(2)
    let reader = OriginalReader(frame: NSRect(x: 0, y: 0, width: 820, height: 610), owner: owner)
    let window = NSWindow(
        contentRect: reader.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = reader
    defer {
        owner.close()
        window.close()
    }
    try reader.display(opened.revision, at: diagram.anchor, scheme: .light)
    try #require(reader.pageIndex == 2)
    let page = try #require(reader.pdf.document?.page(at: 3))
    let header = (try #require(page.string) as NSString).range(of: "THE HARBOR SERIES")
    try #require(header.location == 0)
    // The center has moved, but the page callback is delivered only after selection.
    reader.pdf.go(to: page)
    try #require(reader.pageIndex == 3)
    var centers: [SourcePosition] = []
    var selections: [SourcePosition] = []
    reader.onPosition = { centers.append($0) }
    reader.onSelection = { selections.append($0) }
    reader.pdf.currentSelection = page.selection(for: header)
    NotificationCenter.default.post(name: .PDFViewPageChanged, object: reader.pdf)
    NotificationCenter.default.post(name: .PDFViewSelectionChanged, object: reader.pdf)
    let start = SourcePosition(page: 3, offset: 0)
    #expect(centers == [start])
    #expect(selections == [start])
}

@Test @MainActor
func originalReportsNewMappedSelectionsButIgnoresProgrammaticAlignmentAndRedraw() async throws {
    _ = NSApplication.shared
    let owner = WindowSession(scope: .ordinary)
    let request = OpenPDF(data: ReferenceManual.pdf(.original), mode: .original)
    try await owner.open(request)
    let match = try #require(try await owner.find("the two readings"))
    let current = try await owner.visit(match)
    let reader = OriginalReader(frame: NSRect(x: 0, y: 0, width: 820, height: 610), owner: owner)
    let window = NSWindow(
        contentRect: reader.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = reader
    defer {
        owner.close()
        window.close()
    }
    var positions: [SourcePosition] = []
    reader.onPosition = { positions.append($0) }
    reader.onSelection = { positions.append($0) }
    for scheme in [Scheme.light, .dark] {
        try reader.display(
            current.revision, at: match.position, scheme: scheme, selecting: match.utf16Count)
        reader.layoutSubtreeIfNeeded()
        reader.displayIfNeeded()
        #expect(reader.pdf.currentSelection?.string == "the two readings")
        NotificationCenter.default.post(name: .PDFViewSelectionChanged, object: reader.pdf)
        #expect(positions.isEmpty)
    }
    let page = try #require(reader.pdf.document?.page(at: match.position.page))
    reader.pdf.clearSelection()
    // The repeated running header isn't present in the Reader flow.
    reader.pdf.currentSelection = page.selection(for: NSRange(location: 0, length: 3))
    reader.pdf.clearSelection()
    let destination = try #require(try await owner.find("upward arrow"))
    let range = NSRange(location: destination.position.offset, length: destination.utf16Count)
    reader.isHidden = true
    reader.pdf.currentSelection = page.selection(for: range)
    reader.pdf.clearSelection()
    reader.isHidden = false
    #expect(positions.isEmpty)
    reader.pdf.currentSelection = page.selection(for: range)
    #expect(reader.pdf.currentSelection?.string == "upward arrow")
    NotificationCenter.default.post(name: .PDFViewSelectionChanged, object: reader.pdf)
    #expect(positions == [destination.position])
    reader.pdf.clearSelection()
    reader.pdf.currentSelection = page.selection(for: range)
    #expect(positions == [destination.position, destination.position])
    reader.pdf.currentSelection = page.selection(for: NSRange(location: 0, length: 3))
    reader.pdf.currentSelection = page.selection(for: range)
    #expect(positions == [destination.position, destination.position, destination.position])
}

@Test @MainActor
func originalNeverPublishesTextPositionsForACopyRestrictedPage() async throws {
    _ = NSApplication.shared
    let source = try #require(PDFDocument(data: ReferenceManual.pdf(.original)))
    let limited = try #require(
        source.dataRepresentation(options: [
            PDFDocumentWriteOption.ownerPasswordOption: UUID().uuidString,
            PDFDocumentWriteOption.userPasswordOption: "",
            PDFDocumentWriteOption.accessPermissionsOption: NSNumber(value: 0),
        ]))
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let current = try await owner.open(OpenPDF(data: limited))
    try #require(!current.summary.allowsCopy && current.mode == .original)
    let reader = OriginalReader(frame: NSRect(x: 0, y: 0, width: 820, height: 610), owner: owner)
    var positions: [SourcePosition] = []
    reader.onPosition = { positions.append($0) }
    reader.onSelection = { positions.append($0) }
    try reader.display(current.revision, at: current.anchor, scheme: .dark)
    #expect(throws: ReadingError.invalidPosition) {
        try reader.display(current.revision, at: current.anchor, scheme: .dark, selecting: 1)
    }
    NotificationCenter.default.post(name: .PDFViewSelectionChanged, object: reader.pdf)
    #expect(positions.isEmpty && reader.pdf.currentSelection == nil)
}

@Test @MainActor
func originalUsesTheAuthorizedSnapshotAndDropsItsDocumentAndSelection() async throws {
    _ = NSApplication.shared
    let owner = WindowSession(scope: .ordinary)
    let request = OpenPDF(data: ReferenceManual.pdf(.original))
    let reading = try await owner.open(request)
    let reader = OriginalReader(frame: NSRect(x: 0, y: 0, width: 850, height: 680), owner: owner)
    let window = NSWindow(
        contentRect: reader.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = reader
    defer { window.close() }
    let gauge = SourcePosition(page: 2, offset: 0)
    #expect(throws: ReadingError.stale) { try reader.display(UUID(), at: gauge, scheme: .light) }
    try reader.display(reading.revision, at: gauge, scheme: .dark)
    #expect(reader.isAccessibilityElement())
    #expect(reader.accessibilityRole() == .group)
    #expect(reader.accessibilityIdentifier() == "original.pages")
    #expect(reader.accessibilityLabel() == String(localized: "Original PDF"))
    #expect(reader.accessibilityChildren()?.isEmpty == false)
    #expect(!reader.pdf.acceptsDraggedFiles)
    #expect(
        reader.pdf.delegate?.responds(to: #selector(PDFViewDelegate.pdfViewOpenPDF(_:forRemoteGoToAction:)))
            == true)
    #expect(
        reader.pdf.delegate?.responds(to: #selector(PDFViewDelegate.pdfViewWillClick(onLink:with:))) == true)
    #expect(reader.pageIndex == 2)
    let displayed = try #require(reader.pdf.document)
    #expect(displayed.pageCount == 4)
    let first = try #require(displayed.page(at: 0))
    reader.pdf.perform(PDFActionGoTo(destination: PDFDestination(page: first, at: .zero)))
    #expect(reader.pageIndex == 2)
    reader.isDimmed = true
    let passage = SourcePosition(page: 1, offset: 322)
    try reader.display(reading.revision, at: passage, scheme: .light)
    #expect(reader.pdf.document === displayed)
    #expect(reader.pageIndex == 1)
    reader.pdf.currentSelection = displayed.page(at: 1)?.selection(for: NSRange(location: 322, length: 42))
    #expect(reader.pdf.currentSelection?.string == "Compare the two readings before you leave.")
    for badLength in [-1, Int.max] {
        #expect(throws: ReadingError.invalidPosition) {
            try reader.display(reading.revision, at: passage, scheme: .dark, selecting: badLength)
        }
        #expect(reader.pdf.currentSelection?.string == "Compare the two readings before you leave.")
    }
    #expect(try owner.originalBytes(for: reading.revision) == request.data)
    #expect(throws: ReadingError.invalidPosition) {
        try reader.display(reading.revision, at: SourcePosition(page: 9, offset: 0), scheme: .light)
    }
    #expect(reader.pageIndex == 1)
    owner.close()
    #expect(!reader.isAccessibilityElement())
    #expect(reader.pdf.document == nil)
    #expect(reader.pdf.currentSelection == nil)
    #expect(reader.pageIndex == nil)
    #expect(throws: ReadingError.closed) { try reader.display(reading.revision, at: gauge, scheme: .dark) }
}

@Test @MainActor
func restoringTheReaderAnchorDoesNotEnableIndependentPDFKitHistory() async throws {
    _ = NSApplication.shared
    let owner = WindowSession(scope: .ordinary)
    let reading = try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    let reader = OriginalReader(frame: NSRect(x: 0, y: 0, width: 820, height: 610), owner: owner)
    let window = NSWindow(
        contentRect: reader.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = reader
    defer {
        owner.close()
        window.close()
    }
    for (index, offset) in [(0, 0), (3, 0), (1, 322), (0, 0)] {
        let anchor = SourcePosition(page: index, offset: offset)
        try reader.display(reading.revision, at: anchor, scheme: .dark)
        #expect(reader.pageIndex == index)
        #expect(!reader.pdf.canGoBack)
        #expect(!reader.pdf.canGoForward)
        reader.pdf.goBack(nil)
        #expect(reader.pageIndex == index)
        reader.pdf.goForward(nil)
        #expect(reader.pageIndex == index)
        if offset > 0 {
            let page = try #require(reader.pdf.document?.page(at: index))
            let selection = try #require(page.selection(for: NSRange(location: offset, length: 42)))
            let rect = reader.pdf.convert(selection.bounds(for: page), from: page)
            #expect(reader.pdf.visibleRect.contains(rect))
            #expect(rect.midY > reader.pdf.bounds.midY)
        }
    }
}

@Test(arguments: [0, 2]) @MainActor
func scrollingToTheDiagramActuallyPaintsTheExpectedPage(index: Int) async throws {
    _ = NSApplication.shared
    let owner = WindowSession(scope: .ordinary)
    var diagram = ProofPage()
    diagram.content = "q 0.18 0.36 0.62 rg 72 310 420 125 re f Q\n"
    var pages = Array(repeating: ProofPage(), count: 3)
    pages[index] = diagram
    let reading = try await owner.open(OpenPDF(data: SyntheticPDF.render(pages)))
    let reader = OriginalReader(frame: NSRect(x: 0, y: 0, width: 820, height: 740), owner: owner)
    let window = NSWindow(
        contentRect: reader.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = reader
    defer {
        owner.close()
        window.close()
    }
    let position = SourcePosition(page: index, offset: 0)
    try reader.display(reading.revision, at: position, scheme: .dark)
    #expect(reader.pageIndex == position.page)
    reader.layoutSubtreeIfNeeded()
    reader.displayIfNeeded()
    let rep = try #require(reader.bitmapImageRepForCachingDisplay(in: reader.bounds))
    let context = try #require(NSGraphicsContext(bitmapImageRep: rep))
    // On virtual Macs, cacheDisplay leaves out the page content that PDFView draws.
    let drawing = try #require(NSPDFImageRep(data: reader.dataWithPDF(inside: reader.bounds)))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    let drawn = drawing.draw(in: reader.bounds)
    NSGraphicsContext.restoreGraphicsState()
    #expect(drawn)
    #expect(reader.pageIndex == position.page)
    var pixel = [Int](repeating: 255, count: 4)
    rep.getPixel(&pixel, atX: rep.pixelsWide / 4, y: rep.pixelsHigh * 7 / 10)
    #expect(pixel[2] > pixel[0] + 60)
    #expect(pixel[2] > pixel[1] + 30)
}

@Test @MainActor
func originalKeepsTheChosenPageAtTheCenterWhenTheWindowSpansSeveralPages() async throws {
    _ = NSApplication.shared
    let owner = WindowSession(scope: .ordinary)
    let opened = try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    let frame = NSRect(x: 0, y: 0, width: 480, height: 1180)
    let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
    let reader = OriginalReader(frame: frame, owner: owner)
    window.isReleasedWhenClosed = false
    window.contentView = reader
    defer {
        owner.close()
        window.close()
    }
    for position in [
        SourcePosition(page: 1, offset: 322), SourcePosition(page: 2, offset: 0),
        SourcePosition(page: 0, offset: 0), SourcePosition(page: 3, offset: 0),
    ] {
        try reader.display(opened.revision, at: position, scheme: .dark)
        reader.layoutSubtreeIfNeeded()
        #expect(reader.pageIndex == position.page)
        let page = try #require(reader.pdf.document?.page(at: position.page))
        let selection = try #require(page.selection(for: NSRange(location: position.offset, length: 1)))
        let line = reader.pdf.convert(selection.bounds(for: page), from: page)
        #expect(reader.pdf.visibleRect.contains(line))
    }
}

@Test @MainActor
func originalZoomKeepsAFindMatchAtCharacterZeroVisible() async throws {
    _ = NSApplication.shared
    var cover = ProofPage()
    cover.line("Harbor lights", y: 200)
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    try await owner.open(OpenPDF(data: SyntheticPDF.render([ProofPage(), cover]), mode: .original))
    try await display.presentCurrent()
    let hit = try #require(try await owner.find("Harbor"))
    try #require(hit.position.page == 1 && hit.position.offset == 0)
    try await display.visit(hit)
    let frame = NSRect(x: 0, y: 0, width: 480, height: 420)
    let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
    let reader = OriginalReader(frame: frame, owner: owner)
    window.isReleasedWhenClosed = false
    window.contentView = reader
    defer { window.close() }
    func showFocus() throws {
        let current = try #require(display.reading)
        let focus = try #require(display.focus)
        try reader.display(
            current.revision, at: focus.position, scheme: .light, selecting: focus.originalSelectionLength)
    }
    try showFocus()
    let page = try #require(reader.pdf.document?.page(at: 1))
    let match = try #require(reader.pdf.currentSelection)
    func matchIsVisible() -> Bool {
        reader.pdf.visibleRect.intersects(reader.pdf.convert(match.bounds(for: page), from: page))
    }
    #expect(matchIsVisible())
    reader.restoreScale(2.5)
    await withCheckedContinuation { ready in DispatchQueue.main.async { ready.resume() } }
    #expect(matchIsVisible())
    try await display.navigate(.back)
    try showFocus()
    try await display.navigate(.forward)
    try showFocus()
    #expect(matchIsVisible())
    try await display.go(to: 1)
    try showFocus()
    #expect(!matchIsVisible())
    // Both destinations use the same PDF offset. Back must restore the
    // visible line, and Forward must restore the top of the page.
    try await display.navigate(.back)
    try showFocus()
    #expect(display.reading?.anchor == hit.position && matchIsVisible())
    try await display.navigate(.forward)
    try showFocus()
    #expect(!matchIsVisible())
    try await display.go(to: 0)
    try await display.navigate(.back)
    try #require(display.canNavigate(.forward))
    try await display.visit(hit)
    #expect(!display.canNavigate(.forward))
    try await display.navigate(.back)
    try showFocus()
    #expect(display.reading?.anchor == hit.position && !matchIsVisible())
}

@Test @MainActor
func originalScaleChangesKeepThePassageUntilTheNextPageTurn() async throws {
    _ = NSApplication.shared
    let owner = WindowSession(scope: .ordinary)
    try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original), mode: .original))
    let hit = try #require(try await owner.find("the two readings"))
    let current = try await owner.visit(hit)
    let frame = NSRect(x: 0, y: 0, width: 480, height: 1180)
    let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
    let reader = OriginalReader(frame: frame, owner: owner)
    window.isReleasedWhenClosed = false
    window.contentView = reader
    defer {
        owner.close()
        window.close()
    }
    try reader.display(current.revision, at: hit.position, scheme: .dark, selecting: hit.utf16Count)
    var reports: [SourcePosition] = []
    reader.onPosition = { reports.append($0) }
    reader.pdf.autoScales = false
    for factor in [0.35, 2.5, 1.0] {
        reader.pdf.scaleFactor = factor
        reader.layoutSubtreeIfNeeded()
        await withCheckedContinuation { ready in DispatchQueue.main.async { ready.resume() } }
        NotificationCenter.default.post(name: .PDFViewPageChanged, object: reader.pdf)
        #expect(reports.isEmpty)
        #expect(reader.pageIndex == hit.position.page)
        let page = try #require(reader.pdf.document?.page(at: hit.position.page))
        let selection = try #require(reader.pdf.currentSelection)
        #expect(
            reader.pdf.visibleRect.intersects(reader.pdf.convert(selection.bounds(for: page), from: page)))
    }
    let next = try #require(reader.pdf.document?.page(at: 2))
    // A panel can change the height in the same event as a real page turn.
    window.setContentSize(NSSize(width: 480, height: 420))
    reader.pdf.go(to: next)
    NotificationCenter.default.post(name: .PDFViewPageChanged, object: reader.pdf)
    #expect(reports.last?.page == 2)
}
