import CryptoKit
import Foundation
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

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
    try await reader.session.forgetLocal(document, in: store)
    await stale.value
    #expect(reader.localItems.isEmpty && welcome.localItems.isEmpty && peer.localItems.isEmpty)
    #expect(reader.display.reading == nil && peer.display.reading == nil)
    #expect(peer.finder.focus == nil && peer.finder.query.isEmpty && !peer.changes.isMonitoring)
    #expect(welcome.savedChange == nil && !welcome.canRetry && welcome.problem == nil)
    #expect(!peer.hasPendingWrites && !reader.hasPendingWrites)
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
    try await owner.session.forgetLocal(saved, in: store)
    let cleared = owner.localItems.isEmpty && peer.localItems.isEmpty && peer.session.isLocked
    #expect(cleared)
    #expect(ordinary.localItems.count == 1 && ordinary.display.reading != nil)
}
