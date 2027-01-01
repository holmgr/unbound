import CryptoKit
import Foundation
import Observation
import Testing
import UnboundCore
import UnboundFixtures

@testable import UnboundRendering

@MainActor private final class ShelfOwner: SessionAuthenticating {
    let key = SymmetricKey(size: .bits256)
    func authenticate() async throws -> SymmetricKey { key }
    func cancel() {}
}

@MainActor private func listed(_ id: UUID, by reader: ReaderWindow) async throws {
    let deadline = ContinuousClock.now.advanced(by: .seconds(2))
    while !reader.localItems.contains(where: { $0.id == id }) {
        try #require(ContinuousClock.now < deadline)
        try await Task.sleep(for: .milliseconds(10))
    }
}

@Test @MainActor
func readerLibraryChangesRefreshOtherReadersAndClearForgottenRetriesAndChoices() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = LibraryStore(root: directory.appending(component: "library"), scope: .ordinary)
    let file = directory.appending(component: "Shore.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let reader = ReaderWindow(session: WindowSession(scope: .ordinary), store: store)
    let peer = ReaderWindow(session: WindowSession(scope: .ordinary), store: store)
    let welcome = ReaderWindow(session: WindowSession(scope: .ordinary), store: store)
    defer {
        reader.close()
        peer.close()
        welcome.close()
    }
    await reader.openFile(file).value
    await reader.remember()?.value
    let document = try #require(reader.display.progress.document)
    try await listed(document, by: peer)
    try await listed(document, by: welcome)
    await peer.reopenLocal(document).value
    try peer.finder.begin()
    try peer.finder.edit("Tides")
    try ReferenceManual.pdf(.duplicated).write(to: file)
    await welcome.reopenLocal(document).value
    #expect(welcome.savedChange == .available && welcome.canRetry)
    let stale = Task { try? await peer.refreshFiles() }
    try await reader.session.confirmRemoval(reader.session.reviewLocalRemoval(document, in: store))
    await stale.value
    #expect(reader.localItems.isEmpty && welcome.localItems.isEmpty && peer.localItems.isEmpty)
    #expect(reader.display.reading == nil && peer.display.reading == nil)
    #expect(peer.finder.focus == nil && peer.finder.query.isEmpty && !peer.changes.isMonitoring)
    #expect(welcome.savedChange == nil && !welcome.canRetry && welcome.problem == nil)
    #expect(!peer.hasPendingWrites && !reader.hasPendingWrites)
}

