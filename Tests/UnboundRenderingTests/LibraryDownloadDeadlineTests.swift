import CryptoKit
import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore
@testable import UnboundRendering

@Test(.readerFixture) @MainActor
func libraryDownloadWithholdsFailedAndVisibleInspectionsBeforeTheIdleAlarm() async throws {
    let fixture = try await SavedReader([], scope: .protected, policy: "public")
    defer { fixture.close() }
    _ = try await fixture.save()
    let reader = try await fixture.cold()
    defer { reader.close() }
    let session = reader.session
    session.lock()
    let clock = FixtureWindowClock()
    let controller = WindowProtection(session: session, clock: clock, visible: { true }, cover: {})
    let protection = try #require(controller)
    await protection.unlock()?.value
    let grant = try session.permit()
    let library = reader.library
    let store = try #require(library.store)
    let file = fixture.root.appending(component: "Chart.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let files = LocalFiles()
    try await session.openFile(file, using: files)
    try await session.rememberLocal(in: store, using: files)
    await library.loadRecentFiles()
    let entry = try #require(library.linkedItems.first)
    let local = try #require(library.localItems.first)
    let status = LibraryDownload()
    let visible = LibraryDownload()
    let verified = LibraryDownload()
    let cover = LibraryDownload()
    do {
        // Deny the catalog read while the window still holds a valid listing.
        let lease = try PrivateLibraryLease(await store.files, exclusive: true)
        defer { withExtendedLifetime(lease) {} }
        await status.inspect(entry, in: library)
        await visible.inspectVisible(.link(entry), in: library)
    }
    await verified.inspectVisible(.link(entry), in: library)
    await cover.inspectVisible(.file(local), in: library)
    clock.advance(.seconds(299), deliver: false)
    try #require(status.failed && status.inspection == entry.inspection)
    try #require(visible.failed && visible.inspection == entry.inspection)
    try #require(verified.inspection == entry.inspection && verified.item != nil && verified.preview != nil)
    try #require(local.isAuthorized(by: grant))
    try #require(cover.inspection == RecentDocument.file(local).inspection && cover.preview != nil)

    clock.advance(.seconds(1), deliver: false)
    #expect(!status.failed)
    #expect(status.inspection == nil)
    #expect(!visible.failed)
    #expect(visible.inspection == nil)
    #expect(verified.inspection == nil)
    #expect(verified.item == nil && verified.preview == nil)
    #expect(cover.inspection == nil)
    #expect(cover.preview == nil)
    #expect(!local.isAuthorized(by: grant))
    #expect(protection.state == .unlocked && !session.isLocked)

    #expect(throws: ReadingError.locked) { _ = try session.permit() }
    await protection.unlock()?.value
    await library.loadRecentFiles()
    #expect(!local.isAuthorized(by: grant))
    #expect(try !local.isAuthorized(by: session.permit()))
    let fresh = try #require(library.linkedItems.first)
    try #require(fresh.inspection != entry.inspection)
    for row in [status, visible, verified, cover] {
        #expect(row.inspection == nil && !row.failed && row.item == nil && row.preview == nil)
    }
    // A delayed task can still hold the old listing after this window has unlocked.
    await visible.inspectVisible(.link(entry), in: library)
    await cover.inspectVisible(.file(local), in: library)
    #expect(visible.inspection == nil)
    #expect(cover.inspection == nil)

    await status.inspect(fresh, in: library)
    await verified.inspectVisible(.link(fresh), in: library)
    try #require(status.inspection == fresh.inspection && status.item?.canPin == true && !status.failed)
    try #require(verified.inspection == fresh.inspection && verified.preview != nil)
    await status.inspect(entry, in: library)
    await verified.inspectVisible(.link(entry), in: library)
    #expect(status.inspection == fresh.inspection && status.item?.canPin == true)
    #expect(verified.inspection == fresh.inspection && verified.preview != nil)
    #expect(fixture.server.requests.count == 1)
}

@MainActor private final class DownloadOwner: SessionAuthenticating {
    let key = SymmetricKey(size: .bits256)
    func authenticate() async throws -> SymmetricKey { key }
    func cancel() {}
}

@Test(.readerFixture, arguments: [Protection.protected, .ordinary]) @MainActor
func libraryDownloadRejectsAnotherWindowsLocalRowBeforeReplacingThePreview(scope: Protection) async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = LibraryStore(root: root, scope: scope)
    let owner = DownloadOwner()
    let session = WindowSession(scope: scope, authenticator: owner)
    let peer = WindowSession(scope: scope, authenticator: owner)
    defer {
        session.close()
        peer.close()
    }
    if scope == .protected {
        try await session.unlock()
        try await peer.unlock()
    }
    let file = root.appending(component: "Chart.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let files = LocalFiles()
    try await session.openFile(file, using: files)
    try await session.rememberLocal(in: store, using: files)
    let recovery = WindowRecovery(session: session, store: store)
    let library = WindowLibrary(session: session, store: store, recovery: recovery)
    await library.loadRecentFiles()
    let local = try #require(library.localItems.first)
    let other = try #require(try await store.localItems(permit: peer.permit()).first)
    try #require(local.id == other.id && local.lifetime === other.lifetime)
    let row = LibraryDownload()
    await row.inspectVisible(.file(local), in: library)
    try #require(row.preview != nil)
    let empty = LibraryDownload()
    await empty.inspectVisible(.file(other), in: library)
    #expect(empty.preview == nil)
    #expect(empty.inspection == nil)
    await row.inspectVisible(.file(other), in: library)
    #expect(row.preview != nil)
}

private enum RowAction: CaseIterable, Sendable {
    case resume, library, recent
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], RowAction.allCases) @MainActor
private func openingALocalRowRequiresItsIssuingWindow(scope: Protection, action: RowAction) async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = LibraryStore(root: root, scope: scope)
    let owner = DownloadOwner()
    let first = WindowSession(scope: scope, authenticator: owner)
    let second = WindowSession(scope: scope, authenticator: owner)
    let reader = ReaderWindow(session: second, store: store)
    defer {
        reader.close()
        first.close()
    }
    if scope == .protected {
        try await first.unlock()
        try await second.unlock()
    }
    let file = root.appending(component: "Chart.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let files = LocalFiles()
    try await first.openFile(file, using: files)
    try await first.rememberLocal(in: store, using: files)
    let foreign = try #require(try await store.localItems(permit: first.permit()).first)
    await reader.checkLibrary()
    let own = try #require(reader.localItems.first)
    try #require(own.id == foreign.id && own.lifetime === foreign.lifetime)
    try #require(reader.library.contains(own))
    #expect(!reader.library.contains(foreign))

    if action == .library { reader.showLibrary() }
    let token = reader.libraryID
    func open(_ file: RememberedFile) -> Task<Void, Never>? {
        if action == .recent { return reader.openRecent(.file(file)) }
        return reader.openDocument(.file(file), from: token)
    }
    let attempt = open(foreign)
    #expect(attempt == nil && !reader.isOpening && reader.libraryID == token)
    if let attempt {
        await attempt.value
        return
    }
    if action == .recent && scope == .protected {
        #expect(open(own) == nil)
    } else {
        try await #require(open(own)).value
        #expect(reader.display.reading?.document == own.id && reader.problem == nil)
    }
}
