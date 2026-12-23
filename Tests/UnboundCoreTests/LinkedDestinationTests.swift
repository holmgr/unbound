import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

/// A bare inspection never signs a scene up for restoration. The window
/// starts tracking only when it has a successfully opened persistent source.
@MainActor private func startTracking(_ session: WindowSession, in store: LibraryStore) async throws {
    let queue = WindowProgress(session: session)
    try queue.begin(in: store)
    #expect(queue.status == .saving)
    #expect(await queue.flush() == .saved)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func firstLinkAndPassiveReopenRestoreEachSceneBeforeTheFirstPageTurn(scope: Protection) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let identity = StorageOwner()
    let store = LibraryStore(root: space.root, scope: scope)
    let server = try await LocalPublisher.start([.manual(.original, etag: "\"a\"")])
    defer { server.stop() }
    let original = WindowSession(scope: scope, authenticator: identity)
    let navigator = WindowSession(scope: scope, authenticator: identity)
    let passive = WindowSession(scope: scope, authenticator: identity)
    defer {
        original.close()
        navigator.close()
        passive.close()
    }
    if scope == .protected {
        try await original.unlock()
        try await navigator.unlock()
        try await passive.unlock()
    }
    let first = try await original.openLink(
        PublisherURL("https://manuals.example.com/current"),
        using: LinkedLibrary(store: store, route: server.route)
    ).reading
    let document = first.document
    try await startTracking(original, in: store)
    #expect(try await original.destination(in: store) == .linked(document))
    let scene = original.id
    original.close()
    try await navigator.openSaved(document, from: store)
    let page = try await navigator.showPage(2)
    try await store.save(navigator.captureProgress(.focusedNavigation))
    let resumed = try await passive.openSaved(document, from: store)
    try await startTracking(passive, in: store)
    #expect(resumed.anchor == page.anchor)
    #expect(try await passive.destination(in: store) == .linked(document))
    let secondScene = passive.id
    passive.close()
    let last = try await navigator.showPage(3)
    try await store.save(navigator.captureProgress(.focusedNavigation))
    navigator.close()

    let cold = LibraryStore(root: space.root, scope: scope)
    for (id, expected) in [(scene, first), (secondScene, page), (UUID(), last)] {
        let window = WindowSession(scope: scope, id: id, authenticator: identity)
        defer { window.close() }
        if scope == .protected {
            await #expect(throws: ReadingError.locked) { try await window.destination(in: cold) }
            try await window.unlock()
        }
        let destination = try await window.destination(in: cold)
        if id == scene || id == secondScene {
            #expect(destination == .linked(document))
        } else {
            #expect(destination == nil)
        }
        let restored = try await window.openSaved(document, from: cold, restoring: destination != nil)
        #expect(restored.anchor == expected.anchor)
    }
    #expect(server.requests.count == 1)
}

@Test(.libraryFixture) @MainActor
func connectionRequiredRecordsADestinationWithoutGrantingTheNextView() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let server = try await LocalPublisher.start([
        .init(
            200, headers: ["Cache-Control": "no-cache", "ETag": "\"a\""], body: ReferenceManual.pdf(.original)
        ),
        .init(304),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let first = WindowSession(scope: .ordinary)
    let second = WindowSession(scope: .ordinary)
    defer {
        first.close()
        second.close()
    }
    let id = try await first.openLink(PublisherURL("https://manuals.example.com/current"), using: client)
        .reading.document
    try await startTracking(first, in: store)
    #expect(try await first.destination(in: store) == .linked(id))
    await #expect(throws: ReadingError.restricted) { try await second.openSaved(id, from: store) }
    #expect(try await second.destination(in: store) == nil)
    try await second.openValidated(id, using: client)
    try await startTracking(second, in: store)
    #expect(try await second.destination(in: store) == .linked(id))
    await #expect(throws: ReadingError.restricted) {
        try await second.openSaved(id, from: store, restoring: true)
    }
    #expect(server.requests.count == 2)
}
