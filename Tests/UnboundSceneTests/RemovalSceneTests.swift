import AppKit
import Observation
import SwiftUI
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering
import os

@testable import UnboundViews

@Test(.hostedScene, arguments: [false, true]) @MainActor
func privateForgetFileCancelOnlyDismissesItsOwnReview(relock: Bool) async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: "Waves.pdf")
    let store = LibraryStore(root: directory.appending(component: "library"), scope: .protected)
    let session = WindowSession(scope: .protected, authenticator: SceneOwner())
    let reader = ReaderWindow(session: session, store: store)
    defer { reader.close() }
    try await session.unlock()
    try ReferenceManual.pdf(.original).write(to: file)
    await reader.openFile(file).value
    await reader.remember()?.value
    let document = try #require(reader.rememberedDocument)
    let removal = reader.removal
    await reader.requestRemoval(document)?.value
    let first = try #require(removal.prompt?.id)
    let host = ShieldedHost(dark: true) { ForgetFile(removal: removal, token: first) }
    defer { host.window.close() }
    try await host.settle { host.element("forget.cancel") != nil }
    let oldButton = try #require(host.element("forget.cancel"))

    if relock {
        session.lock()
        try await session.unlock()
        await reader.loadRecentFiles()
    } else {
        removal.cancel()
    }
    try #require(removal.prompt == nil && removal.confirm(first) == nil)
    let checking = try #require(reader.requestRemoval(document))
    let second = try #require(removal.prompt?.id)
    try #require(first != second)
    // The old control can deliver its action before SwiftUI updates the sheet.
    _ = oldButton.accessibilityPerformPress?()
    await checking.value
    try #require(removal.prompt?.id == second && removal.state == .ready)
    #expect(removal.confirm(first) == nil)
    let current = ShieldedHost(dark: false) { ForgetFile(removal: removal, token: second) }
    defer { current.window.close() }
    try await current.settle { current.element("forget.cancel") != nil }
    try #require(current.press("forget.cancel"))
    try await current.settle { removal.prompt == nil }
    #expect(removal.confirm(second) == nil)
    #expect(try await store.localItems(permit: session.permit()).count == 1)
}

private enum EarlierSheet: CaseIterable, Sendable {
    case empty, cancelled, locked
}

@Test(.hostedScene, arguments: EarlierSheet.allCases) @MainActor
private func privateForgetFileSheetOnlyDismissesItsOwnReview(_ earlier: EarlierSheet) async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: "Waves.pdf")
    let store = LibraryStore(root: directory.appending(component: "library"), scope: .protected)
    let session = WindowSession(scope: .protected, authenticator: SceneOwner())
    let reader = ReaderWindow(session: session, store: store)
    defer { reader.close() }
    try await session.unlock()
    try ReferenceManual.pdf(.original).write(to: file)
    await reader.openFile(file).value
    await reader.remember()?.value
    let document = try #require(reader.rememberedDocument)
    let removal = reader.removal

    // Building the setter with no prompt must observe the next review.
    let observed = OSAllocatedUnfairLock(initialState: false)
    var stale = withObservationTracking {
        removal.sheetDismissal
    } onChange: {
        observed.withLock { $0 = true }
    }
    if earlier != .empty {
        await reader.requestRemoval(document)?.value
        let token = try #require(removal.prompt?.id)
        stale = removal.sheetDismissal
        if earlier == .locked {
            session.lock()
            try await session.unlock()
            await reader.loadRecentFiles()
        } else {
            stale(nil)
        }
        try #require(removal.prompt == nil && removal.confirm(token) == nil)
    }

    let checking = try #require(reader.requestRemoval(document))
    let current = Binding(get: { removal.prompt }, set: removal.sheetDismissal)
    await checking.value
    #expect(observed.withLock { $0 })
    let prompt = try #require(current.wrappedValue)
    stale(nil)
    try #require(removal.prompt?.id == prompt.id && removal.state == .ready)
    current.wrappedValue = prompt
    #expect(removal.prompt?.id == prompt.id)
    current.wrappedValue = nil
    #expect(removal.prompt == nil && removal.confirm(prompt.id) == nil)
    #expect(try await store.localItems(permit: session.permit()).count == 1)
}

