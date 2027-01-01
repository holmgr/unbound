import CryptoKit
import Foundation
import Testing
import UnboundFixtures
import UnboundRendering

@testable import UnboundCore

@MainActor private final class LocateOwner: SessionAuthenticating {
    private let key = SymmetricKey(size: .bits256)
    func authenticate() async throws -> SymmetricKey { key }
    func cancel() {}
}

private enum LocateSource: CaseIterable, Sendable {
    case missing, removedWhileReading, changedOnReopen, changedOnFileOpen
}

private enum LocateChoice {
    case first, correction, fresh
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], LocateSource.allCases) @MainActor
private func firstLocatePreservesANewerPeerGrant(scope: Protection, source: LocateSource) async throws {
    try await checkConcurrentLocate(scope, source, .first)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], LocateSource.allCases) @MainActor
private func correctedLocatePreservesANewerPeerGrant(scope: Protection, source: LocateSource) async throws {
    try await checkConcurrentLocate(scope, source, .correction)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], LocateSource.allCases) @MainActor
private func freshLocateCanReplaceThePeerGrant(scope: Protection, source: LocateSource) async throws {
    try await checkConcurrentLocate(scope, source, .fresh)
}

@MainActor private func checkConcurrentLocate(
    _ scope: Protection, _ source: LocateSource, _ choice: LocateChoice
) async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let root = directory.appending(component: "Library")
    let store = LibraryStore(root: root, scope: scope)
    let owner = LocateOwner()
    let peer = WindowSession(scope: scope, authenticator: owner)
    let reader = ReaderWindow(session: WindowSession(scope: scope, authenticator: owner), store: store)
    defer {
        reader.close()
        peer.close()
    }
    if scope == .protected {
        try await peer.unlock()
        try await reader.session.unlock()
    }
    let files = LocalFiles()
    let initial = directory.appending(component: "Guide.pdf")
    let original = ReferenceManual.pdf(.original)
    try original.write(to: initial)
    try await peer.openFile(initial, using: files)
    let document = try await peer.rememberLocal(in: store, using: files)
    let grant = try peer.permit()
    let before = try await store.localFile(document, permit: grant)

    let changesEdition = source == .changedOnReopen || source == .changedOnFileOpen
    let peerFile = changesEdition ? initial : directory.appending(component: "Moved.pdf")
    if changesEdition {
        try ReferenceManual.pdf(.inserted).write(to: initial)
        if source == .changedOnFileOpen {
            await reader.openFile(initial).value
        } else {
            await reader.reopenLocal(document).value
        }
        try #require(reader.savedChange == .available)
    } else {
        if source == .removedWhileReading {
            await reader.reopenLocal(document).value
            try #require(reader.rememberedDocument == document)
        }
        try FileManager.default.removeItem(at: initial)
        if source == .removedWhileReading {
            await reader.changes.check()?.value
            try #require(reader.changes.notice == .removed)
        } else {
            await reader.reopenLocal(document).value
            try #require(reader.problem == .missing || reader.problem == .permission)
        }
        try original.write(to: peerFile)
    }
    try #require(reader.relinkTarget == document)
    if choice == .correction {
        let wrong = directory.appending(component: "Wrong.pdf")
        try ReferenceManual.pdf(.deleted).write(to: wrong)
        await reader.relink(document, to: wrong)?.value
        try #require(reader.problem == .differentFile && reader.relinkTarget == document)
    }

    // The peer commits after the recovery appeared, before the picker returns.
    if changesEdition {
        let offer = try #require(try await peer.replacement(using: files))
        try await peer.acceptReplacement(offer, using: files, resolution: .beginning)
    } else {
        try await peer.relinkLocal(document, to: peerFile, in: store, using: files)
    }
    let saved = try await store.localFile(document, permit: grant)
    try #require(saved.access != before.access && (saved.current != before.current) == changesEdition)
    // A digest check alone will accept these bytes in every case.
    let selected = directory.appending(component: "Selected.pdf")
    try FileManager.default.copyItem(at: peerFile, to: selected)
    if choice == .fresh {
        try FileManager.default.removeItem(at: peerFile)
        await reader.reopenLocal(document).value
        try #require(reader.problem == .missing || reader.problem == .permission)
        try #require(reader.relinkTarget == document)
    }
    await reader.relink(document, to: selected)?.value
    let cold = LibraryStore(root: root, scope: scope)
    let persisted = try await cold.localFile(document, permit: grant)
    #expect(persisted.current == saved.current)
    if choice == .fresh {
        let renewed = persisted.access != saved.access && persisted.name == selected.lastPathComponent
        #expect(renewed && reader.rememberedDocument == document && reader.problem == nil)
        #expect(reader.display.reading?.revision == saved.current)
    } else {
        let samePath = persisted.pathKey == saved.pathKey
        let sameBookmark = persisted.bookmark == saved.bookmark
        #expect(samePath)
        #expect(sameBookmark)
        #expect(persisted.access == saved.access)
        #expect(reader.problem == .savedAccessChanged)
        #expect(reader.relinkTarget == nil && !reader.canRetry)
        #expect(reader.savedChange == nil)
    }
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func locateUsesTheGrantInstalledByRememberAcceptanceAndEachRenewal(scope: Protection) async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = LibraryStore(root: directory.appending(component: "Library"), scope: scope)
    let session = WindowSession(scope: scope, authenticator: LocateOwner())
    let reader = ReaderWindow(session: session, store: store)
    defer { reader.close() }
    if scope == .protected { try await session.unlock() }
    let initial = directory.appending(component: "Guide.pdf")
    let original = ReferenceManual.pdf(.original)
    try original.write(to: initial)
    await reader.openFile(initial).value
    try #require(session.installedFileGeneration == nil)
    await reader.remember()?.value
    let document = try #require(reader.rememberedDocument)
    let grant = try session.permit()
    var current = try await store.localFile(document, permit: grant)
    try #require(session.installedFileGeneration == current.access)

    var file = initial
    func relocate(to name: String) async throws {
        let copy = directory.appending(component: name)
        try FileManager.default.copyItem(at: file, to: copy)
        try FileManager.default.removeItem(at: file)
        await reader.changes.check()?.value
        try #require(reader.relinkTarget == document)
        await reader.relink(document, to: copy)?.value
        let renewed = try await store.localFile(document, permit: grant)
        try #require(renewed.current == current.current && renewed.access != current.access)
        try #require(renewed.name == name && session.installedFileGeneration == renewed.access)
        try #require(reader.rememberedDocument == document && reader.problem == nil)
        file = copy
        current = renewed
    }
    try await relocate(to: "Moved.pdf")
    try ReferenceManual.pdf(.inserted).write(to: file)
    await reader.changes.check()?.value
    await reader.acceptChange(.beginning)?.value
    let accepted = try await store.localFile(document, permit: grant)
    try #require(accepted.access != current.access && accepted.current != current.current)
    try #require(session.installedFileGeneration == accepted.access)
    current = accepted
    try await relocate(to: "Accepted.pdf")
    try await relocate(to: "Moved Again.pdf")
    if scope == .protected {
        session.lock()
        #expect(session.installedFileGeneration == nil)
    }
}
