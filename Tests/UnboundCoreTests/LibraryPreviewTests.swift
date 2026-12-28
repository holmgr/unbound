import Foundation
import Testing
import UnboundFixtures
import os

@testable import UnboundCore

@Test(.libraryFixture) @MainActor
func libraryPreviewUsesTheDefaultBodyOnceAndLeavesNoDerivativeOnDisk() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let reads = OSAllocatedUnfairLock(initialState: 0)
    let store = LibraryStore(
        root: space.root, scope: .ordinary, now: { dates.now },
        checkpoint: { if $0 == .willReadPreview { reads.withLock { $0 += 1 } } })
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let saved = try await store.saveTestManual(
        .original, response: dates.response("max-age=600"), permit: permit)
    let server = try await LocalPublisher.start([.manual(.inserted)])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    _ = try await client.check(saved.item.id, permit: permit)
    let entry = try #require(try await store.linkedItems(permit: permit).first)
    try #require(entry.hasUpdate)
    let files = Set(space.files)
    #expect(reads.withLock { $0 } == 0)
    let (item, preview) = try await store.inspectPreview(entry, permit: permit)
    #expect(item.revision == saved.item.revision && item.canPin)
    #expect(preview?.pageCount == 4)
    let image = try #require(preview?.image)
    #expect(image.width > 0 && image.width < image.height && image.height <= 512)
    #expect(reads.withLock { $0 } == 1)
    #expect(Set(space.files) == files)
    let choice = try await owner.openSaved(entry.id, from: store)
    #expect(choice.revision == saved.item.revision)
    let update = try #require(try await owner.revisionChoices(in: store).first)
    _ = try await owner.activate(update, in: store, resolution: .beginning)
    await #expect(throws: ReadingError.stale) { try await store.inspectPreview(entry, permit: permit) }
    #expect(reads.withLock { $0 } == 1)
    #expect(server.requests.count == 1)
}

@Test(.libraryFixture, arguments: ["no-cache", "max-age=60, must-revalidate", "public"]) @MainActor
func libraryPreviewChecksPolicyBeforeReadingAndNeverUsesMissingOrCorruptBytes(_ policy: String) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let reads = OSAllocatedUnfairLock(initialState: 0)
    let store = LibraryStore(
        root: space.root, scope: .ordinary, now: { dates.now },
        checkpoint: { if $0 == .willReadPreview { reads.withLock { $0 += 1 } } })
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    _ = try await store.saveTestManual(.original, response: dates.response(policy), permit: permit)
    let entry = try #require(try await store.linkedItems(permit: permit).first)
    let first = try await store.inspectPreview(entry, permit: permit)
    if policy == "no-cache" {
        #expect(first.preview == nil && first.item.reuse == .connectionRequired)
        #expect(reads.withLock { $0 } == 0)
    } else {
        #expect(first.preview?.image != nil && reads.withLock { $0 } == 1)
    }
    dates.advance(60)
    if policy.hasPrefix("max-age") {
        #expect(first.preview?.image == nil && first.preview?.pageCount == nil)
        let expired = try await store.inspectPreview(entry, permit: permit)
        #expect(expired.preview == nil && expired.item.reuse == .connectionRequired)
        #expect(reads.withLock { $0 } == 1)
    }
    let body = try #require(space.files.first { $0.pathExtension == "body" })
    try Data([0]).write(to: body)
    let broken = try await store.inspectPreview(entry, permit: permit)
    #expect(broken.preview == nil && broken.item.reuse == .connectionRequired)
    try FileManager.default.removeItem(at: body)
    let missing = try await store.inspectPreview(entry, permit: permit)
    #expect(missing.preview == nil && missing.item.reuse == .connectionRequired)
}

@Test(.libraryFixture) @MainActor
func libraryPreviewRequiresTheRememberedOpeningAndCurrentGrant() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let file = space.root.appending(component: "Chart.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let store = LibraryStore(root: space.root, scope: .protected)
    let identity = StorageOwner()
    let reader = WindowSession(scope: .protected, authenticator: identity)
    let peer = WindowSession(scope: .protected, authenticator: identity)
    defer {
        reader.close()
        peer.close()
    }
    try await reader.unlock()
    try await peer.unlock()
    let files = LocalFiles()
    try await reader.openFile(file, using: files)
    #expect(try await store.localItems(permit: reader.permit()).isEmpty)
    try await reader.rememberLocal(in: store, using: files)
    let entry = try #require(try await store.localItems(permit: reader.permit()).first)
    let peerEntry = try #require(try await store.localItems(permit: peer.permit()).first)
    try FileManager.default.removeItem(at: file)
    #expect(try await peer.preview(peerEntry, in: store) == nil)
    #expect(try await reader.preview(peerEntry, in: store) == nil)
    let local = try #require(try await reader.preview(entry, in: store))
    let permit = try reader.permit()
    let dates = TestDates()
    _ = try await store.saveTestManual(.original, response: dates.response("private"), permit: permit)
    let link = try #require(try await store.linkedItems(permit: permit).first)
    let linked = try await store.inspectPreview(link, permit: permit)
    #expect(local.pageCount == 4 && local.image != nil && linked.preview?.image != nil)
    reader.lock()
    #expect(local.image == nil && local.pageCount == nil && linked.preview?.image == nil)
    await #expect(throws: ReadingError.stale) { try await store.inspectPreview(link, permit: permit) }
    try await reader.unlock()
    #expect(try await reader.preview(entry, in: store) == nil)
    await #expect(throws: ReadingError.stale) {
        try await store.inspectPreview(link, permit: reader.permit())
    }
}
