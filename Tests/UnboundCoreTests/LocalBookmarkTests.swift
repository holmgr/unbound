import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture) @MainActor
func localBookmarkReopensOnlyAnExplicitlyRememberedFile() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let file = space.root.appending(component: "Gauge № 1.pdf")
    let bytes = ReferenceManual.pdf(.original)
    try bytes.write(to: file)
    let session = WindowSession(scope: .ordinary)
    let files = LocalFiles()
    try await session.openFile(file, using: files)
    let source = try session.localOpening().file
    let grant = try session.permit()
    let bookmark = try await files.makeBookmark(for: source, permit: grant)
    #expect(!bookmark.isEmpty)
    #expect(space.files.count == 1)
    session.close()
    await #expect(throws: ReadingError.stale) { try await files.read(bookmark: bookmark, permit: grant) }
    let next = WindowSession(scope: .ordinary)
    let fresh = try next.permit()
    let reopened = try await LocalFiles().read(bookmark: bookmark, permit: fresh)
    #expect(reopened.source.digest == source.digest)
    #expect(reopened.bytes == bytes)
    #expect(space.files.count == 1)
    #expect(try Data(contentsOf: file) == bytes)
    let missing = CountingGrant(acquired: false)
    let denied = LocalFiles(scopes: missing)
    await #expect(throws: LocalFailure.staleGrant) {
        try await denied.read(bookmark: bookmark, permit: fresh)
    }
    #expect(missing.events == [true])
}

@Test(.libraryFixture) @MainActor
func localBookmarkBalancesCreationAndResolutionAndRejectsStaleData() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let file = space.root.appending(component: "Local.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let calls = CountingGrant(acquired: true)
    let files = LocalFiles(scopes: calls)
    let owner = WindowSession(scope: .ordinary)
    let permit = try owner.permit()
    let source = try await files.read(file, permit: permit).source
    #expect(calls.events == [true, false])
    let saved = try await files.makeBookmark(for: source, permit: permit)
    _ = try await files.read(bookmark: saved, permit: permit)
    #expect(calls.events == [true, false, true, false, true, false])
    for invalid in [Data(), Data("not a bookmark".utf8), Data(repeating: 0, count: 1_048_577)] {
        await #expect(throws: LocalFailure.staleGrant) {
            try await files.read(bookmark: invalid, permit: permit)
        }
    }
    #expect(throws: LocalFailure.staleGrant) { try LocalFiles.validateResolved(file, stale: true) }
    #expect(calls.events.count == 6)
    owner.close()
    await #expect(throws: ReadingError.stale) { try await files.makeBookmark(for: source, permit: permit) }
    #expect(calls.events.count == 6)
}