@Test(.hostedScene) @MainActor
func ordinarySceneRemovalExposesAConfirmationActionForMissingPDFs() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: "Waves.pdf")
    let store = LibraryStore(root: directory.appending(component: "library"), scope: .ordinary)
    try ReferenceManual.pdf(.original).write(to: file)
    let setup = ReaderWindow(session: WindowSession(scope: .ordinary), store: store)
    await setup.openFile(file).value
    await setup.remember()?.value
    let document = try #require(setup.display.progress.document)
    setup.close()
    try FileManager.default.removeItem(at: file)
    let scene = OrdinaryScene(dark: false, width: 480, height: 420, store: store)
    defer { scene.close() }
    try await scene.settle { scene.element("resume.file.0") != nil }
    let recent = try #require(scene.element("resume.file.0"))
    let actions = recent.accessibilityCustomActions?() ?? []
    let forget = try #require(actions.first { $0.name == "Forget This PDF…" })
    #expect(forget.handler?() == true)
    try await scene.settle { scene.reader.removal.prompt?.document == document }
    #expect(scene.reader.localItems.count == 1 && scene.reader.display.reading == nil)
    #expect(try await store.localItems(permit: scene.reader.session.permit()).count == 1)
    scene.reader.removal.cancel()
}

@Test(.hostedScene, arguments: [false, true]) @MainActor
func ordinarySceneRemovalKeepsCancelAvailableForUnsavedOrUnavailableFiles(unavailable: Bool) async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: "Waves.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    for dark in [false, true] {
        let scene = OrdinaryScene(dark: dark, width: 480, height: 420)
        defer { scene.close() }
        let root = directory.appending(component: UUID().uuidString)
        let moved = directory.appending(component: UUID().uuidString)
        let store = LibraryStore(root: root, scope: .ordinary)
        let reader = ReaderWindow(session: WindowSession(scope: .ordinary), store: store)
        defer { reader.close() }
        await reader.openFile(file).value
        await reader.remember()?.value
        let document = try #require(reader.rememberedDocument)
        try FileManager.default.moveItem(at: root, to: moved)
        try Data([1]).write(to: root)
        func restore() throws {
            try FileManager.default.removeItem(at: root)
            try FileManager.default.moveItem(at: moved, to: root)
        }
        if !unavailable {
            try await reader.display.go(to: 1)
            try #require(await reader.display.progress.flush() == .failed)
            try restore()
        }
        let review = try #require(reader.requestRemoval(document))
        let token = try #require(reader.removal.prompt?.id)
        let sheet = NSHostingView(
            rootView: ForgetFile(removal: reader.removal, token: token)
                .environment(\.accessibilityEnabled, true)
                .frame(width: 480, height: 420)
                .background(.background))
        sheet.frame = scene.view.bounds
        scene.view.addSubview(sheet)
        func element(_ id: String) -> AnyObject? {
            sheet.accessibilityChildrenInNavigationOrder()?.first { $0.accessibilityIdentifier?() == id }
        }
        sheet.layoutSubtreeIfNeeded()
        #expect(reader.removal.state == .checking && element("forget.confirm") == nil)
        await review.value
        if unavailable {
            try restore()
        } else {
            try await scene.settle { element("forget.confirm") != nil }
            try #require(element("forget.confirm")?.accessibilityPerformPress?() == true)
        }
        let warning = unavailable ? "forget.unavailable" : "forget.unsaved"
        try await scene.settle { element(warning) != nil && element("forget.confirm") == nil }
        try await scene.settle { element("forget.cancel")?.isAccessibilityFocused?() == true }
        try scene.snapshot(unavailable ? "forget-unavailable" : "forget-unsaved", of: sheet)
        #expect(element("forget.cancel")?.accessibilityPerformPress?() == true)
        try await scene.settle { reader.removal.prompt == nil }
        #expect(reader.rememberedDocument == document)
        #expect(try await store.localItems(permit: reader.session.permit()).count == 1)
        if !unavailable {
            #expect(reader.hasPendingWrites)
            reader.retryWrite()
            #expect(await reader.finishWrites())
        }
    }
}

