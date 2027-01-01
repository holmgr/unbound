import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func aRepeatedPublisherIdentifiesTheSavedDocumentWithoutAnotherRequest(scope: Protection) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: scope)
    let session = WindowSession(scope: scope, authenticator: StorageOwner())
    defer { session.close() }
    if scope == .protected { try await session.unlock() }
    let grant = try session.permit()
    let marker = UUID()
    let source = try PublisherURL("HTTPS://Manuals.example.com/current?q=\(marker)#p1")
    let again = try PublisherURL("https://manuals.example.com/current?q=\(marker)#p4")
    let distinct = try PublisherURL("https://manuals.example.com/current?q=2")
    let redirected = try PublisherURL("https://cdn.example.com/guide")
    let server = try await LocalPublisher.start([
        .init(302, headers: ["Location": "https://cdn.example.com/guide"]),
        .manual(.original, etag: "\"a\""),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    #expect(try await store.linkedDocument(for: source, permit: grant) == nil)
    #expect(space.files.isEmpty)
    let opening = try await session.openLink(source, using: client, updates: .manualOnly)
    let id = opening.reading.document
    let fresh = LibraryStore(root: space.root, scope: scope)
    #expect(try await fresh.linkedDocument(for: again, permit: grant) == id)
    #expect(try await fresh.linkedDocument(for: distinct, permit: grant) == nil)
    #expect(try await fresh.linkedDocument(for: redirected, permit: grant) == nil)
    #expect(try await fresh.item(id, permit: grant).updates == .manualOnly)
    #expect(server.requests.count == 2)
    if scope == .protected {
        session.lock()
        await #expect(throws: ReadingError.stale) {
            try await store.linkedDocument(for: again, permit: grant)
        }
        let other = WindowSession(scope: .ordinary)
        defer { other.close() }
        await #expect(throws: ReadingError.restricted) {
            try await store.linkedDocument(for: again, permit: other.permit())
        }
        let hidden = try !MarkerCheck(marker).detectsFiles(in: space.root)
        #expect(hidden)
    }
}

@Test(.libraryFixture) @MainActor
func overlappingFirstLinksKeepOneCommittedIdentityAndItsOriginalPreference() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let second = LibraryStore(root: space.root, scope: .ordinary)
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let grant = try owner.permit()
    let url = try PublisherURL("https://manuals.example.com/current")
    let response = try TestDates().response("public")
    let a = try await store.startLink(url, response: response, permit: grant, updates: .manualOnly)
    let b = try await second.startLink(url, response: response, permit: grant, updates: .automatic)
    try await store.append(ReferenceManual.pdf(.original), to: a.ticket)
    try await second.append(ReferenceManual.pdf(.inserted), to: b.ticket)
    let first = try await store.finishLink(a)
    await #expect(throws: StorageFailure.conflict) { try await second.finishLink(b) }
    #expect(try await second.documentIDs(permit: grant) == [first.item.id])
    #expect(try await second.linkedDocument(for: url, permit: grant) == first.item.id)
    #expect(try await second.item(first.item.id, permit: grant).updates == .manualOnly)
    #expect(try await owner.openSaved(first.item.id, from: store).summary.pageCount == 4)
    #expect(space.files.filter { $0.pathExtension == "body" }.count == 1)
    #expect(!space.files.contains { $0.pathExtension == "partial" })
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func stagedFirstResponseCannotRecreateARegistrationForgottenWhileItWasWaiting(scope: Protection) async throws
{
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: scope)
    let peer = LibraryStore(root: space.root, scope: scope)
    let owner = WindowSession(scope: scope, authenticator: StorageOwner())
    defer { owner.close() }
    if scope == .protected { try await owner.unlock() }
    let grant = try owner.permit()
    let source = try PublisherURL("https://manuals.example.com/current")
    let response = try TestDates().response("public")
    let earlier = try await peer.startLink(source, response: response, permit: grant)
    try await peer.append(ReferenceManual.pdf(.inserted), to: earlier.ticket)
    let chosen = try await store.startLink(source, response: response, permit: grant, updates: .manualOnly)
    try await store.append(ReferenceManual.pdf(.original), to: chosen.ticket)
    _ = try await store.finishLink(chosen)
    let entry = try #require(try await store.linkedItems(permit: grant).first)
    try await owner.confirmRemoval(owner.reviewRemoval(.link, of: entry, in: store))
    await #expect(throws: StorageFailure.conflict) { try await peer.finishLink(earlier) }
    #expect(try await peer.documentIDs(permit: grant).isEmpty)
    #expect(!space.files.contains { ["body", "partial"].contains($0.pathExtension) })
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func firstTargetUsesTheSavedIdentityAndTheCurrentDownloadDecision(scope: Protection) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let id = p.first.id
    let source = try await p.store.storedLink(id, permit: p.permit).source
    let peer = LibraryStore(root: p.space.root, scope: scope)
    guard case .saved(let first) = try await peer.firstTarget(source, permit: p.permit) else {
        Issue.record("Expected an existing registration")
        return
    }
    #expect(first.id == id && first.generation == id && first.revision == p.first.revision)
    try await peer.confirmFirstTarget(source, winner: id, permit: p.permit)
    p.reader.close()
    let entry = try #require(try await p.store.linkedItems(permit: p.permit).first)
    try await p.manager.confirmRemoval(p.manager.reviewRemoval(.download, of: entry, in: p.store))
    guard case .saved(let saved) = try await peer.firstTarget(source, permit: p.permit) else {
        Issue.record("The entry should outlive the download")
        return
    }
    #expect(saved.id == id && saved.generation != first.generation && saved.revision == first.revision)
    #expect(try await peer.downloadGeneration(id, permit: p.permit) == saved.generation)
    await #expect(throws: ReadingError.stale) {
        try await peer.confirmFirstTarget(source, winner: id, permit: p.permit)
    }
}
