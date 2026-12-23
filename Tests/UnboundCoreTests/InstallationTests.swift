import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

extension LibraryStore {
    func receive(_ data: Data, with permit: SessionPermit) throws -> TransferTicket {
        let ticket = try begin(permit: permit)
        try append(data, to: ticket)
        _ = try seal(ticket)
        return ticket
    }
}

@Test(.libraryFixture) @MainActor
func verifiedInstallSurvivesFreshStoreAndRejectsDamageAndMissingBodies() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let vault = LibraryStore(root: space.root, scope: .protected)
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    try await owner.unlock()
    let grant = try owner.permit()
    let marker = UUID()
    let manual = ReferenceManual.pdf(.original, sentinel: marker)
    let ticket = try await vault.receive(manual, with: grant)
    let verified = try await vault.verify(ticket)
    #expect(verified.summary.pageCount == 4)
    await #expect(throws: StorageFailure.notFound) {
        try await vault.installed(verified.receipt, permit: grant)
    }
    try await vault.install(verified)
    await #expect(throws: StorageFailure.conflict) { try await vault.install(verified) }
    owner.lock()
    await #expect(throws: ReadingError.stale) { try await vault.installed(verified.receipt, permit: grant) }
    try await owner.unlock()
    let next = LibraryStore(root: space.root, scope: .protected)
    let intact = try await next.installed(verified.receipt, permit: owner.permit()) == manual
    #expect(intact)
    let hidden = try !MarkerCheck(marker).detectsFiles(in: space.root)
    #expect(hidden)
    let file = try #require(space.files.first(where: { $0.pathExtension == "body" }))
    let saved = try Data(contentsOf: file)
    try saved.dropLast().write(to: file)
    await #expect(throws: StorageFailure.corrupt) {
        try await next.installed(verified.receipt, permit: owner.permit())
    }
    try FileManager.default.removeItem(at: file)
    await #expect(throws: StorageFailure.notFound) {
        try await next.installed(verified.receipt, permit: owner.permit())
    }
    owner.close()
}

@Test(.libraryFixture) @MainActor
func onlyValidPDFsCanBeInstalledAndExistingObjectsAreNeverOverwritten() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let library = LibraryStore(root: space.root, scope: .ordinary)
    let owner = WindowSession(scope: .ordinary)
    let permit = try owner.permit()
    let other = try await library.receive(Data("<html>Please sign in</html>".utf8), with: permit)
    await #expect(throws: PDFReadError.invalid) { try await library.verify(other) }
    #expect(space.files.isEmpty)
    let ticket = try await library.receive(ReferenceManual.pdf(.original), with: permit)
    let verified = try await library.verify(ticket)
    let target = await library.files.path(verified.receipt.id, staged: false)
    let existing = Data([1, 2, 3])
    try existing.write(to: target)
    await #expect(throws: StorageFailure.conflict) { try await library.install(verified) }
    #expect(try Data(contentsOf: target) == existing)
    #expect(space.files.count == 1)
    owner.close()
}

@Test(.libraryFixture) @MainActor
func lateInstallCannotRunAfterLockOrCancellation() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let library = LibraryStore(root: space.root, scope: .protected)
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    try await owner.unlock()
    let permit = try owner.permit()
    let a = try await library.receive(ReferenceManual.pdf(.original), with: permit)
    let b = try await library.receive(ReferenceManual.pdf(.inserted), with: permit)
    let cancelled = try await library.verify(a)
    let late = try await library.verify(b)
    await library.cancel(a)
    await #expect(throws: StorageFailure.conflict) { try await library.install(cancelled) }
    owner.lock()
    await #expect(throws: ReadingError.stale) { try await library.install(late) }
    #expect(space.files.isEmpty)
}

@Test(.libraryFixture) @MainActor
func aStagedBodyChangedDuringPDFValidationMustNotBePublished() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    try await owner.unlock()
    let ticket = try await store.receive(ReferenceManual.pdf(.original), with: owner.permit())
    let validated = try await store.verify(ticket)
    let file = try #require(space.files.first)
    var broken = try Data(contentsOf: file)
    broken[12] ^= 1
    try broken.write(to: file)
    await #expect(throws: StorageFailure.corrupt) { try await store.install(validated) }
    #expect(space.files.isEmpty)
    owner.close()
}

@Test(.libraryFixture) @MainActor
func stagedValidationChecksPageGeometryAtBothEdgesBeforePromotion() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let session = WindowSession(scope: .ordinary)
    for search: Data.SearchOptions in [[], .backwards] {
        var data = ReferenceManual.pdf(.original)
        let range = try #require(data.range(of: Data("[0 0 612 792]".utf8), options: search))
        data.replaceSubrange(range, with: Data("[0 0 0.1 792]".utf8))
        let ticket = try await store.begin(permit: session.permit())
        try await store.append(data, to: ticket)
        _ = try await store.seal(ticket)
        await #expect(throws: PDFReadError.invalid) { try await store.verify(ticket) }
        #expect(space.files.isEmpty)
    }
    session.close()
}
