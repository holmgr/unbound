import AppKit
import PDFKit
import Testing
import UnboundFixtures
import UnboundRendering

@testable import UnboundCore
@testable import UnboundViews

@MainActor private final class BookmarkScene {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let root: URL
    let store: LibraryStore
    let scene: OrdinaryScene
    var reader: ReaderWindow { scene.reader }

    init(dark: Bool, increased: Bool = false) async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        root = directory.appending(component: "library")
        store = LibraryStore(root: root, scope: .ordinary)
        scene = OrdinaryScene(dark: dark, width: 480, height: 420, store: store, increased: increased)
        let file = directory.appending(component: "Gauge.pdf")
        try ReferenceManual.pdf(.original).write(to: file)
        try await scene.settle { self.scene.element("welcome.open") != nil }
        await reader.openFile(file).value
        try await scene.settle { self.scene.child(NativeReader.self)?.selectionStart != nil }
        try await reader.display.go(to: 1)
        try await scene.settle { self.scene.child(NativeReader.self)?.selectionStart?.page == 1 }
    }

    func close() {
        scene.close()
        try? FileManager.default.removeItem(at: directory)
    }
}

@MainActor private func press(_ id: String, in scene: OrdinaryScene) throws {
    let identifier = "bookmarks." + id
    let action = try #require(
        scene.element(identifier) ?? scene.listRow(identifier, whenOpen: "bookmarks.done"))
    let frame = try #require(action.accessibilityFrame?())
    let bounds = scene.window.convertToScreen(scene.view.convert(scene.view.bounds, to: nil))
    #expect(!frame.isEmpty && bounds.contains(frame))
    try #require(action.accessibilityPerformPress?() == true)
}

@Test(.hostedScene, arguments: [false, true], [false, true]) @MainActor
func ordinarySceneBookmarksRequireConsentAndSupportVisitAndRemoval(dark: Bool, increased: Bool) async throws {
    let fixture = try await BookmarkScene(dark: dark, increased: increased)
    defer { fixture.close() }
    let scene = fixture.scene
    let reader = fixture.reader
    let initial = try #require(reader.display.reading?.anchor)
    let canvas = try #require(scene.child(NativeReader.self))
    await reader.addBookmark()?.value
    try await scene.settle { scene.element("bookmarks.remember") != nil }
    #expect(canvas.isHiddenOrHasHiddenAncestor && !reader.canAddBookmark && !reader.canShowBookmarks)
    if !increased { try scene.snapshot("bookmarks-consent") }
    try press("done", in: scene)
    try await scene.settle { reader.bookmarks.id == nil && !canvas.isHiddenOrHasHiddenAncestor }
    #expect(reader.rememberedDocument == nil)
    await reader.addBookmark()?.value
    try await scene.settle { scene.element("bookmarks.remember") != nil }
    try press("remember", in: scene)
    try await scene.settle { scene.listRow("bookmarks.visit.0", whenOpen: "bookmarks.done") != nil }
    #expect(reader.bookmarks.entries.first?.position == initial)
    let row = try #require(scene.listRow("bookmarks.visit.0", whenOpen: "bookmarks.done"))
    #expect(row.accessibilityLabel?()?.contains("Page 2") == true)
    #expect(row.accessibilityLabel?()?.contains("Compare the two readings") == false)
    try scene.snapshot(increased ? "bookmarks-increased" : "bookmarks")
    try press("done", in: scene)
    try await scene.settle { reader.bookmarks.id == nil && !canvas.isHiddenOrHasHiddenAncestor }
    try await reader.display.go(to: 0)
    await reader.showBookmarks()?.value
    try await scene.settle { scene.listRow("bookmarks.visit.0", whenOpen: "bookmarks.done") != nil }
    try press("visit.0", in: scene)
    try await scene.settle { reader.bookmarks.id == nil && reader.display.reading?.anchor == initial }
    await reader.showBookmarks()?.value
    try await scene.settle { scene.listRow("bookmarks.remove.0", whenOpen: "bookmarks.done") != nil }
    try press("remove.0", in: scene)
    try await scene.settle { scene.element("bookmarks.confirm") != nil }
    if !increased { try scene.snapshot("bookmarks-confirm") }
    try press("cancel", in: scene)
    try await scene.settle { scene.listRow("bookmarks.remove.0", whenOpen: "bookmarks.done") != nil }
    try press("remove.0", in: scene)
    try await scene.settle { scene.element("bookmarks.confirm") != nil }
    try press("confirm", in: scene)
    try await scene.settle { scene.element("bookmarks.empty") != nil }
    #expect(try await reader.session.bookmarks(in: fixture.store).isEmpty)
    if !increased { try scene.snapshot("bookmarks-empty") }
    try press("add", in: scene)
    try await scene.settle { scene.listRow("bookmarks.visit.0", whenOpen: "bookmarks.done") != nil }
    #expect(reader.bookmarks.entries.count == 1)
}

