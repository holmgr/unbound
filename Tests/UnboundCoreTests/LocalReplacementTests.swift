import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture) @MainActor
func localReplacementRequiresConsentAndIsBoundToOneOpening() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let file = space.root.appending(component: "guide.pdf")
    let bytes = ReferenceManual.pdf(.original)
    try bytes.write(to: file)
    let files = LocalFiles()
    let first = WindowSession(scope: .ordinary)
    let second = WindowSession(scope: .ordinary)
    let opened = try await first.openFile(file, using: files)
    let other = try await second.openFile(file, using: files)
    let position = SourcePosition(page: 1, offset: 334)
    try await first.showPage(1, at: position)
    try replaceFile(file, contents: bytes)
    #expect(try await first.replacement(using: files) == nil)
    try replaceFile(file, contents: ReferenceManual.pdf(.inserted))
    let offer = try #require(try await first.replacement(using: files))
    #expect(try first.perform(.read).anchor == position)
    await #expect(throws: ReadingError.stale) { try await second.acceptReplacement(offer, using: files) }
    var style = ReaderStyle()
    style.pointSize = 25
    try first.perform(.style(style))
    try first.perform(.mode(.original))
    try first.perform(.appearance(.dark))
    #expect(try await first.acceptReplacement(offer, using: files) == .displayed(offer.id))
    let after = try first.perform(.read)
    #expect(after.revision != opened.revision && after.document == opened.document)
    #expect(after.mode == .original && after.style == style && after.appearance == .dark)
    #expect(after.anchor == SourcePosition(page: 2, offset: 334))
    #expect(try second.originalBytes(for: other.revision) == bytes)
    #expect(try await first.replacement(using: files) == nil)
    await #expect(throws: ReadingError.stale) { try await first.acceptReplacement(offer, using: files) }
    #expect(try Data(contentsOf: file) == ReferenceManual.pdf(.inserted))
    first.close()
    second.close()
}

@Test(.libraryFixture) @MainActor
func changedAgainCorruptAmbiguousAndLockedReplacementsPreserveTheReader() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let file = space.root.appending(component: "guide.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let files = LocalFiles()
    let reader = WindowSession(scope: .protected, authenticator: StorageOwner())
    try await reader.unlock()
    let start = try await reader.openFile(file, using: files)
    let anchor = SourcePosition(page: 1, offset: 334)
    try await reader.showPage(1, at: anchor)
    try replaceFile(file, contents: Data("broken".utf8))
    await #expect(throws: PDFReadError.invalid) { try await reader.replacement(using: files) }
    try replaceFile(file, contents: ReferenceManual.pdf(.inserted))
    let b = try #require(try await reader.replacement(using: files))
    try replaceFile(file, contents: ReferenceManual.pdf(.duplicated))
    await #expect(throws: ReadingError.stale) { try await reader.acceptReplacement(b, using: files) }
    let c = try #require(try await reader.replacement(using: files))
    let matches = [anchor, SourcePosition(page: 2, offset: 334)]
    #expect(try await reader.acceptReplacement(c, using: files) == .needsChoice(.ambiguous(matches)))
    #expect(try reader.perform(.read).revision == start.revision)
    #expect(try reader.perform(.read).anchor == anchor)
    reader.lock()
    await #expect(throws: ReadingError.locked) { try await reader.replacement(using: files) }
    await #expect(throws: ReadingError.locked) { try await reader.acceptReplacement(c, using: files) }
    try await reader.unlock()
    await #expect(throws: ReadingError.stale) { try await reader.acceptReplacement(c, using: files) }
    reader.close()
}