@Test(arguments: [false, true]) @MainActor
func readerLibraryKeepsFirstAndRelinkedListingsWhenAPeerForgetsAnotherFile(relink: Bool) async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = LibraryStore(root: root.appending(component: "library"), scope: .ordinary)
    let writer = ReaderWindow(session: WindowSession(scope: .ordinary), store: store)
    defer { writer.close() }
    for index in 1...2 {
        let url = root.appending(component: "Survey \(index).pdf")
        try ReferenceManual.pdf(.original).write(to: url)
        await writer.openFile(url).value
        await writer.remember()?.value
    }
    try #require(writer.localItems.count == 2)
    let removed = writer.localItems[0].id
    let survivor = writer.localItems[1].id
    let reader = ReaderWindow(session: WindowSession(scope: .ordinary), store: store)
    defer { reader.close() }
    let library = reader.library
    let renamed = root.appending(component: "Renamed.pdf")
    if relink {
        await reader.loadRecentFiles()
        let prior = try #require(reader.localItems.first { $0.id == survivor })
        try ReferenceManual.pdf(.original).write(to: renamed)
        // The relinking window is excluded from notifications and reloads after opening.
        try await reader.session.relinkLocal(survivor, to: renamed, in: store, using: LocalFiles())
        #expect(!library.contains(prior))
    }
    reader.showLibrary()
    try await library.loadRecentFiles {
        if !relink { try #require(library.isLoading && library.results.isEmpty) }
        try await writer.session.confirmRemoval(writer.session.reviewLocalRemoval(removed, in: store))
        if !relink { #expect(library.count(.local) == nil) }
    }
    #expect(!library.isLoading && !library.filesUnavailable)
    #expect(library.results.map(\.id) == [survivor] && library.count(.local) == 1)
    #expect(reader.menuRecents.map(\.id) == [survivor])
    let current = try #require(reader.localItems.first)
    #expect(library.contains(current))
    if relink { #expect(current.name == renamed.lastPathComponent) }
}

@Test @MainActor
func readerLibraryNeverPublishesSavedMetadataAcrossRemovalOrReauthorization() async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = LibraryStore(root: root.appending(component: "library"), scope: .protected)
    let owner = ShelfOwner()
    let writer = ReaderWindow(session: WindowSession(scope: .protected, authenticator: owner), store: store)
    let reader = ReaderWindow(session: WindowSession(scope: .protected, authenticator: owner), store: store)
    defer {
        writer.close()
        reader.close()
    }
    try await writer.session.unlock()
    for index in 1...2 {
        let url = root.appending(component: "Survey \(index).pdf")
        try ReferenceManual.pdf(.original).write(to: url)
        await writer.openFile(url).value
        await writer.remember()?.value
    }
    try await reader.session.unlock()
    await reader.checkLibrary()
    let library = reader.library
    try #require(library.results.count == 2)
    let removed = library.results[0]
    let remaining = library.results[1]
    reader.showLibrary()
    let token = try #require(reader.libraryID)
    try #require(reader.browse(.search("survey"), from: token))
    try #require(reader.browse(.select(removed.id), from: token))

    try await library.loadRecentFiles {
        try await writer.session.confirmRemoval(writer.session.reviewLocalRemoval(removed.id, in: store))
        #expect(library.results.map(\.id) == [remaining.id])
    }
    #expect(library.results.map(\.id) == [remaining.id] && library.count(.local) == 1)
    #expect(library.selected(in: library.results) == remaining.id)
    #expect(reader.openDocument(removed, from: token) == nil)

    try await library.loadRecentFiles {
        reader.session.lock()
        #expect(library.results.isEmpty && library.recents.isEmpty && library.query.isEmpty)
        try await reader.session.unlock()
    }
    try #require(!reader.session.isLocked && reader.libraryID == nil)
    #expect(!library.hasSelection && library.query.isEmpty && library.isLoading)
    #expect(library.count(.all) == nil && library.recents.isEmpty && library.localItems.isEmpty)
    #expect(remaining.displayName.isEmpty && remaining.position == nil)
    await reader.checkLibrary()
    #expect(library.results.map(\.id) == [remaining.id] && library.count(.all) == 1)
    #expect(!library.hasSelection && reader.openDocument(remaining) == nil)
}

@Test @MainActor
func readerLibraryChangesDoNotCrossAnAuthorizationBoundaryOrReviveALockedList() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let root = directory.appending(component: "library")
    let store = LibraryStore(root: root, scope: .protected)
    let ordinaryStore = LibraryStore(root: root, scope: .ordinary)
    let file = directory.appending(component: UUID().uuidString + ".pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let credentials = ShelfOwner()
    let owner = ReaderWindow(
        session: WindowSession(scope: .protected, authenticator: credentials), store: store)
    let peer = ReaderWindow(
        session: WindowSession(scope: .protected, authenticator: credentials), store: store)
    let ordinary = ReaderWindow(session: WindowSession(scope: .ordinary), store: ordinaryStore)
    defer {
        owner.close()
        peer.close()
        ordinary.close()
    }
    try await owner.session.unlock()
    await ordinary.openFile(file).value
    await ordinary.remember()?.value
    await owner.openFile(file).value
    await owner.remember()?.value
    let privateID = owner.display.progress.document
    let saved = try #require(privateID)
    let isolated =
        peer.localItems.isEmpty && ordinary.localItems.count == 1
        && ordinary.display.progress.document != saved
    #expect(isolated)
    try await peer.session.unlock()
    await peer.loadRecentFiles()
    try await listed(saved, by: peer)
    peer.session.lock()
    try await owner.session.confirmRemoval(owner.session.reviewLocalRemoval(saved, in: store))
    let cleared = owner.localItems.isEmpty && peer.localItems.isEmpty && peer.session.isLocked
    #expect(cleared)
    #expect(ordinary.localItems.count == 1 && ordinary.display.reading != nil)
}

@Test @MainActor
func readerLibraryKeepsCurrentRowsOnUnavailableStorageAndRetiresControlsAtLock() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: UUID().uuidString + ".pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let root = directory.appending(component: "library")
    let backup = directory.appending(component: "backup")
    let store = LibraryStore(root: root, scope: .protected)
    let reader = ReaderWindow(
        session: WindowSession(scope: .protected, authenticator: ShelfOwner()), store: store)
    defer { reader.close() }
    reader.showLibrary()
    #expect(reader.libraryID == nil)
    try await reader.session.unlock()
    await reader.openFile(file).value
    await reader.remember()?.value
    let document = try #require(reader.display.progress.document)
    reader.showLibrary()
    let token = try #require(reader.libraryID)
    _ = try #require(reader.requestRemoval(document))
    #expect(!reader.dismissLibrary(token))
    reader.removal.cancel()
    try FileManager.default.moveItem(at: root, to: backup)
    try Data([0]).write(to: root)
    await reader.loadRecentFiles()
    #expect(reader.filesUnavailable && reader.localItems.first?.id == document)
    #expect(reader.libraryID == token)
    try FileManager.default.removeItem(at: root)
    try FileManager.default.moveItem(at: backup, to: root)
    await reader.loadRecentFiles()
    #expect(!reader.filesUnavailable && reader.localItems.first?.id == document)
    reader.session.lock()
    #expect(reader.localItems.isEmpty && !reader.filesUnavailable && reader.libraryID == nil)
    try await reader.session.unlock()
    await reader.loadRecentFiles()
    reader.showLibrary()
    let fresh = try #require(reader.libraryID)
    #expect(!reader.dismissLibrary(token) && fresh != token)
    #expect(reader.dismissLibrary(fresh))
    #expect(reader.localItems.first?.id == document)
    reader.close()
    #expect(reader.localItems.isEmpty)
}

@Test @MainActor
func readerLibraryClearsTheUnavailableBannerOnlyAfterBothListingsRecover() async throws {
    let path = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: path) }
    try Data([0]).write(to: path)
    let reader = ReaderWindow(
        session: WindowSession(scope: .ordinary), store: LibraryStore(root: path, scope: .ordinary))
    defer { reader.close() }
    await reader.loadRecentFiles()
    try #require(reader.filesUnavailable && reader.library.linksUnavailable)
    try FileManager.default.removeItem(at: path)
    // The retry button disappears on the local-list notification. At that
    // point a successful empty library must not expose a second error panel.
    withObservationTracking {
        _ = reader.filesUnavailable
    } onChange: {
        MainActor.assumeIsolated {
            #expect(!reader.library.linksUnavailable)
        }
    }
    await reader.loadRecentFiles()
    #expect(!reader.filesUnavailable && !reader.library.linksUnavailable && reader.library.recents.isEmpty)
}