@Test(.hostedScene, arguments: [false, true]) @MainActor
func ordinarySceneBookmarksShowFailedQuickAddsUntilRetryOrDiscard(discard: Bool) async throws {
    let fixture = try await BookmarkScene(dark: discard)
    defer { fixture.close() }
    let scene = fixture.scene
    let reader = fixture.reader
    await reader.remember()?.value
    let aside = fixture.directory.appending(component: "aside")
    try FileManager.default.moveItem(at: fixture.root, to: aside)
    try Data([1]).write(to: fixture.root)
    await reader.addBookmark()?.value
    try await scene.settle { scene.element("bookmarks.retry") != nil }
    #expect(reader.hasPendingWrites && !reader.canAddBookmark)
    #expect(scene.element("bookmarks.done") == nil)
    try scene.snapshot("bookmarks-failure")
    try FileManager.default.removeItem(at: fixture.root)
    try FileManager.default.moveItem(at: aside, to: fixture.root)
    if discard {
        try press("discard", in: scene)
        try await scene.settle { reader.bookmarks.id == nil }
        #expect(try await reader.session.bookmarks(in: fixture.store).isEmpty)
    } else {
        try press("retry", in: scene)
        try await scene.settle { scene.listRow("bookmarks.visit.0", whenOpen: "bookmarks.done") != nil }
        #expect(try await reader.session.bookmarks(in: fixture.store).count == 1)
    }
    #expect(!reader.hasPendingWrites)
}

@Test(.hostedScene, arguments: [false, true], [false, true]) @MainActor
func ordinarySceneBookmarksAskBeforeChoosingAnUnresolvedPassage(duplicate: Bool, dark: Bool) async throws {
    let fixture = try await PublisherScene(
        dark: dark,
        replies: [
            .init(200, headers: ["ETag": "\"a\""], body: ReferenceManual.pdf(.original)),
            .init(
                200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(duplicate ? .duplicated : .deleted)
            ),
        ])
    defer { fixture.close() }
    let scene = fixture.scene
    let reader = fixture.reader
    try await fixture.open()
    try await reader.display.go(to: 1)
    try await scene.settle { scene.child(NativeReader.self)?.selectionStart?.page == 1 }
    let focus = try #require(reader.display.focus)
    let point = SourcePosition(page: 1, offset: 334)
    try await reader.display.follow(point, from: focus)
    await reader.addBookmark()?.value
    try await reader.display.go(to: 0)
    await reader.link.check()?.value
    try await scene.settle { reader.canViewUpdate }
    let update = try #require(reader.versions.update)
    await reader.acceptUpdate(update)?.value
    try await scene.settle { reader.display.reading?.revision == update.id }
    let before = try #require(reader.display.reading?.anchor)
    await reader.showBookmarks()?.value
    try await scene.settle { scene.listRow("bookmarks.visit.0", whenOpen: "bookmarks.done") != nil }
    #expect(reader.bookmarks.entries.first?.isCurrentVersion == false)
    try press("remove.0", in: scene)
    try await scene.settle { scene.element("bookmarks.confirm") != nil }
    let old: String? = scene.element("bookmarks.target")?.accessibilityValue?()
    #expect(old?.contains("Other version") == true && old?.contains("Position 335") == true)
    try press("cancel", in: scene)
    try await scene.settle { scene.listRow("bookmarks.visit.0", whenOpen: "bookmarks.done") != nil }
    try press("visit.0", in: scene)
    try await scene.settle { scene.element("bookmarks.choice") != nil }
    #expect(reader.display.reading?.anchor == before)
    let message = try #require(scene.documentValue("bookmarks.explanation"))
    if duplicate {
        #expect(message.contains("possible matches"))
    } else {
        #expect(message.contains("couldn’t match") && message.contains("cancel to keep your place"))
    }
    try scene.snapshot(duplicate ? "bookmarks-choice" : "bookmarks-unmatched")
    let target = try #require(scene.element(duplicate ? "change.match.1" : "change.beginning"))
    try #require(target.accessibilityPerformPress?() == true)
    try await scene.settle { reader.bookmarks.id == nil }
    #expect(reader.display.reading?.anchor.page == (duplicate ? 2 : 0))
    let entries = try await reader.session.bookmarks(in: fixture.store)
    #expect(entries.first?.position == point && fixture.server.requests.count == 2)
}