@Test(.hostedScene, arguments: [false, true]) @MainActor
func ordinarySceneRemovalShowsTheSpecificPDFAndAllowsRetryAfterAWriteFailure(changed: Bool) async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    for dark in [false, true] {
        let scene = OrdinaryScene(dark: dark, width: 480, height: 420)
        defer { scene.close() }
        let name = "The complete tables for tidal measurements and field observations in winter.pdf"
        let file = directory.appending(component: name)
        let root = directory.appending(component: UUID().uuidString)
        let moved = directory.appending(component: UUID().uuidString)
        let store = LibraryStore(root: root, scope: .ordinary)
        let reader = ReaderWindow(session: WindowSession(scope: .ordinary), store: store)
        defer { reader.close() }
        try ReferenceManual.pdf(.original).write(to: file)
        await reader.openFile(file).value
        await reader.remember()?.value
        if !changed { await reader.addBookmark()?.value }
        let document = try #require(reader.rememberedDocument)
        await reader.requestRemoval(document)?.value
        let token = try #require(reader.removal.prompt?.id)
        let sheet = NSHostingView(
            rootView: ForgetFile(removal: reader.removal, token: token)
                .environment(\.accessibilityEnabled, true)
                .frame(width: 480, height: 420)
                .background(.background))
        sheet.frame = scene.view.bounds
        scene.view.addSubview(sheet)
        func element(_ id: String) -> AnyObject? {
            sheet.accessibilityChildrenInNavigationOrder()?.first { $0.accessibilityIdentifier?() == id }
        }
        try await scene.settle { element("forget.confirm") != nil }
        let accessible = scene.window.convertToScreen(sheet.convert(sheet.bounds, to: nil))
        for id in ["forget.title", "forget.name", "forget.explanation", "forget.cancel", "forget.confirm"] {
            let item = try #require(element(id))
            let frame = try #require(item.accessibilityFrame?())
            #expect(accessible.contains(frame))
        }
        let label = try #require(element("forget.name"))
        let fullName: String? = label.accessibilityValue?()
        #expect(fullName == name)
        let warning: String? = element("forget.explanation")?.accessibilityValue?()
        let explanation = try #require(warning)
        #expect(explanation.contains("saved positions") && explanation.contains("delete"))
        #expect(!explanation.contains("bookmarks"))
        #expect(explanation.contains("every window") && explanation.contains("Finder"))
        let initial = try scene.snapshot("forget", of: sheet)
        try FileManager.default.moveItem(at: root, to: moved)
        try Data([1]).write(to: root)
        let confirm = try #require(element("forget.confirm"))
        #expect(confirm.accessibilityPerformPress?() == true)
        try await scene.settle { element("forget.failure") != nil }
        try await scene.settle { element("forget.cancel")?.isAccessibilityFocused?() == true }
        #expect(reader.display.reading?.document == document)
        let failed = try scene.snapshot("forget-failure", of: sheet)
        var changes = 0
        var a = [Int](repeating: 0, count: 4)
        var b = a
        for y in stride(from: 0, to: initial.pixelsHigh, by: 3) {
            for x in stride(from: 0, to: initial.pixelsWide, by: 3) {
                initial.getPixel(&a, atX: x, y: y)
                failed.getPixel(&b, atX: x, y: y)
                if abs(a[0] - b[0]) > 50 { changes += 1 }
            }
        }
        #expect(changes > 200)
        try FileManager.default.removeItem(at: root)
        try FileManager.default.moveItem(at: moved, to: root)
        if changed {
            try await reader.session.addBookmark(in: store)
        }
        let retry = try #require(element("forget.confirm"))
        #expect(retry.accessibilityLabel?() == "Try Again")
        #expect(retry.accessibilityPerformPress?() == true)
        if changed {
            try await scene.settle { element("forget.changed") != nil && element("forget.confirm") == nil }
            try await scene.settle { element("forget.cancel")?.isAccessibilityFocused?() == true }
            #expect(try await reader.session.bookmarks(in: store).count == 1)
            #expect(reader.rememberedDocument == document)
            try scene.snapshot("forget-changed", of: sheet)
            let cancel = try #require(element("forget.cancel"))
            #expect(cancel.accessibilityPerformPress?() == true)
            try await scene.settle { reader.removal.prompt == nil }
            continue
        }
        try await scene.settle { reader.removal.prompt == nil && reader.display.reading == nil }
        #expect(reader.localItems.isEmpty && FileManager.default.fileExists(atPath: file.path))
    }
}
