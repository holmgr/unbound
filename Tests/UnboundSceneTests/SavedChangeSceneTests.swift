import AppKit
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@MainActor private func reviewButton(_ id: String, in scene: OrdinaryScene) throws -> AnyObject {
    let control = try #require(scene.element(id))
    #expect(control.accessibilityRole?() == .button)
    let available = scene.window.convertToScreen(scene.view.convert(scene.view.bounds, to: nil))
    let frame = try #require(control.accessibilityFrame?())
    #expect(available.contains(frame))
    #expect(frame.width >= 18 && frame.height >= 18)
    return control
}

@Test(.hostedScene) @MainActor
func ordinarySceneSavedChangeSupportsCancelSupersessionAndATwoWayChoice() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    for dark in [false, true] {
        let store = LibraryStore(root: directory.appending(component: UUID().uuidString), scope: .ordinary)
        let file = directory.appending(
            component: "Observations from the light stations on the northern coastline in winter.pdf")
        try ReferenceManual.pdf(.original).write(to: file)
        let setup = ReaderWindow(session: WindowSession(scope: .ordinary), store: store)
        await setup.openFile(file).value
        try await setup.display.go(to: 1)
        await setup.remember()?.value
        let document = try #require(setup.display.progress.document)
        setup.close()
        let scene = OrdinaryScene(dark: dark, width: 480, height: 420, store: store)
        defer { scene.close() }
        try await scene.settle { scene.reader.localItems.count == 1 }
        try ReferenceManual.pdf(.inserted).write(to: file)
        await scene.reader.reopenLocal(document).value
        try await scene.settle { scene.element("saved.accept") != nil }
        #expect(scene.element("welcome.open") == nil && scene.element("resume.file.0") == nil)
        #expect(scene.reader.display.reading == nil)
        _ = try reviewButton("saved.locate", in: scene)
        let cancel = try reviewButton("saved.cancel", in: scene)
        try scene.snapshot("saved-offer")
        #expect(cancel.accessibilityPerformPress?() == true)
        try await scene.settle {
            scene.element("saved.accept") == nil && scene.element("welcome.open") != nil
        }
        try ReferenceManual.pdf(.deleted).write(to: file)
        await scene.reader.reopenLocal(document).value
        try await scene.settle { scene.element("saved.accept") != nil }
        try #require(try reviewButton("saved.accept", in: scene).accessibilityPerformPress?() == true)
        try await scene.settle { scene.element("change.beginning") != nil }
        let message = try #require(scene.documentValue("saved.explanation"))
        #expect(message.contains("couldn’t match") && message.contains("locate the original PDF"))
        try scene.checkVisibleButtons(["change.beginning", "saved.locate", "saved.cancel"])
        try scene.snapshot("saved-unmatched")
        try #require(try reviewButton("saved.cancel", in: scene).accessibilityPerformPress?() == true)
        try await scene.settle { scene.element("welcome.open") != nil && scene.reader.display.reading == nil }
        try ReferenceManual.pdf(.inserted).write(to: file)
        await scene.reader.openFile(file).value
        try await scene.settle { scene.element("saved.accept") != nil }
        let accept = try reviewButton("saved.accept", in: scene)
        #expect(accept.accessibilityLabel?() == "Open Updated PDF")
        try ReferenceManual.pdf(.duplicated).write(to: file)
        #expect(accept.accessibilityPerformPress?() == true)
        try await scene.settle {
            scene.reader.savedChange == .superseded && scene.element("saved.accept") != nil
        }
        try scene.snapshot("saved-changed-again")
        let updated = try reviewButton("saved.accept", in: scene)
        #expect(updated.accessibilityPerformPress?() == true)
        try await scene.settle { scene.element("change.match.1") != nil }
        let matches = try #require(scene.documentValue("saved.explanation"))
        #expect(matches.contains("possible match") && matches.contains("next time"))
        try scene.snapshot("saved-matches")
        #expect(scene.reader.display.reading == nil && scene.element("saved.accept") == nil)
        _ = try reviewButton("change.beginning", in: scene)
        let second = try reviewButton("change.match.1", in: scene)
        #expect(second.accessibilityPerformPress?() == true)
        try await scene.settle { scene.reader.changes.isMonitoring && scene.child(NativeReader.self) != nil }
        #expect(scene.reader.display.reading?.anchor.page == 2 && scene.reader.problem == nil)
        #expect(scene.reader.display.progress.document == document)
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneSavedChangeLetsTheSameRecentButtonReviewAgainAfterCancel() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    for dark in [false, true] {
        let store = LibraryStore(root: directory.appending(component: UUID().uuidString), scope: .ordinary)
        let file = directory.appending(component: "The shore.pdf")
        try ReferenceManual.pdf(.original).write(to: file)
        let setup = ReaderWindow(session: WindowSession(scope: .ordinary), store: store)
        await setup.openFile(file).value
        try await setup.display.go(to: 1)
        await setup.remember()?.value
        let document = try #require(setup.display.progress.document)
        setup.close()
        try ReferenceManual.pdf(.inserted).write(to: file)
        let scene = OrdinaryScene(dark: dark, width: 880, height: 720, store: store)
        defer { scene.close() }
        for action in ["saved.cancel", "saved.cancel", "saved.accept"] {
            try await scene.settle { scene.element("resume.file.0") != nil }
            let recent = try reviewButton("resume.file.0", in: scene)
            #expect(recent.isAccessibilityEnabled?() == true)
            try #require(recent.accessibilityPerformPress?() == true)
            try await scene.settle { scene.element("saved.accept") != nil }
            #expect(scene.reader.savedChange == .available && scene.reader.display.reading == nil)
            try #require(try reviewButton(action, in: scene).accessibilityPerformPress?() == true)
            try await scene.settle { scene.element("saved.accept") == nil }
        }
        try await scene.settle { scene.reader.display.reading?.document == document }
        #expect(scene.reader.display.reading?.anchor.page == 2)
    }
}