@Test(.hostedScene, arguments: [false, true]) @MainActor
func ordinarySceneBookmarksResumeABlockedOpenAfterResolvingTheFailedEdit(discard: Bool) async throws {
    let fixture = try await BookmarkScene(dark: false)
    defer { fixture.close() }
    let scene = fixture.scene
    let reader = fixture.reader
    await reader.remember()?.value
    let original = try #require(reader.rememberedDocument)
    let other = fixture.directory.appending(component: "North.pdf")
    try ReferenceManual.pdf(.inserted).write(to: other)
    let aside = fixture.directory.appending(component: "aside")
    try FileManager.default.moveItem(at: fixture.root, to: aside)
    try Data([1]).write(to: fixture.root)
    await reader.addBookmark()?.value
    await reader.openFile(other).value
    try await scene.settle { scene.element("bookmarks.retry") != nil }
    #expect(reader.problem == .bookmark && reader.canRetry)
    try FileManager.default.removeItem(at: fixture.root)
    try FileManager.default.moveItem(at: aside, to: fixture.root)
    try press(discard ? "discard" : "retry", in: scene)
    try await scene.settle { reader.display.fileName == "North.pdf" && !reader.isOpening }
    #expect(reader.problem == nil && !reader.canRetry && !reader.hasPendingWrites)
    await reader.reopenLocal(original).value
    #expect(try await reader.session.bookmarks(in: fixture.store).count == (discard ? 0 : 1))
}

@Test(.hostedScene, arguments: [false, true]) @MainActor
func ordinarySceneBookmarksStopPromisingAnOpenWhenTheDestinationIsForgotten(dark: Bool) async throws {
    let fixture = try await BookmarkScene(dark: dark)
    defer { fixture.close() }
    let scene = fixture.scene
    let reader = fixture.reader
    await reader.remember()?.value
    let original = try #require(reader.rememberedDocument)
    let other = fixture.directory.appending(component: "North.pdf")
    try ReferenceManual.pdf(.inserted).write(to: other)
    let peer = WindowSession(scope: .ordinary)
    defer { peer.close() }
    let files = LocalFiles()
    try await peer.openFile(other, using: files)
    let target = try await peer.rememberLocal(in: fixture.store, using: files)
    let aside = fixture.directory.appending(component: "aside")
    try FileManager.default.moveItem(at: fixture.root, to: aside)
    try Data([1]).write(to: fixture.root)
    await reader.addBookmark()?.value
    await reader.reopenLocal(target).value
    try await scene.settle { scene.element("bookmarks.retry") != nil }
    try #require(reader.problem == .bookmark && reader.canRetry)
    try FileManager.default.removeItem(at: fixture.root)
    try FileManager.default.moveItem(at: aside, to: fixture.root)
    try await peer.confirmRemoval(peer.reviewLocalRemoval(target, in: fixture.store))
    try await scene.settle { scene.element("bookmarks.withdrawn") != nil }
    let message: Any? = scene.element("bookmarks.withdrawn")?.accessibilityValue?()
    #expect(message as? String == "The other PDF was forgotten. Retry or discard this bookmark change.")
    try scene.snapshot("bookmarks-withdrawn")
    try press("retry", in: scene)
    // Retry dismisses the bookmark panel before flushing the remaining edits.
    try await scene.settle { reader.bookmarks.id == nil && !reader.hasPendingWrites && reader.problem == nil }
    #expect(reader.rememberedDocument == original)
    #expect(!reader.isOpening && !reader.canRetry)
    #expect(try await reader.session.bookmarks(in: fixture.store).count == 1)
}

