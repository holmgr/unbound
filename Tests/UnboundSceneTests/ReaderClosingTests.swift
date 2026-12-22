import CryptoKit
import Foundation
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@testable import UnboundViews

@MainActor private final class ClosingOwner: SessionAuthenticating {
    let key = SymmetricKey(size: .bits256)
    func authenticate() async throws -> SymmetricKey { key }
    func cancel() {}
}

@MainActor private final class ClosingFixture {
    let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let reader: ReaderWindow
    let store: LibraryStore
    let root: URL
    let other: URL
    init(scope: Protection = .ordinary) async throws {
        root = folder.appending(component: "store")
        other = folder.appending(component: "aside")
        store = LibraryStore(root: root, scope: scope)
        reader = ReaderWindow(
            session: WindowSession(scope: scope, authenticator: ClosingOwner()), store: store)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let file = folder.appending(component: "Weather.pdf")
        try ReferenceManual.pdf(.original).write(to: file)
        if scope == .protected { try await reader.session.unlock() }
        await reader.openFile(file).value
        reader.checkFocus { true }
    }
    func blockStorage() throws {
        try FileManager.default.moveItem(at: root, to: other)
        try Data([0]).write(to: root)
    }
    func restoreStorage() throws {
        guard try Data(contentsOf: root) == Data([0]) else { throw CocoaError(.fileReadCorruptFile) }
        try FileManager.default.removeItem(at: root)
        try FileManager.default.moveItem(at: other, to: root)
    }
    func remove() {
        reader.close()
        try? FileManager.default.removeItem(at: folder)
    }
    func savedPage() async throws -> Int {
        let session = WindowSession(scope: .ordinary)
        let store = LibraryStore(root: root, scope: .ordinary)
        let items = try await store.localItems(permit: session.permit())
        let document = try #require(items.first?.id)
        return try await session.reopenLocal(document, from: store, using: LocalFiles()).anchor.page
    }
}

@Test @MainActor
func readerClosingWaitsForOptInAndTheLastInputWithoutPromotingAnotherWindow() async throws {
    let fixture = try await ClosingFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    let windows = ReaderWindows {
        Issue.record("Unexpected save failure")
        return false
    }
    windows.attach(reader)
    #expect(!windows.hasPendingWrites)
    try await reader.display.go(to: 1)
    reader.remember()
    #expect(windows.hasPendingWrites)
    windows.close(reader)
    #expect(windows.hasPendingWrites)
    #expect(await windows.finishWrites())
    #expect(!windows.hasPendingWrites && reader.session.isClosed)
    #expect(try await fixture.savedPage() == 1)
}

@Test @MainActor
func readerClosingWaitsForAnImmediatePageTurnEvenIfQuitFollowsClose() async throws {
    let fixture = try await ClosingFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    let windows = ReaderWindows {
        Issue.record("Unexpected save failure")
        return false
    }
    windows.attach(reader)
    await reader.remember()?.value
    try await reader.display.go(to: 2)
    windows.close(reader)
    windows.close(reader)
    #expect(await windows.finishWrites())
    #expect(try await fixture.savedPage() == 2)
    #expect(reader.session.isClosed && !windows.hasPendingWrites)
}

@Test @MainActor
func readerClosingCanCancelQuitThenRetryAnUnacknowledgedEdit() async throws {
    let fixture = try await ClosingFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    let windows = ReaderWindows {
        Issue.record("No window was closed")
        return false
    }
    windows.attach(reader)
    await reader.remember()?.value
    try fixture.blockStorage()
    try await reader.display.go(to: 1)
    #expect(windows.hasPendingWrites)
    #expect(await !windows.finishWrites())
    #expect(!reader.session.isClosed && reader.display.progress.status == .failed)
    try fixture.restoreStorage()
    reader.display.progress.retry()
    #expect(await windows.finishWrites())
    #expect(try await fixture.savedPage() == 1)
    #expect(!windows.hasPendingWrites)
    #expect(!reader.session.isClosed)
}

@Test @MainActor
func readerClosingReportsFailureOnCloseAndRetriesOnlyOnRequest() async throws {
    let fixture = try await ClosingFixture()
    defer { fixture.remove() }
    var requests = 0
    let windows = ReaderWindows {
        requests += 1
        guard requests == 1 else { return false }
        do { try fixture.restoreStorage() } catch {
            Issue.record("Could not resume storage")
            return false
        }
        return true
    }
    let reader = fixture.reader
    windows.attach(reader)
    await reader.remember()?.value
    try fixture.blockStorage()
    try await reader.display.go(to: 1)
    windows.close(reader)
    #expect(await windows.finishWrites())
    #expect(requests == 1)
    #expect(try await fixture.savedPage() == 1)
    #expect(reader.session.isClosed && !windows.hasPendingWrites)
}

@Test @MainActor
func readerClosingRevokesPrivateWorkSynchronously() async throws {
    let fixture = try await ClosingFixture(scope: .protected)
    defer { fixture.remove() }
    let reader = fixture.reader
    let windows = ReaderWindows {
        Issue.record("Protected close must not prompt")
        return false
    }
    windows.attach(reader)
    await reader.remember()?.value
    let grant = try reader.session.permit()
    try await reader.display.go(to: 1)
    #expect(windows.hasPendingWrites)
    windows.close(reader)
    #expect(reader.session.isClosed && reader.session.isLocked)
    #expect(reader.display.reading == nil && reader.localItems.isEmpty)
    #expect(throws: ReadingError.closed) { try reader.session.validate(grant) }
    #expect(!windows.hasPendingWrites)
}
