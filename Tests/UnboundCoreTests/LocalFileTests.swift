import Foundation
import Testing
import UnboundFixtures
import os

@testable import UnboundCore

struct CountingGrant: FileGrant {
    let acquired: Bool
    private let calls = OSAllocatedUnfairLock(initialState: [Bool]())
    var events: [Bool] { calls.withLock { $0 } }

    func begin(_ url: URL) -> Bool {
        calls.withLock { $0.append(true) }
        return acquired
    }
    func end(_ url: URL) { calls.withLock { $0.append(false) } }
}

func replaceFile(_ url: URL, contents: Data) throws {
    var failure: NSError?
    var result: Result<Void, Error>?
    NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &failure) {
        destination in
        result = Result { try contents.write(to: destination, options: .atomic) }
    }
    if let failure { throw failure }
    try #require(result).get()
}

@Test(.libraryFixture) @MainActor
func localSnapshotSurvivesCoordinatedReplacementAndRemovalWithoutImport() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let file = space.root.appending(component: "Läs mig ᄒ.pdf")
    let bytes = ReferenceManual.pdf(.original)
    try bytes.write(to: file)
    let grant = CountingGrant(acquired: true)
    let files = LocalFiles(scopes: grant)
    let reader = WindowSession(scope: .ordinary)
    let a = try await reader.openFile(file, using: files)
    #expect(a.origin == .local && a.summary.pageCount == 4)
    #expect(grant.events == [true, false])
    #expect(space.files.count == 1)
    let position = SourcePosition(page: 1, offset: 334)
    try await reader.showPage(1, at: position)
    try replaceFile(file, contents: ReferenceManual.pdf(.inserted))
    #expect(try reader.perform(.read).anchor == position)
    #expect(try reader.originalBytes(for: a.revision) == bytes)
    try FileManager.default.removeItem(at: file)
    await #expect(throws: LocalFailure.missing) { try await reader.openFile(file, using: files) }
    #expect(grant.events == [true, false, true, false])
    #expect(try reader.perform(.read).revision == a.revision)
    #expect(try reader.originalBytes(for: a.revision) == bytes)
    #expect(space.files.isEmpty)
    reader.close()
}

@Test(.libraryFixture) @MainActor
func localFilesRejectUnsafeInputsAndBalanceOnlyAcquiredScopes() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let file = space.root.appending(component: "fixture.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let grant = CountingGrant(acquired: false)
    let files = LocalFiles(scopes: grant)
    let reader = WindowSession(scope: .protected, authenticator: StorageOwner())
    await #expect(throws: ReadingError.locked) { try await reader.openFile(file, using: files) }
    try await reader.unlock()
    for url in ["https://example.org/a.pdf", "file://example.org/path", "file:///tmp/foo%00bar.pdf"] {
        let other = try #require(URL(string: url))
        await #expect(throws: LocalFailure.notRegular) { try await reader.openFile(other, using: files) }
    }
    #expect(grant.events.isEmpty)
    let opened = try await reader.openFile(file, using: files)
    #expect(grant.events == [true])
    await #expect(throws: LocalFailure.notRegular) { try await reader.openFile(space.root, using: files) }
    let link = space.root.appending(component: "alias.pdf")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
    await #expect(throws: LocalFailure.notRegular) { try await reader.openFile(link, using: files) }
    try Data("invalid".utf8).write(to: file, options: .atomic)
    await #expect(throws: PDFReadError.invalid) { try await reader.openFile(file, using: files) }
    let handle = try FileHandle(forWritingTo: file)
    try handle.truncate(atOffset: UInt64(SourcePDF.byteLimit + 1))
    try handle.close()
    await #expect(throws: LocalFailure.tooLarge) { try await reader.openFile(file, using: files) }
    #expect(grant.events == Array(repeating: true, count: 5))
    #expect(try reader.perform(.read).revision == opened.revision)
    reader.lock()
    #expect(throws: ReadingError.locked) { try reader.originalBytes(for: opened.revision) }
    reader.close()
}
