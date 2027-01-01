import AppKit
import SwiftUI
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@testable import UnboundViews

@Test(.hostedScene) @MainActor
func ordinarySceneChecksOfflineAvailabilityAtMinimumSize() async throws {
    let fixture = try await LibraryCollection()
    defer { fixture.close() }
    for dark in [false, true] {
        let scene = OrdinaryScene(dark: dark, width: 480, height: 420, client: fixture.client)
        defer { scene.close() }
        let reader = scene.reader
        let library = reader.library
        try await scene.settle { library.pinnedLinks.count == 3 && !library.isLoading }
        reader.showLibrary()
        let token = try #require(reader.libraryID)
        try #require(reader.browse(.filter(.local), from: token))
        try #require(reader.browse(.search("Station"), from: token))
        try await scene.settle { scene.element("library.checkOffline") != nil }
        try #require(scene.element("library.checkOffline")?.accessibilityPerformPress?() == true)
        try await scene.settle { scene.element("offline.summary") != nil }
        #expect(library.offlineCheck.results.count == 3)
        let summary = try #require(scene.element("offline.summary"))
        #expect(summary.accessibilityLabel?()?.contains("Ready offline 2") == true)
        #expect(summary.accessibilityLabel?()?.contains("connection required 1") == true)
        let available = scene.window.convertToScreen(scene.view.convert(scene.view.bounds, to: nil))
        for id in ["offline.title", "offline.summary", "offline.retry", "offline.back"] {
            let frame = try #require(scene.element(id)?.accessibilityFrame?())
            #expect(available.contains(frame) && !frame.isEmpty)
        }
        try #require(scene.listRow("offline.manage.0", whenOpen: "offline.back") != nil)
        try scene.snapshot("offline-availability-480")
        if dark {
            try await scene.settle {
                scene.element("offline.back")?.isAccessibilityFocused?() == true
            }
            try scene.pressLibraryKey(.tab)
            try await scene.settle { scene.window.firstResponder === scene.child(NSTableView.self) }
            try scene.pressLibraryKey(.down)
            try await scene.waitForSelectedRow(0)
            try scene.pressLibraryKey(.enter)
        } else {
            try #require(
                scene.listRow("offline.manage.0", whenOpen: "offline.back")?.accessibilityPerformPress?()
                    == true)
        }
        try await scene.settle { scene.element("manage.back") != nil }
        #expect(reader.management.entry?.host == "lab.example.com")
        try scene.pressLibraryKey(.escape)
        try await scene.settle { scene.element("offline.summary") != nil }

        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        try await scene.settle { scene.element("offline.message") != nil }
        #expect(scene.element("offline.summary") == nil && library.offlineCheck.phase == .outdated)
        try #require(scene.element("offline.retry")?.accessibilityPerformPress?() == true)
        try await scene.settle { scene.element("offline.summary") != nil }
        try scene.pressLibraryKey(.escape)
        try await scene.settle {
            scene.element("library.checkOffline")?.isAccessibilityFocused?() == true
        }
        #expect(reader.libraryID == token && library.offlineCheck.phase == .idle)
        #expect(library.source == .local && library.query == "Station")
        #expect(fixture.server.requests.count == 4)
    }
}

@Test(.hostedScene) @MainActor
func privateOfflineAvailabilityClearsTheMountedAccessibilityTreeOnLock() async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let server = try await LocalPublisher.start([.init(200, body: ReferenceManual.pdf(.original))])
    defer { server.stop() }
    let store = LibraryStore(root: root, scope: .protected)
    let session = WindowSession(scope: .protected, authenticator: SceneOwner())
    let client = LinkedLibrary(store: store, route: server.route)
    let reader = ReaderWindow(session: session, client: client)
    defer { reader.close() }
    let clock = FixtureWindowClock()
    let protection = WindowProtection(session: session, clock: clock, visible: { true }, cover: {})
    let controller = try #require(protection)
    await controller.unlock()?.value
    let saved = try await session.openLink(
        PublisherURL("https://manuals.example.com/current"), using: client, updates: .manualOnly)
    _ = try await store.pin(saved.reading.document, enabled: true, permit: session.permit())
    await reader.checkLibrary()
    reader.showLibrary()
    let token = try #require(reader.libraryID)
    let host = ShieldedHost(dark: true) {
        if let token = reader.libraryID { LibraryPanel(reader: reader, token: token) }
    }
    defer { host.window.close() }
    try await host.settle { host.element("library.checkOffline") != nil }
    try #require(host.press("library.checkOffline"))
    try await host.settle { reader.library.offlineCheck.phase == .finished }
    try await host.settle { host.element("offline.summary") != nil }
    try #require(host.element("offline.manage.0") != nil)
    let summary = try #require(host.element("offline.summary"))
    let row = try #require(host.element("offline.status.0"))
    let visibleSummary: Any? = summary.accessibilityValue?()
    let visibleRow: Any? = row.accessibilityValue?()
    #expect((visibleSummary as? String)?.contains("Ready offline 1") == true)
    #expect((visibleRow as? String)?.contains("Offline copy") == true)
    let storage = try #require(reader.manageStorage(from: token))
    let coveredSummary: Any? = summary.accessibilityValue?()
    let coveredRow: Any? = row.accessibilityValue?()
    #expect(coveredSummary == nil && coveredRow == nil)
    try await host.settle { host.element("storage.title") != nil && host.element("offline.summary") == nil }
    #expect(reader.storage.back(storage))
    try await host.settle { host.element("offline.summary") != nil }
    let refreshedSummary = try #require(host.element("offline.summary"))
    let refreshedRow = try #require(host.element("offline.status.0"))
    clock.advance(.seconds(300), deliver: false)
    #expect(!session.isLocked)
    let hiddenSummary: Any? = refreshedSummary.accessibilityValue?()
    let hiddenRow: Any? = refreshedRow.accessibilityValue?()
    #expect(hiddenSummary == nil && hiddenRow == nil)
    session.lock()
    try await host.settle {
        host.element("offline.summary") == nil && host.element("offline.manage.0") == nil
            && host.element("offline.title") == nil
    }
    #expect(reader.library.offlineCheck.results.isEmpty && server.requests.count == 1)
}