@Test(.hostedScene, arguments: [false, true]) @MainActor
func ordinarySceneBookmarksConfirmQuickAddsWithoutCoveringThePage(dark: Bool) async throws {
    let fixture = try await BookmarkScene(dark: dark)
    defer { fixture.close() }
    let scene = fixture.scene
    let reader = fixture.reader
    let view = try #require(scene.child(NativeReader.self))
    await reader.remember()?.value
    let before = try #require(view.visiblePosition)
    await reader.addBookmark()?.value
    try await scene.settle { scene.element("bookmarks.feedback") != nil }
    #expect(reader.bookmarks.id == nil && !view.isHiddenOrHasHiddenAncestor && view.visiblePosition == before)
    try scene.snapshot("bookmarks-feedback")
    await reader.showBookmarks()?.value
    try await scene.settle { scene.listRow("bookmarks.visit.0", whenOpen: "bookmarks.done") != nil }
    #expect(reader.bookmarks.feedback == nil && scene.element("bookmarks.feedback") == nil)
    #expect(!reader.canShowBookmarks && !reader.canAddBookmark)
    #expect(reader.addBookmark() == nil && reader.showBookmarks() == nil)
}

@Test(.hostedScene) @MainActor
func ordinarySceneBookmarksDisableBothCommandsWhenOnlineOnly() async throws {
    let fixture = try await PublisherScene(
        dark: false,
        replies: [
            .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.original))
        ])
    defer { fixture.close() }
    try await fixture.open()
    let reader = fixture.reader
    #expect(reader.display.reading?.origin == .onlineOnly)
    #expect(!reader.canShowBookmarks && !reader.canAddBookmark)
    #expect(reader.addBookmark() == nil && reader.showBookmarks() == nil)
    #expect(reader.bookmarks.id == nil && reader.bookmarks.feedback == nil)
}

@Test(.hostedScene, arguments: [false, true]) @MainActor
func ordinarySceneBookmarksKeepFindFromMovingThePageUnderConsent(adding: Bool) async throws {
    let fixture = try await BookmarkScene(dark: false)
    defer { fixture.close() }
    let scene = fixture.scene
    let reader = fixture.reader
    try await reader.display.go(to: 0)
    try await scene.settle { scene.child(NativeReader.self)?.selectionStart?.page == 0 }
    let before = try #require(reader.display.reading?.anchor)
    try reader.finder.begin()
    try reader.finder.edit("Compare the two readings")
    let search = try reader.finder.search()
    let command = adding ? reader.addBookmark() : reader.showBookmarks()
    await command?.value
    await search.value
    try await scene.settle { scene.element("bookmarks.remember") != nil }
    #expect(reader.finder.focus == nil && reader.display.reading?.anchor == before)
    try press("remember", in: scene)
    try await scene.settle { scene.listRow("bookmarks.visit.0", whenOpen: "bookmarks.done") != nil }
    #expect(reader.bookmarks.entries.first?.position == before)
    try press("done", in: scene)
    let text = try #require(scene.child(NSTextView.self))
    try await scene.settle { scene.window.firstResponder === text }
}

