import CryptoKit
import Foundation
import Testing
import UnboundCore
import UnboundFixtures

@testable import UnboundRendering

@MainActor private final class RestorationOwner: SessionAuthenticating {
    let key = SymmetricKey(size: .bits256)
    func authenticate() async throws -> SymmetricKey { key }
    func cancel() {}
}

@Test @MainActor
func readerRestoreFollowsTheLastOpenedFileWithoutRequiringAPageTurn() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = LibraryStore(root: directory.appending(component: "store"), scope: .ordinary)
    let one = directory.appending(component: "One.pdf")
    let two = directory.appending(component: "Two.pdf")
    try ReferenceManual.pdf(.original).write(to: one)
    try ReferenceManual.pdf(.inserted).write(to: two)
    let initial = ReaderWindow(session: WindowSession(scope: .ordinary), store: store)
    let window = initial.session.id
    await initial.openFile(one).value
    try await initial.display.go(to: 2)
    await initial.remember()?.value
    let first = try #require(initial.display.progress.document)
    await initial.openFile(two).value
    await initial.remember()?.value
    let second = try #require(initial.display.progress.document)
    #expect(first != second)
    await initial.reopenLocal(first).value
    #expect(try await initial.session.destination(in: store) == .local(first))
    initial.close()
    let fresh = ReaderWindow(session: WindowSession(scope: .ordinary, id: window), store: store)
    defer { fresh.close() }
    #expect(fresh.restoreWindow(UUID()) == nil)
    await fresh.restoreWindow(window)?.value
    #expect(fresh.display.progress.document == first)
    #expect(fresh.display.reading?.anchor.page == 2)
    #expect(fresh.restoreWindow(window) == nil)
    await fresh.openFile(two).value
    #expect(try await fresh.session.destination(in: store) == .local(second))
}

@Test @MainActor
func readerRestoreYieldsToANewSelectionAndKeepsRelinkForTheRightWindow() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = LibraryStore(root: directory.appending(component: "store"), scope: .ordinary)
    let file = directory.appending(component: "Book.pdf")
    let selected = directory.appending(component: "New.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    try ReferenceManual.pdf(.inserted).write(to: selected)
    let original = ReaderWindow(session: WindowSession(scope: .ordinary), store: store)
    let id = original.session.id
    await original.openFile(file).value
    await original.remember()?.value
    let document = try #require(original.display.progress.document)
    original.close()
    try FileManager.default.removeItem(at: file)
    let resumed = ReaderWindow(session: WindowSession(scope: .ordinary, id: id), store: store)
    defer { resumed.close() }
    await resumed.restoreWindow(id)?.value
    #expect(resumed.relinkTarget == document)
    resumed.dismissProblem()
    let pending = resumed.restoreWindow(id)
    let chosen = resumed.openFile(selected)
    #expect(resumed.restoreWindow(id) == nil)
    await chosen.value
    await pending?.value
    #expect(resumed.display.fileName == "New.pdf" && resumed.problem == nil)
    #expect(resumed.display.progress.status == .inactive)
}

@Test @MainActor
func readerRestoreNeverOpensBeforePrivateAuthenticationAndKeepsTheWindowAnchor() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = LibraryStore(root: directory.appending(component: "store"), scope: .protected)
    let file = directory.appending(component: "Manual.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let identity = RestorationOwner()
    let reader = ReaderWindow(
        session: WindowSession(scope: .protected, authenticator: identity), store: store)
    defer { reader.close() }
    try await reader.session.unlock()
    await reader.openFile(file).value
    await reader.remember()?.value
    let id = reader.session.id
    try await reader.display.go(to: 1, mode: .original)
    #expect(await reader.finishWrites())
    reader.session.lock()
    #expect(reader.restoreWindow(id) == nil)
    #expect(reader.display.reading == nil && reader.problem == nil)
    try await reader.session.unlock()
    await reader.restoreWindow(id)?.value
    let same = reader.display.reading?.anchor.page == 1 && reader.display.reading?.mode == .original
    #expect(same)
    #expect(reader.display.fileName == nil)
    reader.session.lock()
    #expect(reader.display.reading == nil)
}
