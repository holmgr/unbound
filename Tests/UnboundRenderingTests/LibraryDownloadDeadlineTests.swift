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
    #expect(protection.state == .unlocked && !session.isLocked)

    #expect(throws: ReadingError.locked) { _ = try session.permit() }
    await protection.unlock()?.value
    await library.loadRecentFiles()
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