@Test(.hostedScene) @MainActor
func quickBookmarkCapturesTheVisibleReaderSelectionWithoutYielding() async throws {
    let fixture = try await BookmarkScene(dark: false)
    defer { fixture.close() }
    let reader = fixture.reader
    await reader.remember()?.value
    let canvas = try #require(fixture.scene.child(NativeReader.self))
    let text = try #require(fixture.scene.child(NSTextView.self))
    for phrase in ["upward arrow", "station log"] {
        let before = try #require(reader.display.reading?.anchor)
        let range = (text.string as NSString).range(of: phrase)
        try #require(range.location != NSNotFound && reader.canAddBookmark)
        text.setSelectedRange(range)
        let selected = try #require(canvas.selectionStart)
        try #require(selected != before)
        // The text and its source coordinates are already on screen.
        let saving = try #require(reader.addBookmark())
        await saving.value
        let entries = try await reader.session.bookmarks(in: fixture.store)
        #expect(entries.contains { $0.position == selected })
        #expect(reader.display.reading?.anchor == selected)
        #expect(canvas.selectionStart == selected)
    }
}

@Test(.hostedScene) @MainActor
func quickBookmarkUsesAnAlreadyDrawnPassageWhileReaderExpands() async throws {
    let fixture = try await BookmarkScene(dark: true)
    defer { fixture.close() }
    let reader = fixture.reader
    let scene = fixture.scene
    await reader.remember()?.value
    try await reader.display.setMode(.original)
    try await scene.settle { scene.child(OriginalReader.self)?.pageIndex == 1 }
    let returning: Task<Void, any Error>
    let saving: Task<Void, Never>
    let selected: SourcePosition
    do {
        SourcePDF.workQueue.suspend()
        defer { SourcePDF.workQueue.resume() }
        returning = Task { try await reader.display.setMode(.reader) }
        try await scene.settle {
            reader.display.isExpanding && scene.child(NativeReader.self)?.selectionStart?.page == 1
        }
        let text = try #require(scene.child(NSTextView.self))
        let range = (text.string as NSString).range(of: "upward arrow")
        try #require(range.location != NSNotFound)
        text.setSelectedRange(range)
        selected = try #require(scene.child(NativeReader.self)?.selectionStart)
        saving = try #require(reader.addBookmark())
        #expect(reader.display.reading?.anchor == selected)
    }
    try await returning.value
    await saving.value
    let entries = try await reader.session.bookmarks(in: fixture.store)
    #expect(entries.count == 1 && entries.first?.position == selected)
    #expect(reader.display.reading?.anchor == selected)
}

