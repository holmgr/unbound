import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test @MainActor
func approvedAddressResumesTheExactSourceOfflineWithItsExistingConsentAndPosition() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let server = try await LocalPublisher.start([
        .manual(.original, etag: "\"a\""),
        .manual(.inserted, etag: "\"b\""),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let window = WindowSession(scope: .ordinary)
    defer { window.close() }
    let source = "https://manuals.example.com/current?q=1"
    let entry = try LinkDraft(in: window, text: source)
    try entry.choose(.manualOnly)
    #expect(server.requests.isEmpty && space.files.isEmpty)
    let original = try await window.openApproved(entry.submit(), using: client)
    let page = try await window.showPage(2)
    try await store.save(window.captureProgress(.focusedNavigation))
    let peer = WindowSession(scope: .ordinary)
    defer { peer.close() }
    let repeated = try LinkDraft(in: peer, text: source + "#p4")
    let resumed = try await peer.openApproved(repeated.submit(), using: client)
    #expect(resumed.document == original.document && resumed.revision == original.revision)
    #expect(resumed.anchor == page.anchor && server.requests.count == 1)
    #expect(try await store.item(original.document, permit: peer.permit()).updates == .manualOnly)
    let distinct = try LinkDraft(in: peer, text: "https://manuals.example.com/current?q=2")
    let second = try await peer.openApproved(distinct.submit(), using: client)
    #expect(second.document != original.document && second.summary.pageCount == 5)
    #expect(server.requests.count == 2)
    #expect(try window.perform(.inspect).anchor == page.anchor)
}

@Test @MainActor
func approvedNoCacheEntryValidatesEachReuseAndNoStoreNeverRegisters() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let server = try await LocalPublisher.start([
        .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.original)),
        .init(
            200, headers: ["Cache-Control": "no-cache", "ETag": "\"a\""], body: ReferenceManual.pdf(.original)
        ),
        .init(304),
        .manual(.inserted, etag: "\"b\""),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let address = "https://manuals.example.com/book"
    let request = try LinkDraft(in: reader, text: address).submit()
    let transient = try await reader.openApproved(request, using: client)
    #expect(transient.origin == .onlineOnly && space.files.isEmpty)
    let initial = try await reader.openApproved(request, using: client)
    #expect(initial.origin == .linked)
    let second = try await reader.openApproved(request, using: client)
    #expect(second.document == initial.document && second.revision == initial.revision)
    #expect(server.requests.count == 3)
    #expect(server.requests.last?.fields["if-none-match"] == "\"a\"")
    await #expect(throws: ReadingError.stale) { try await reader.openApproved(request, using: client) }
    #expect(try reader.perform(.inspect).revision == initial.revision)
    #expect(try await reader.revisionChoices(in: store).count == 1)
    #expect(try await store.documentIDs(permit: reader.permit()) == [initial.document])
}

@Test @MainActor
func approvedURLIsRejectedBeforeLookupOrTransportAcrossGrants() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let server = try await LocalPublisher.start([.manual(.original)])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    defer { owner.close() }
    try await owner.unlock()
    let request = try LinkDraft(in: owner, text: "https://manuals.example.com/book").submit()
    owner.lock()
    await #expect(throws: ReadingError.locked) { try await owner.openApproved(request, using: client) }
    try await owner.unlock()
    await #expect(throws: ReadingError.stale) { try await owner.openApproved(request, using: client) }
    #expect(server.requests.isEmpty && space.files.isEmpty)
}