@Test(.hostedScene, arguments: ["saved.accept", "saved.cancel"]) @MainActor
func retainedSavedControlsCannotAnswerAReplacementOffer(button: String) async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = LibraryStore(root: directory.appending(component: "Library"), scope: .ordinary)
    let file = directory.appending(component: "Tides.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let setup = ReaderWindow(session: WindowSession(scope: .ordinary), store: store)
    defer { if !setup.session.isClosed { setup.close() } }
    await setup.openFile(file).value
    try await setup.display.go(to: 1)
    try await #require(setup.remember()).value
    let document = try #require(setup.rememberedDocument)
    setup.close()

    let scene = OrdinaryScene(dark: false, width: 480, height: 420, store: store)
    defer { scene.close() }
    let reader = scene.reader
    try await scene.settle { reader.localItems.count == 1 }
    try ReferenceManual.pdf(.inserted).write(to: file)
    await reader.reopenLocal(document).value
    try await scene.settle { scene.element(button) != nil }
    let held = try reviewButton(button, in: scene)
    try ReferenceManual.pdf(.duplicated).write(to: file)
    try await #require(reader.acceptSavedChange()).value
    try await scene.settle { reader.savedChange == .superseded && scene.element(button) != nil }
    let current = try reviewButton(button, in: scene)
    _ = held.accessibilityPerformPress?()
    let started = reader.isOpening
    try await scene.settle { !reader.isOpening }
    try #require(!started && reader.savedChange == .superseded && reader.display.reading == nil)
    try #require(current.accessibilityPerformPress?() == true)
    if button == "saved.cancel" {
        try await scene.settle { scene.element("welcome.open") != nil }
        #expect(reader.savedChange == nil)
    } else {
        try await scene.settle { scene.element("change.match.1") != nil }
        #expect(reader.display.reading == nil)
    }
}