@Test(.hostedScene) @MainActor
func bookmarkShortcutWaitsForTheSelectedPassageOnANeighboringPage() async throws {
    let fixture = try await BookmarkScene(dark: false)
    defer { fixture.close() }
    let scene = fixture.scene
    let reader = fixture.reader
    scene.window.setContentSize(NSSize(width: 480, height: 1180))
    await reader.remember()?.value
    try await reader.display.inspectOriginal(on: 2, from: #require(reader.display.focus))
    try await scene.settle { scene.child(OriginalReader.self)?.pageIndex == 2 }
    let pdf = try #require(scene.child(PDFView.self))
    let page = try #require(pdf.document?.page(at: 3))
    let range = (try #require(page.string) as NSString).range(of: "station log")
    let selection = try #require(page.selection(for: range))
    try #require(pdf.visibleRect.contains(pdf.convert(selection.bounds(for: page), from: page)))
    let diagram = try #require(reader.display.reading?.anchor)
    try #require(reader.canAddBookmark && reader.canShowBookmarks)
    pdf.currentSelection = selection
    try #require(diagram.page == 2 && pdf.currentSelection?.string == "station log")

    // Validate and invoke the shortcut in the same main-actor turn as the selection.
    let canAdd = reader.canAddBookmark
    let canShow = reader.canShowBookmarks
    #expect(!canAdd && !canShow)
    let early = reader.addBookmark()
    #expect(early == nil)
    await early?.value
    let chosen = SourcePosition(page: 3, offset: range.location)
    try await scene.settle { reader.display.reading?.anchor == chosen }
    let entries = try await reader.session.bookmarks(in: fixture.store)
    #expect(!entries.contains { $0.position == diagram })
    try #require(reader.canAddBookmark && reader.canShowBookmarks)
    await reader.addBookmark()?.value
    let saved = try await reader.session.bookmarks(in: fixture.store)
    #expect(saved.count == 1 && saved.first?.position == chosen)
}

@Test(.hostedScene, arguments: [false, true]) @MainActor
func ordinarySceneBookmarksRecheckOnlyTheDisplayedVersionsStoragePermission(withdrawn: Bool) async throws {
    let fixture = try await PublisherScene(
        dark: false,
        replies: [
            .init(200, headers: ["ETag": "\"a\""], body: ReferenceManual.pdf(.original)),
            withdrawn
                ? .init(304, headers: ["Cache-Control": "no-store"])
                : .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.inserted)),
        ])
    defer { fixture.close() }
    let scene = fixture.scene
    let reader = fixture.reader
    try await fixture.open()
    let reading = try #require(reader.display.reading)
    #expect(reader.canShowBookmarks && reader.canAddBookmark)
    await reader.showBookmarks()?.value
    try await scene.settle { scene.element("bookmarks.add") != nil }
    _ = try await fixture.client.check(reading.document, permit: reader.session.permit())
    try await scene.settle {
        reader.link.item?.revision == reading.revision
            && (withdrawn
                ? reader.link.item?.reuse == .onlineOnly : reader.link.item?.hasOnlineUpdate == true)
            && reader.bookmarks.state == .ready
    }
    #expect(reader.display.reading?.origin == .linked)
    if withdrawn {
        try await scene.settle { scene.element("bookmarks.restricted") != nil }
        #expect(scene.element("bookmarks.add") == nil)
    } else {
        try await scene.settle { scene.element("bookmarks.add") != nil }
    }
    try press("done", in: scene)
    try await scene.settle { reader.bookmarks.id == nil }
    #expect(reader.canShowBookmarks == !withdrawn && reader.canAddBookmark == !withdrawn)
    if withdrawn {
        #expect(reader.addBookmark() == nil && reader.showBookmarks() == nil)
        #expect(reader.bookmarks.id == nil)
    } else {
        await reader.addBookmark()?.value
        #expect(try await reader.session.bookmarks(in: fixture.store).count == 1)
    }
    #expect(fixture.server.requests.count == 2)
}

@Test(.hostedScene) @MainActor
func ordinarySceneBookmarksDistinguishRemovalOnTheSamePage() async throws {
    let fixture = try await BookmarkScene(dark: false)
    defer { fixture.close() }
    let scene = fixture.scene
    let reader = fixture.reader
    await reader.remember()?.value
    await reader.addBookmark()?.value
    let focus = try #require(reader.display.focus)
    try await reader.display.follow(SourcePosition(page: 1, offset: 334), from: focus)
    await reader.addBookmark()?.value
    await reader.showBookmarks()?.value
    try await scene.settle { scene.listRow("bookmarks.remove.1", whenOpen: "bookmarks.done") != nil }
    let entries = reader.bookmarks.entries
    for (index, entry) in entries.enumerated() {
        let point = try #require(entry.position)
        let id = "remove.\(index)"
        let row = try #require(scene.listRow("bookmarks." + id, whenOpen: "bookmarks.done"))
        let label = try #require(row.accessibilityLabel?())
        let whereSaved = "Page 2 · Position \(point.offset + 1)"
        #expect(label.contains(whereSaved) && label.contains("Current version"))
        try press(id, in: scene)
        try await scene.settle { scene.element("bookmarks.confirm") != nil }
        let target: String? = scene.element("bookmarks.target")?.accessibilityValue?()
        #expect(target?.contains(whereSaved) == true && target?.contains("Current version") == true)
        if index == 0 {
            try press("cancel", in: scene)
            try await scene.settle { scene.listRow("bookmarks.remove.1", whenOpen: "bookmarks.done") != nil }
        } else {
            try press("confirm", in: scene)
            try await scene.settle { reader.bookmarks.state == .ready }
        }
    }
    #expect(reader.bookmarks.entries.map(\.id) == [entries[0].id])
}

