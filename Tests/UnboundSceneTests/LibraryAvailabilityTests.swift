import AppKit
import SwiftUI
import Testing
import UnboundFixtures
import UnboundRendering

@testable import UnboundCore
@testable import UnboundViews

@Test(.hostedScene) @MainActor
func libraryWaitsForBothListingsBeforePresentingAnEmptyState() async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let reader = ReaderWindow(
        session: WindowSession(scope: .ordinary), store: LibraryStore(root: root, scope: .ordinary))
    reader.showLibrary()
    let token = try #require(reader.libraryID)
    let host = ShieldedHost(dark: true) { LibraryPanel(reader: reader, token: token) }
    defer {
        reader.close()
        host.window.close()
    }
    try await host.settle { host.element("library.loading") != nil }
    #expect(host.element("library.empty") == nil && host.element("library.noMatches") == nil)
    #expect(host.element("library.results") == nil)
    await reader.checkLibrary()
    try await host.settle { host.element("library.empty") != nil }
    #expect(host.element("library.loading") == nil)
}

@Test(.hostedScene) @MainActor
func ordinarySceneLibrarySeparatesPartialListingsFromNoSearchResultsAndRetries() async throws {
    let fixture = try await PublisherScene.libraryCollection()
    defer { fixture.close() }
    let files = await fixture.store.files
    for dark in [false, true] {
        let scene = OrdinaryScene(dark: dark, width: 480, height: 420, client: fixture.client)
        defer { scene.close() }
        let reader = scene.reader
        try await scene.waitForRecentCovers()
        let permit = try reader.session.permit()
        let fault = UUID()
        try CatalogDatabase.transaction(files, .write, permit: permit) {
            try $0.put(Data([0]), id: fault, kind: .local)
        }
        await reader.checkLibrary()
        try await scene.settle {
            scene.element("library.retry") != nil
                && scene.documentValue("resume.link.0")?.contains("Page 412 of 700") == true
                && scene.documentValue("resume.link.3")?.contains("Pin paused") == true
        }
        #expect(scene.element("resume.file.1") == nil)
        try scene.checkVisibleButtons([
            "library.retry", "resume.all", "welcome.open", "welcome.link", "resume.link.0",
            "resume.link.1", "resume.link.2", "resume.link.3",
        ])
        try scene.snapshot("continue-partial-480")
        reader.showLibrary()
        try await scene.settle {
            scene.element("library.retry") != nil
                && scene.libraryValue("library.pinned.2")?.contains("Pin paused") == true
        }
        #expect(scene.libraryRow("library.open.0") == nil)
        #expect(scene.documentValue("library.results") == "4 PDFs shown")
        try scene.snapshot("library-partial-480")
        try #require(scene.element("library.filter.local")?.accessibilityPerformPress?() == true)
        try await scene.settle { reader.library.source == .local && scene.child(NSTableView.self) == nil }
        #expect(scene.element("library.noMatches") == nil && scene.element("library.empty") == nil)
        #expect(scene.element("library.partial") != nil && scene.element("library.results") == nil)
        let frame = try #require(scene.element("library.partial")?.accessibilityFrame?())
        let bitmap = try scene.snapshot("library-partial-local-480")
        try scene.checkInk(in: frame, against: bitmap, excludingLeading: 0, trailing: 0)
        try CatalogDatabase.transaction(files, .write, permit: permit) {
            try $0.remove(fault, kind: .local)
            try $0.put(Data([0]), id: fault)
        }
        try #require(scene.element("library.retry")?.accessibilityPerformPress?() == true)
        try await scene.settle {
            scene.element("library.retryLinks") != nil && scene.libraryRow("library.open.1") != nil
        }
        #expect(reader.library.source == .local && reader.library.results.count == 2)
        try #require(scene.element("library.filter.pinned")?.accessibilityPerformPress?() == true)
        try await scene.settle { reader.library.source == .pinned && scene.child(NSTableView.self) == nil }
        #expect(scene.element("library.noMatches") == nil && scene.element("library.partial") != nil)
        try CatalogDatabase.transaction(files, .write, permit: permit) { try $0.remove(fault) }
        try #require(scene.element("library.retryLinks")?.accessibilityPerformPress?() == true)
        try await scene.settle {
            scene.element("library.retryLinks") == nil && scene.child(NSTableView.self)?.numberOfRows == 3
        }
        #expect(
            scene.element("library.partial") == nil && scene.documentValue("library.results") == "3 results")
        #expect(fixture.server.requests.count == 4)
    }
}
