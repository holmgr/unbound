import AppKit
import SwiftUI
import Testing
import UnboundFixtures
import UnboundRendering

@testable import UnboundCore
@testable import UnboundViews

@Test(.hostedScene) @MainActor
func ordinarySceneSaveRecoveryShowsAnInterruptedPositionAndKeepsNewerNotices() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    for dark in [false, true] {
        let root = directory.appending(component: UUID().uuidString)
        let store = LibraryStore(root: root, scope: .ordinary)
        let owner = WindowSession(scope: .ordinary)
        let files = LocalFiles()
        for index in 1...4 {
            let url = directory.appending(component: "Field guide, volume " + String(index) + ".pdf")
            try ReferenceManual.pdf(.original).write(to: url)
            try await owner.openFile(url, using: files)
            try await owner.rememberLocal(in: store, using: files)
        }
        try await owner.showPage(2)
        try await store.markPending(owner.captureProgress(.focusedNavigation))
        let scene = OrdinaryScene(dark: dark, width: 480, height: 420, store: store)
        defer { scene.close() }
        try await scene.settle {
            scene.element("save.acknowledge") != nil && scene.element("resume.file.3") != nil
        }
        let available = scene.window.convertToScreen(scene.view.convert(scene.view.bounds, to: nil))
        for id in ["welcome.open", "resume.file.3", "save.interrupted", "save.acknowledge"] {
            let control = try #require(scene.element(id))
            let frame = try #require(control.accessibilityFrame?())
            #expect(available.contains(frame))
        }
        #expect(scene.view.frame.height == 420)
        try scene.snapshot("interrupted")
        try await store.markPending(owner.captureProgress(.restoreWindow))
        let button = try #require(scene.element("save.acknowledge"))
        let first = scene.reader.recovery.state
        #expect(button.accessibilityPerformPress?() == true)
        try await scene.settle {
            guard case .interrupted = scene.reader.recovery.state else { return false }
            return first != scene.reader.recovery.state && scene.element("save.acknowledge") != nil
        }
        #expect(try await store.recover(permit: owner.permit()).interrupted == 1)
        #expect(scene.element("save.acknowledge")?.accessibilityPerformPress?() == true)
        try await scene.settle {
            scene.element("save.interrupted") == nil && scene.reader.recovery.state == .clear
        }
        #expect(try await store.recover(permit: owner.permit()).interrupted == 0)
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneSaveRecoveryOffersOneRetryAndKeepsDirectOpeningAvailable() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: "Light tables.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    for dark in [false, true] {
        let root = directory.appending(component: UUID().uuidString)
        try Data([1]).write(to: root)
        let store = LibraryStore(root: root, scope: .ordinary)
        let scene = OrdinaryScene(dark: dark, width: 480, height: 420, store: store)
        defer { scene.close() }
        try await scene.settle { scene.element("save.retry") != nil && scene.reader.filesUnavailable }
        try scene.snapshot("interrupted-retry")
        await scene.reader.openFile(file).value
        try await scene.settle { scene.child(NativeReader.self)?.selectionStart != nil }
        let anchor = scene.reader.display.reading?.anchor
        let view = try #require(scene.child(NativeReader.self))
        let top = view.convert(view.bounds, to: nil).maxY
        let button = try #require(scene.element("save.retry"))
        try FileManager.default.removeItem(at: root)
        #expect(button.accessibilityPerformPress?() == true)
        try await scene.settle { scene.element("save.retry") == nil && !scene.reader.filesUnavailable }
        #expect(scene.reader.display.reading?.anchor == anchor)
        #expect(view.convert(view.bounds, to: nil).maxY == top)
    }
}

@Test(.hostedScene) @MainActor
func privateSceneSaveRecoveryOnlyAppearsAfterAuthenticationAndHidesOnLock() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = LibraryStore(root: directory, scope: .protected)
    let session = WindowSession(scope: .protected, authenticator: SceneOwner())
    let surface = PrivateWindowSurface()
    let candidate = WindowProtection(session: session, visible: { true }, cover: surface.cover)
    let protection = try #require(candidate)
    let book = PrivateReading(protection: protection, surface: surface, store: store)
    let windows = PrivateWindows(
        application: NotificationCenter(), workspace: NotificationCenter(),
        distributed: NotificationCenter())
    let host = ShieldedHost(dark: true) {
        PrivateReader(reading: book, windows: windows, restoration: .constant(nil))
    }
    defer {
        session.close()
        host.window.close()
    }
    try await host.settle { host.element("private.unlock") != nil }
    try #require(host.press("private.unlock"))
    try await host.settle { host.element("welcome.open") != nil }
    let file = directory.appending(component: "Book.pdf")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try ReferenceManual.pdf(.original).write(to: file)
    await book.reader.openFile(file).value
    await book.reader.remember()?.value
    try await store.markPending(session.captureProgress(.focusedNavigation))
    protection.lock()
    try await host.settle { host.element("private.unlock") != nil }
    for attempt in 1...2 {
        #expect(host.element("save.acknowledge") == nil)
        try #require(host.press("private.unlock"))
        try await host.settle { host.element("save.acknowledge") != nil }
        if attempt == 1 {
            protection.lock()
            try await host.settle { host.element("private.unlock") != nil }
        }
    }
    #expect(host.press("save.acknowledge"))
    try await host.settle { host.element("save.interrupted") == nil && book.reader.recovery.state == .clear }
    #expect(try await store.recover(permit: session.permit()).interrupted == 0)
}