@Test(.hostedScene, arguments: [false, true]) @MainActor
func ordinarySceneBookmarksDistinguishOlderVersionsAtTheSamePosition(dark: Bool) async throws {
    let fixture = try await PublisherScene(
        dark: dark,
        replies: [
            .init(200, headers: ["ETag": "\"a\""], body: ReferenceManual.pdf(.original)),
            .init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.inserted)),
            .init(200, headers: ["ETag": "\"c\""], body: ReferenceManual.pdf(.deleted)),
        ])
    defer { fixture.close() }
    let scene = fixture.scene
    let reader = fixture.reader
    try await fixture.open()
    // Both saves use the fixture's fixed clock and the unchanged first page.
    for _ in 0..<2 {
        await reader.addBookmark()?.value
        await reader.link.check()?.value
        try await scene.settle { reader.canViewUpdate }
        let update = try #require(reader.versions.update)
        await reader.acceptUpdate(update)?.value
        try await scene.settle { reader.display.reading?.revision == update.id && reader.link.canCheck }
    }
    await reader.showBookmarks()?.value
    try await scene.settle { scene.listRow("bookmarks.remove.1", whenOpen: "bookmarks.done") != nil }
    let entries = reader.bookmarks.entries
    let position = try #require(entries.first?.position)
    try #require(entries.count == 2)
    try #require(
        entries.allSatisfy {
            !$0.isCurrentVersion && $0.position == position && $0.savedAt == fixture.now
        })
    try scene.snapshot("bookmarks-older")

    func label(_ action: String, _ index: Int) throws -> String {
        let row = try #require(scene.listRow("bookmarks.\(action).\(index)", whenOpen: "bookmarks.done"))
        return try #require(row.accessibilityLabel?())
    }

    let visit = try label("visit", 1)
    let remove = try label("remove", 1)
    #expect(try label("visit", 0) != visit)
    #expect(try label("remove", 0) != remove)
    try press("remove.1", in: scene)
    try await scene.settle { scene.element("bookmarks.confirm") != nil }
    let target = try #require(fixture.value("bookmarks.target"))
    try scene.snapshot("bookmarks-older-confirm")
    let time = fixture.now.formatted(date: .abbreviated, time: .shortened)
    for text in [visit, remove, target] {
        #expect(text.contains("Bookmark 2"))
        #expect(text.contains("Page 1 · Position \(position.offset + 1)") && text.contains("Other version"))
        #expect(text.contains(time) && !text.contains("Tides") && !text.contains("manuals.example.com"))
        #expect(!entries.contains { text.contains($0.id.uuidString) })
    }
    try press("cancel", in: scene)
    try await scene.settle { scene.listRow("bookmarks.remove.1", whenOpen: "bookmarks.done") != nil }
    #expect(try label("remove", 1) == remove)
    try press("remove.0", in: scene)
    try await scene.settle { scene.element("bookmarks.confirm") != nil }
    let other = try #require(fixture.value("bookmarks.target"))
    #expect(other != target)
    try press("confirm", in: scene)
    try await scene.settle { scene.listRow("bookmarks.remove.0", whenOpen: "bookmarks.done") != nil }
    #expect(reader.bookmarks.entries.map(\.id) == [entries[1].id])
    #expect(try label("visit", 0) == visit)
    #expect(try label("remove", 0) == remove)
    try press("remove.0", in: scene)
    try await scene.settle { scene.element("bookmarks.confirm") != nil }
    #expect(fixture.value("bookmarks.target") == target)
}
