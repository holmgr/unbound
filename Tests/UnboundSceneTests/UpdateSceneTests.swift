import AppKit
import PDFKit
import Testing
import UnboundRendering

@testable import UnboundCore
@testable import UnboundFixtures

@MainActor private func press(_ id: String, in scene: OrdinaryScene) throws {
    let button = try #require(scene.element(id))
    #expect(button.accessibilityRole?() == .button)
    let available = scene.window.convertToScreen(scene.view.convert(scene.view.bounds, to: nil))
    let frame = try #require(button.accessibilityFrame?())
    #expect(available.contains(frame))
    #expect(button.accessibilityPerformPress?() == true)
}

@Test(.hostedScene) @MainActor
func ordinarySceneUpdateKeepsTheViewportAndOffersExplicitChoicesInBothAppearances() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: "Guide.pdf")
    for dark in [false, true] {
        let scene = OrdinaryScene(dark: dark, width: 480, height: 420)
        defer { scene.close() }
        try ReferenceManual.pdf(.original).write(to: file)
        await scene.reader.openFile(file).value
        try await scene.reader.display.go(to: 1)
        try await scene.settle { scene.child(NativeReader.self)?.selectionStart?.page == 1 }
        let anchor = scene.reader.display.reading?.anchor
        let view = try #require(scene.child(NativeReader.self))
        let visible = try #require(view.visiblePosition)
        let top = view.convert(view.bounds, to: nil).maxY
        let first = try #require(scene.reader.display.reading?.revision)
        try ReferenceManual.pdf(.inserted).write(to: file, options: .atomic)
        await scene.reader.changes.check()?.value
        try await scene.settle { scene.element("change.view") != nil }
        try scene.snapshot("update")
        #expect(scene.reader.display.reading?.anchor == anchor)
        #expect(scene.child(NativeReader.self)?.visiblePosition == visible)
        #expect(view.convert(view.bounds, to: nil).maxY == top)
        try press("change.later", in: scene)
        try await scene.settle { scene.element("change.view") == nil }
        #expect(scene.reader.display.reading?.revision == first)
        #expect(scene.reader.changes.notice == .later)
        try scene.checkVisibleButtons(["change.deferred"])
        #expect(scene.child(NativeReader.self)?.visiblePosition == visible)
        try scene.snapshot("update-deferred")
        try ReferenceManual.pdf(.duplicated).write(to: file, options: .atomic)
        await scene.reader.changes.check()?.value
        try await scene.settle { scene.element("change.view") != nil }
        try press("change.view", in: scene)
        try await scene.settle { scene.element("change.match.1") != nil }
        #expect(scene.reader.display.reading?.revision == first)
        try scene.snapshot("matches")
        try await scene.reader.display.go(to: 0)
        try await scene.settle { scene.child(NativeReader.self)?.selectionStart?.page == 0 }
        #expect(scene.element("change.match.0") == nil && scene.element("change.match.1") == nil)
        #expect(scene.element("change.beginning") == nil && scene.element("change.explanation") == nil)
        try scene.checkVisibleButtons(["change.view", "change.later"])
        #expect(scene.reader.display.reading?.revision == first && scene.reader.problem == nil)
        try scene.snapshot("update-after-navigation")
        try await scene.reader.display.go(to: 1)
        try await scene.settle { scene.child(NativeReader.self)?.selectionStart?.page == 1 }
        try press("change.view", in: scene)
        try await scene.settle { scene.element("change.match.1") != nil }
        try press("change.match.1", in: scene)
        try await scene.settle {
            scene.reader.display.reading?.anchor.page == 2 && scene.reader.changes.isMonitoring
        }
        #expect(scene.reader.display.reading?.revision != first)
        #expect(scene.reader.changes.notice == .none)
        #expect(!scene.reader.isOpening && scene.reader.problem == nil)
        #expect(scene.reader.display.progress.status == .inactive)
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneUpdateWithholdsOldMatchesWhileOriginalChangesPages() async throws {
    let file = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString + ".pdf")
    defer { try? FileManager.default.removeItem(at: file) }
    for dark in [false, true] {
        let scene = OrdinaryScene(dark: dark, width: 480, height: 420)
        defer { scene.close() }
        let reader = scene.reader
        try ReferenceManual.pdf(.original).write(to: file)
        await reader.openFile(file).value
        try await reader.display.go(to: 1, mode: .original)
        try await scene.settle { scene.child(OriginalReader.self)?.pageIndex == 1 }
        let pdf = try #require(scene.child(PDFView.self))
        let first = try #require(pdf.document?.page(at: 0))
        let second = try #require(pdf.document?.page(at: 1))
        try ReferenceManual.pdf(.duplicated).write(to: file, options: .atomic)
        await reader.changes.check()?.value
        try await scene.settle { scene.element("change.view") != nil }
        try press("change.view", in: scene)
        try await scene.settle { scene.element("change.match.1") != nil }
        try scene.snapshot("original-matches")

        do {
            SourcePDF.workQueue.suspend()
            defer { SourcePDF.workQueue.resume() }
            pdf.go(to: first)
            try await scene.settle { scene.element("change.view") != nil && reader.display.visiblePage == 0 }
            #expect(reader.display.reading?.anchor.page == 1 && reader.display.hasPendingOriginalPosition)
            #expect(scene.element("change.match.1") == nil && scene.element("change.beginning") == nil)
            try scene.snapshot("original-update-pending")
            pdf.go(to: second)
            try await scene.settle { scene.element("change.match.1") != nil }
            #expect(!reader.display.hasPendingOriginalPosition && reader.problem == nil)
            pdf.go(to: first)
            try await scene.settle { scene.element("change.view") != nil && reader.display.visiblePage == 0 }
            try press("change.view", in: scene)
            try await scene.settle { reader.isOpening }
        }
        try await scene.settle { scene.element("change.beginning") != nil }
        #expect(reader.display.reading?.anchor.page == 0 && reader.problem == nil)
        #expect(reader.changes.notice == .choose(.missing(section: nil)))
        try scene.snapshot("original-update-reviewed")
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneUpdateExplainsADeletedFileAndRelinksTheActiveWindow() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let bytes = ReferenceManual.pdf(.original)
    for dark in [false, true] {
        let store = LibraryStore(root: directory.appending(component: UUID().uuidString), scope: .ordinary)
        let scene = OrdinaryScene(dark: dark, width: 480, height: 420, store: store)
        defer { scene.close() }
        let file = directory.appending(component: UUID().uuidString + ".pdf")
        let chosen = directory.appending(component: UUID().uuidString + ".pdf")
        try bytes.write(to: file)
        await scene.reader.openFile(file).value
        try await scene.reader.display.go(to: 1)
        await scene.reader.remember()?.value
        let doc = try #require(scene.reader.display.progress.document)
        try FileManager.default.removeItem(at: file)
        await scene.reader.changes.check()?.value
        try await scene.settle { scene.element("change.locate") != nil }
        try scene.snapshot("deleted")
        #expect(scene.reader.display.reading?.anchor.page == 1)
        #expect(scene.reader.relinkTarget == doc)
        try bytes.write(to: chosen)
        await scene.reader.relink(doc, to: chosen)?.value
        try await scene.settle { scene.element("change.locate") == nil }
        #expect(scene.reader.display.fileName == chosen.lastPathComponent)
        #expect(scene.reader.display.reading?.anchor.page == 1)
        #expect(scene.reader.display.progress.document == doc)
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneUpdateOffersTheBeginningWhenThePassageIsGone() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    for dark in [false, true] {
        let scene = OrdinaryScene(dark: dark, width: 480, height: 420)
        defer { scene.close() }
        let file = directory.appending(component: UUID().uuidString + ".pdf")
        try ReferenceManual.pdf(.original).write(to: file)
        await scene.reader.openFile(file).value
        try await scene.reader.display.go(to: 1)
        let first = try #require(scene.reader.display.reading?.revision)
        try Data([0]).write(to: file, options: .atomic)
        await scene.reader.changes.check()?.value
        try await scene.settle { scene.element("change.retry") != nil }
        try scene.snapshot("invalid-change")
        try ReferenceManual.pdf(.deleted).write(to: file, options: .atomic)
        try press("change.retry", in: scene)
        try await scene.settle { scene.element("change.view") != nil }
        try press("change.view", in: scene)
        try await scene.settle { scene.element("change.beginning") != nil }
        try scene.snapshot("missing-passage")
        #expect(scene.reader.display.reading?.revision == first)
        try press("change.beginning", in: scene)
        try await scene.settle {
            scene.reader.display.reading?.anchor.page == 0 && scene.reader.changes.isMonitoring
        }
        #expect(scene.reader.display.reading?.revision != first)
    }
}

@Test(.hostedScene, arguments: [false, true]) @MainActor
func ordinarySceneUpdateAsksBeforeUsingAnUnconfirmedPassage(dark: Bool) async throws {
    func page(_ instruction: String) -> ProofPage {
        var page = ProofPage()
        page.line("North quay", y: 680, size: 24, face: .heading)
        page.line("Record the water level at noon.", y: 560)
        page.line(instruction, y: 500)
        return page
    }

    let intended = page("Close the cover.")
    let conflict = page("Secure the line.")
    let file = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString + ".pdf")
    try SyntheticPDF.render([intended]).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let scene = OrdinaryScene(dark: dark, width: 480, height: 420)
    defer { scene.close() }
    let reader = scene.reader
    await reader.openFile(file).value
    let hit = try #require(try await reader.session.find("Record the water level at noon."))
    try await reader.display.visit(hit)
    try await scene.settle { scene.child(NativeReader.self)?.selectionStart == hit.position }
    let original = try #require(reader.display.reading)

    func review(_ pages: [ProofPage]) async throws -> String {
        try SyntheticPDF.render(pages).write(to: file, options: .atomic)
        await reader.changes.check()?.value
        try await scene.settle { scene.element("change.view") != nil }
        try press("change.view", in: scene)
        try await scene.settle { scene.element("change.beginning") != nil }
        #expect(reader.display.reading?.revision == original.revision)
        #expect(reader.display.reading?.anchor == hit.position)
        #expect(scene.child(NativeReader.self)?.selectionStart == hit.position)
        return try #require(scene.documentValue("change.explanation"))
    }

    // The intended passage still exists, beyond the 64 conflicting copies the search examined.
    let rejected = Array(repeating: conflict, count: 63)
    let unconfirmed = try await review(rejected + [conflict, intended])
    #expect(reader.changes.notice == .choose(.missing(section: nil)))
    #expect(unconfirmed.contains("couldn’t match") && unconfirmed.contains("keep reading"))
    #expect(scene.element("change.match.0") == nil && scene.element("change.section") == nil)
    try scene.snapshot("update-search-limit")
    try press("change.later", in: scene)
    try await scene.settle { reader.changes.notice == .later }

    // A heading alone can offer a section, without establishing proximity to the passage.
    let section = try await review([conflict])
    #expect(section.contains("couldn’t match") && section.contains("suggested section"))
    try scene.checkVisibleButtons(["change.section", "change.beginning", "change.later"])
    try scene.snapshot("update-section")
    try press("change.later", in: scene)
    try await scene.settle { reader.changes.notice == .later }

    // Even a full match at the limit is only a choice. The second lies outside the search.
    let possible = try await review(rejected + [intended, intended])
    let candidate = SourcePosition(page: 63, offset: hit.position.offset)
    #expect(reader.changes.notice == .choose(.ambiguous([candidate])))
    #expect(possible.contains("a possible match"))
    #expect(scene.element("change.match.1") == nil)
    try scene.snapshot("update-possible-match")
    try press("change.match.0", in: scene)
    try await scene.settle { reader.display.reading?.revision != original.revision && !reader.isOpening }
    #expect(reader.display.reading?.anchor == candidate)
}
