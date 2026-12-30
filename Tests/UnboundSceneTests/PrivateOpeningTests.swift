import AppKit
import SwiftUI
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@testable import UnboundViews

@Test @MainActor
func privateOpeningRequiresTheCorrectWindowAndSurvivesOnlyUntilFirstUseOrClose() async throws {
    let requests = PrivateRequests()
    let id = requests.reserve(.choosePDF)
    let session = WindowSession(scope: .protected, id: id, authenticator: SceneOwner())
    let other = WindowSession(scope: .protected, authenticator: SceneOwner())
    let candidate = WindowProtection(session: session, visible: { true }, cover: {})
    let second = WindowProtection(session: other, visible: { true }, cover: {})
    let protected = try #require(candidate)
    let peer = try #require(second)
    await peer.unlock()?.value
    let wrong = try other.permit()
    #expect(requests.consume(for: peer, authorizedBy: wrong) == nil)
    #expect(requests.consume(for: protected, authorizedBy: wrong) == nil)
    await protected.unlock()?.value
    let old = try session.permit()
    #expect(requests.consume(for: protected, authorizedBy: wrong) == nil)
    protected.lock()
    #expect(requests.consume(for: protected, authorizedBy: old) == nil)
    await protected.unlock()?.value
    let grant = try session.permit()
    #expect(requests.consume(for: protected, authorizedBy: old) == nil)
    #expect(PrivateRequests().consume(for: protected, authorizedBy: grant) == nil)
    #expect(requests.consume(for: protected, authorizedBy: grant) == .choosePDF)
    #expect(requests.consume(for: protected, authorizedBy: grant) == nil)
    let closed = requests.reserve(.choosePDF)
    requests.discard(closed)
    let late = WindowSession(scope: .protected, id: closed, authenticator: SceneOwner())
    let last = WindowProtection(session: late, visible: { true }, cover: {})
    let final = try #require(last)
    await final.unlock()?.value
    let unused = try late.permit()
    #expect(requests.consume(for: final, authorizedBy: unused) == nil)
}

@Test @MainActor
func privateOpeningAsksForTheAddressOnlyAfterTheRequestedWindowIsFocusedAndAuthorized() async throws {
    let requests = PrivateRequests()
    let id = requests.reserve(.enterAddress)
    let session = WindowSession(scope: .protected, id: id, authenticator: SceneOwner())
    let candidate = WindowProtection(session: session, visible: { true }, cover: {})
    let protection = try #require(candidate)
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let book = PrivateReading(
        protection: protection, surface: PrivateWindowSurface(),
        store: LibraryStore(root: root, scope: .protected))
    let reader = book.reader
    defer { reader.close() }
    #expect(reader.linkDraft == nil && session.isLocked)
    await protection.unlock()?.value
    let stale = try session.permit()
    protection.lock()
    reader.checkFocus { true }
    requests.deliver(to: book, authorizedBy: stale)
    #expect(reader.linkDraft == nil)
    await protection.unlock()?.value
    let current = try session.permit()
    requests.deliver(to: book, authorizedBy: stale)
    #expect(reader.linkDraft == nil)
    reader.checkFocus { false }
    requests.deliver(to: book, authorizedBy: current)
    #expect(reader.linkDraft == nil)
    reader.checkFocus { true }
    requests.deliver(to: book, authorizedBy: current)
    let prompt = try #require(reader.linkDraft)
    #expect(prompt.text.isEmpty && prompt.host == nil && !reader.isOpening)
    try prompt.edit("https://manuals.example.com/book")
    protection.lock()
    #expect(prompt.text.isEmpty && reader.linkDraft == nil)
    await protection.unlock()?.value
    requests.deliver(to: book, authorizedBy: try session.permit())
    #expect(reader.linkDraft == nil)
    #expect(!FileManager.default.fileExists(atPath: root.path))
}

@Test(.hostedScene) @MainActor
func privateOpeningBuildsALockedWindowOnlyForProtectedStorage() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let id = UUID()
    let ordinary = LibraryStore(root: folder, scope: .ordinary)
    #expect(PrivateReading.make(id: id, store: ordinary) == nil)
    let store = LibraryStore(root: folder, scope: .protected)
    let book = try #require(PrivateReading.make(id: id, store: store))
    let reader = book.reader
    #expect(reader.session.id == id && reader.session.scope == .protected)
    #expect(reader.session.isLocked && book.protection.state == .locked())
    #expect(book.protection.unlock() == nil && !reader.canPresentFilePanel)
    let windows = PrivateWindows(
        application: NotificationCenter(), workspace: NotificationCenter(),
        distributed: NotificationCenter())
    let host = ShieldedHost(dark: true) {
        PrivateReader(reading: book, windows: windows, restoration: .constant(nil))
    }
    defer {
        reader.close()
        host.window.close()
    }
    try await host.settle { host.element("private.unlock") != nil }
    #expect(book.surface.window === host.window && !book.surface.visible)
    #expect(host.window.title == "Private Window")
    #expect(!FileManager.default.fileExists(atPath: folder.path))
}

