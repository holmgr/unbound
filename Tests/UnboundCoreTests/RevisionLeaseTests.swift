import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

extension LibraryStore {
    fileprivate func canReclaim(_ revision: UUID, permit: SessionPermit) throws -> Bool {
        do {
            _ = try reserveRevision(revision, forReclaiming: true, permit: permit)
            return true
        } catch StorageFailure.conflict { return false }
    }
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func revisionLeaseFollowsFirstViewEachWindowAndTheActualDisplayedRevision(scope: Protection) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: scope, now: { dates.now })
    let another = LibraryStore(root: space.root, scope: scope, now: { dates.now })
    let owner = StorageOwner()
    let one = WindowSession(scope: scope, authenticator: owner)
    let two = WindowSession(scope: scope, authenticator: owner)
    let manager = WindowSession(scope: scope, authenticator: owner)
    defer {
        one.close()
        two.close()
        manager.close()
    }
    if scope == .protected {
        try await one.unlock()
        try await two.unlock()
        try await manager.unlock()
    }
    let permit = try manager.permit()
    let server = try await LocalPublisher.start([.manual(.original), .manual(.inserted)])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let a = try await one.openLink(PublisherURL("https://manuals.example.com/current"), using: client).reading
    #expect(try await !another.canReclaim(a.revision, permit: permit))
    try await two.openSaved(a.document, from: another)
    _ = try await client.check(a.document, permit: permit)
    let b = try #require(try await one.revisionChoices(in: store).first)
    #expect(try await another.canReclaim(b.id, permit: permit))
    _ = try await one.activate(b, in: store, resolution: .beginning)
    #expect(try await !another.canReclaim(a.revision, permit: permit))
    #expect(try await !another.canReclaim(b.id, permit: permit))
    if scope == .protected { two.lock() } else { two.close() }
    #expect(try await another.canReclaim(a.revision, permit: permit))
    #expect(try await !another.canReclaim(b.id, permit: permit))
    await #expect(throws: PDFReadError.invalid) {
        try await one.open(OpenPDF(data: Data()))
    }
    #expect(try await !another.canReclaim(b.id, permit: permit))
    try await one.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    #expect(try await another.canReclaim(b.id, permit: permit))
}

@Test(.libraryFixture) @MainActor
func revisionLeaseRejectsOpeningDuringReclamationAndNeverGrantsPublisherAccess() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let grant = try reader.permit()
    let initial = try await LocalPublisher.start([.manual(.original)])
    defer { initial.stop() }
    let seed = WindowSession(scope: .ordinary)
    let link = try await seed.openLink(
        PublisherURL("https://manuals.example.com/current"),
        using: LinkedLibrary(store: store, route: initial.route))
    let a = try #require(link.item)
    seed.close()
    let previous = try await reader.open(OpenPDF(data: ReferenceManual.pdf(.deleted)))
    var writer: RevisionLease? = try await store.reserveRevision(
        a.revision, forReclaiming: true, permit: grant)
    #expect(writer != nil)
    await #expect(throws: StorageFailure.conflict) { try await reader.openSaved(a.id, from: store) }
    #expect(try reader.perform(.inspect).document == previous.document)
    writer = nil
    try await reader.openSaved(a.id, from: store)
    let server = try await LocalPublisher.start([.manual(.original, policy: "no-store")])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    _ = try await client.check(a.id, permit: grant)
    #expect(try reader.perform(.read).document == a.id)
    #expect(!space.files.contains { $0.pathExtension == "body" })
    await #expect(throws: ReadingError.restricted) { try await reader.openSaved(a.id, from: store) }
    // A withdrawn revision has no managed body but its current display is still held.
    let manager = WindowSession(scope: .ordinary)
    defer { manager.close() }
    let entry = try #require(try await store.linkedItems(permit: manager.permit()).first)
    let forget = try await manager.reviewRemoval(.link, of: entry, in: store)
    await #expect(throws: LinkRemovalFailure.inUse) { try await manager.confirmRemoval(forget) }
    reader.close()
    try await manager.confirmRemoval(forget)
}

@Test(.libraryFixture) @MainActor
func revisionLeaseRejectsWrongScopeRevocationAndAnUntrustedMarker() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let reader = WindowSession(scope: .protected, authenticator: StorageOwner())
    let other = WindowSession(scope: .ordinary)
    defer {
        reader.close()
        other.close()
    }
    let id = UUID()
    await #expect(throws: ReadingError.restricted) {
        try await store.reserveRevision(id, forReclaiming: true, permit: other.permit())
    }
    #expect(space.files.isEmpty)
    try await reader.unlock()
    let grant = try reader.permit()
    let original = space.root.appending(component: "untouched")
    try Data([1]).write(to: original)
    let folder = space.root.appending(component: "Protected.noindex")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    let marker = folder.appending(component: id.uuidString + ".view")
    try FileManager.default.createSymbolicLink(at: marker, withDestinationURL: original)
    await #expect(throws: StorageFailure.unavailable) {
        try await store.reserveRevision(id, forReclaiming: false, permit: grant)
    }
    #expect(try Data(contentsOf: original) == Data([1]))
    reader.lock()
    await #expect(throws: ReadingError.stale) {
        try await store.reserveRevision(id, forReclaiming: true, permit: grant)
    }
}
