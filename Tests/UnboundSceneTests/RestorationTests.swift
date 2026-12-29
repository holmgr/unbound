import AppKit
import SwiftUI
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@testable import UnboundViews

@MainActor private final class SceneValue {
    var value: String?
    var binding: Binding<String?> { Binding(get: { self.value }, set: { self.value = $0 }) }
}

@Test(.hostedScene) @MainActor
func ordinarySceneRestoresOnlyAnOptedInWindowAndClearsItForAnUnrememberedPDF() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let manual = directory.appending(component: "Book.pdf")
    let next = directory.appending(component: "Short read.pdf")
    try ReferenceManual.pdf(.original).write(to: manual)
    try ReferenceManual.pdf(.inserted).write(to: next)
    let root = directory.appending(component: "store")
    let value = SceneValue()
    let first = OrdinaryScene(
        dark: false, store: LibraryStore(root: root, scope: .ordinary), restoration: value.binding)
    let id = first.reader.session.id
    try await first.settle { first.element("welcome.open") != nil }
    await first.reader.openFile(manual).value
    try await first.settle { first.child(NativeReader.self) != nil }
    #expect(value.value == nil)
    try await first.reader.display.go(to: 2, mode: .original)
    await first.reader.remember()?.value
    try await first.settle { value.value != nil }
    #expect(value.value == id.uuidString)
    #expect(value.value != first.reader.display.reading?.document.uuidString)
    first.close()

    let second = OrdinaryScene(
        dark: true, store: LibraryStore(root: root, scope: .ordinary), restoration: value.binding)
    defer { second.close() }
    try await second.settle { second.child(OriginalReader.self)?.pageIndex == 2 }
    #expect(second.reader.session.id == id)
    #expect(second.reader.display.reading?.anchor.page == 2)
    #expect(second.reader.display.progress.status == .saved)
    #expect(value.value == id.uuidString)
    await second.reader.openFile(next).value
    try await second.settle { second.child(NativeReader.self) != nil && value.value == nil }
    #expect(second.reader.display.fileName == "Short read.pdf")
}

@Test(.hostedScene) @MainActor
func ordinarySceneIgnoresInvalidRestorationTextAndNeverOpensItAsALocation() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let value = SceneValue()
    value.value = "file:///synthetic/forbidden.pdf"
    let scene = OrdinaryScene(
        dark: true, store: LibraryStore(root: directory, scope: .ordinary), restoration: value.binding)
    defer { scene.close() }
    try await scene.settle { scene.element("welcome.open") != nil && value.value == nil }
    #expect(!scene.reader.isOpening && scene.reader.problem == nil && scene.reader.display.reading == nil)
}

@Test(.hostedScene) @MainActor
func ordinarySceneForgettingFromAnotherWindowClearsTheRestorationTokenAndList() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: "Waves.pdf")
    let store = LibraryStore(root: directory.appending(component: "library"), scope: .ordinary)
    try ReferenceManual.pdf(.original).write(to: file)
    let value = SceneValue()
    let scene = OrdinaryScene(dark: true, store: store, restoration: value.binding)
    defer { scene.close() }
    await scene.reader.openFile(file).value
    await scene.reader.remember()?.value
    try await scene.settle { value.value == scene.reader.session.id.uuidString }
    let document = try #require(scene.reader.display.progress.document)
    let other = WindowSession(scope: .ordinary)
    try await other.confirmRemoval(other.reviewLocalRemoval(document, in: store))
    try await scene.settle { scene.element("welcome.open") != nil }
    #expect(value.value == nil)
    #expect(scene.element("resume.file.0") == nil && scene.child(NativeReader.self) == nil)
}