@Test @MainActor
func privateOpeningKeepsPrivateNamesOutOfTheFileMenuAndRejectsAnUnfocusedPicker() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let manual = folder.appending(component: UUID().uuidString + ".pdf")
    try ReferenceManual.pdf(.original).write(to: manual)
    for scope in [Protection.ordinary, .protected] {
        let session = WindowSession(scope: scope, authenticator: SceneOwner())
        let reader = ReaderWindow(session: session, store: LibraryStore(root: folder, scope: scope))
        defer { reader.close() }
        try await session.unlock()
        reader.checkFocus { false }
        #expect(reader.canPresentFilePanel == (scope == .ordinary))
        reader.checkFocus { true }
        #expect(reader.canPresentFilePanel)
        await reader.openFile(manual).value
        await reader.remember()?.value
        try #require(reader.localItems.count == 1)
        #expect(reader.menuFiles.count == (scope == .ordinary ? 1 : 0))
        session.close()
        #expect(!reader.canPresentFilePanel)
    }
}

@Test(.hostedScene) @MainActor
func openRecentMenuDisplaysOrdinaryPublishersAndNeverListsPrivateSources() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    for scope in [Protection.ordinary, .protected] {
        let marker = UUID()
        let server = try await LocalPublisher.start([
            .init(200, headers: ["Cache-Control": "public"], body: ReferenceManual.pdf(.original))
        ])
        defer { server.stop() }
        let store = LibraryStore(root: directory, scope: scope)
        let session = WindowSession(scope: scope, authenticator: SceneOwner())
        let reader = ReaderWindow(session: session, client: LinkedLibrary(store: store, route: server.route))
        defer { reader.close() }
        if scope == .protected { try await session.unlock() }
        let draft = try #require(
            reader.enterLink("https://manuals.example.com/current?personal=\(marker.uuidString)"))
        try draft.choose(.manualOnly)
        await reader.submitLink(draft)?.value
        #expect(await reader.finishWrites())
        let document = try #require(reader.display.reading?.document)
        let file = directory.appending(component: "Local.pdf")
        try ReferenceManual.pdf(.deleted).write(to: file)
        await reader.openFile(file).value
        await reader.remember()?.value
        await reader.loadRecentFiles()
        try #require(reader.library.recents.count == 2)
        let host = ShieldedHost(dark: scope == .protected) { VStack { RecentMenuItems(reader: reader) } }
        defer { host.window.close() }
        #expect(!host.exposes(marker))
        if scope == .protected {
            #expect(host.element("recent.open.0") == nil && host.element("recent.open.1") == nil)
            session.lock()
            #expect(host.element("recent.open.0") == nil)
        } else {
            try #require(host.element("recent.open.1") != nil)
            let local = try #require(host.element("recent.open.0"))
            #expect(local.accessibilityLabel?() == "Local.pdf")
            let link = try #require(host.element("recent.open.1"))
            #expect(link.accessibilityLabel?() == "A Field Guide to Tides — manuals.example.com")
            #expect(link.accessibilityRole?() == .button)
            #expect(host.fits("recent.open.1"))
            try #require(host.press("recent.open.1"))
            try await host.settle { reader.display.reading?.document == document }
            #expect(reader.problem == nil)
        }
        #expect(server.requests.count == 1)
    }
}

@Test @MainActor
func privateOpeningWithdrawsMenuCommandsAndRejectsLateDelivery() async throws {
    let requests = PrivateRequests()
    let id = requests.reserve(.enterAddress)
    let clock = FixtureWindowClock()
    let session = WindowSession(scope: .protected, id: id, authenticator: SceneOwner())
    let controller = WindowProtection(session: session, clock: clock, visible: { true }, cover: {})
    let protection = try #require(controller)
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let book = PrivateReading(
        protection: protection, surface: PrivateWindowSurface(),
        store: LibraryStore(root: root, scope: .protected))
    let reader = book.reader
    defer { reader.close() }
    reader.checkFocus { true }
    await protection.unlock()?.value
    let grant = try session.permit()
    clock.advance(.seconds(299), deliver: false)
    try #require(reader.canPresentFilePanel && reader.canShowLibrary)
    clock.advance(.seconds(1), deliver: false)
    let openEnabled = reader.canPresentFilePanel
    let libraryEnabled = reader.canShowLibrary
    #expect(!openEnabled && !libraryEnabled)
    #expect(protection.state == .unlocked)
    requests.deliver(to: book, authorizedBy: grant)
    #expect(reader.linkDraft == nil && reader.libraryID == nil)
    #expect(protection.state == .locked())
    #expect(!FileManager.default.fileExists(atPath: root.path))
}
