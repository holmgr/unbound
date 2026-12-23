import Foundation
import Testing

@testable import UnboundCore

@Test(.libraryFixture, arguments: [PropertyListSerialization.PropertyListFormat.xml, .binary]) @MainActor
func webLocationsReadOnlyTheSelectedFileUnderABalancedGrant(
    format: PropertyListSerialization.PropertyListFormat
) async throws {
    let source = try ScratchSpace()
    defer { try? source.remove() }
    let file = source.root.appending(component: "Book.WeBloc")
    let target = "https://manuals.example.com/book?part=2#page=1"
    let bytes = try PropertyListSerialization.data(
        fromPropertyList: ["URL": target], format: format, options: 0)
    try bytes.write(to: file)
    let scopes = CountingGrant(acquired: true)
    let worker = LocalFiles(scopes: scopes)
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let grant = try owner.permit()
    let destination = try await worker.webLocation(at: file, permit: grant)
    #expect(destination == (try PublisherURL(target)))
    #expect(try Data(contentsOf: file) == bytes)
    #expect(scopes.events == [true, false])
    owner.close()
    await #expect(throws: ReadingError.stale) { try await worker.webLocation(at: file, permit: grant) }
    #expect(scopes.events == [true, false])
}

@Test(.libraryFixture) @MainActor
func webLocationsRejectLocalTargetsSymlinksAndOversizeBeforeParsing() async throws {
    let source = try ScratchSpace()
    defer { try? source.remove() }
    let file = source.root.appending(component: "Book.webloc")
    let scopes = CountingGrant(acquired: true)
    let worker = LocalFiles(scopes: scopes)
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let grant = try owner.permit()
    let disguised = source.root.appending(component: "book.pdf")
    await #expect(throws: LinkFailure.invalidLink) {
        try await worker.webLocation(at: disguised, permit: grant)
    }
    #expect(scopes.events.isEmpty)
    try Data(repeating: 0, count: 65_537).write(to: file)
    await #expect(throws: LocalFailure.tooLarge) { try await worker.webLocation(at: file, permit: grant) }
    try Data([1, 2]).write(to: file)
    await #expect(throws: LinkFailure.invalidLink) { try await worker.webLocation(at: file, permit: grant) }
    let bytes = try PropertyListSerialization.data(
        fromPropertyList: ["URL": "https://127.0.0.1/"], format: .xml, options: 0)
    try bytes.write(to: file)
    await #expect(throws: LinkFailure.nonpublic) { try await worker.webLocation(at: file, permit: grant) }
    let link = source.root.appending(component: "Alias.webloc")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
    await #expect(throws: LocalFailure.notRegular) { try await worker.webLocation(at: link, permit: grant) }
    #expect(scopes.events == Array(repeating: [true, false], count: 4).flatMap { $0 })
}
