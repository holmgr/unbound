import Foundation
import Testing

@testable import UnboundCore
@testable import UnboundFixtures

// Equal-length headings put the surviving copy at the old coordinates.
// Both neighboring paragraphs are also identical.
private func quay(_ heading: String, before: String = "Inspect the dial.") -> ProofPage {
    var page = ProofPage()
    page.line(heading, y: 680, size: 24, face: .heading)
    page.line(before, y: 620)
    page.line("Record the water level at noon.", y: 560)
    page.line("Close the cover.", y: 500)
    return page
}

private let bothQuays = SyntheticPDF.render([quay("North quay"), quay("South quay")])
private let southOnly = SyntheticPDF.render([quay("South quay")])
private let firstPoint = SourcePosition(page: 0, offset: 36)

@Test @MainActor
func aSoleSurvivingQuoteInAnotherSectionDoesNotIdentifyTheSavedPassage() async throws {
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    let original = SourcePDF(data: bothQuays, permit: permit)
    let update = SourcePDF(data: southOnly, permit: permit)
    let north = try await original.readingPage(at: 0).passage(at: firstPoint)
    let south = try await original.readingPage(at: 1).passage(at: SourcePosition(page: 1, offset: 36))
    try #require(north.quote == "Record the water level at noon." && north.quote == south.quote)
    try #require(north.section == "North quay" && south.section == "South quay")
    #expect(try await original.resolve(north) == .exact(firstPoint))
    #expect(try await update.resolve(south) == .exact(firstPoint))
    #expect(try await update.resolve(north) == .missing(section: nil))
}

@Test @MainActor
func aSurvivingSectionCanBeOfferedWithoutFollowingItsQuoteElsewhere() async throws {
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    let original = SourcePDF(data: bothQuays, permit: permit)
    let north = try await original.readingPage(at: 0).passage(at: firstPoint)
    var changed = ProofPage()
    changed.line("North quay", y: 680, size: 24, face: .heading)
    changed.line("Observations are suspended.", y: 620)
    let update = SourcePDF(data: SyntheticPDF.render([changed, quay("South quay")]), permit: permit)
    #expect(try await update.resolve(north) == .missing(section: SourcePosition(page: 0, offset: 0)))
}

@Test @MainActor
func aUniquePassageCanMoveWhenItsNeighborChanges() async throws {
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    let original = SourcePDF(data: southOnly, permit: permit)
    let passage = try await original.readingPage(at: 0).passage(at: firstPoint)
    let moved = quay("South quay", before: "Inspect both dials.")
    let update = SourcePDF(data: SyntheticPDF.render([ProofPage(), moved]), permit: permit)
    #expect(try await update.resolve(passage) == .exact(SourcePosition(page: 1, offset: 38)))

    var continuation = ProofPage()
    continuation.line("Record the water level at noon.", y: 680)
    let unheaded = SourcePDF(data: SyntheticPDF.render([continuation]), permit: permit)
    let point = SourcePosition(page: 0, offset: 7)
    #expect(try await unheaded.resolve(passage) == .exact(point))
    let standalone = try await unheaded.readingPage(at: 0).passage(at: point)
    #expect(try await original.resolve(standalone) == .exact(firstPoint))
}

@Test(.libraryFixture) @MainActor
func localReplacementKeepsTheOriginalSectionUntilTheReaderChooses() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let file = space.root.appending(component: "Quays.pdf")
    try bothQuays.write(to: file)
    let files = LocalFiles()
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let original = try await reader.openFile(file, using: files)
    try await reader.showPage(0, at: firstPoint)
    try replaceFile(file, contents: southOnly)
    let offer = try #require(try await reader.replacement(using: files))
    let result = try await reader.acceptReplacement(offer, using: files)
    #expect(result == .needsChoice(.missing(section: nil)))
    let current = try reader.perform(.read)
    #expect(current.revision == original.revision && current.anchor == firstPoint)
}

@Test(.libraryFixture) @MainActor
func aLinkedUpdateCannotChangeTheDefaultToAConflictingSection() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    let link = try await store.startLink(
        PublisherURL("https://manuals.example.com/quays"), response: dates.response("public"), permit: permit)
    try await store.append(bothQuays, to: link.ticket)
    let item = try await store.finishLink(link).item
    try await reader.openSaved(item.id, from: store)
    try await reader.showPage(0, at: firstPoint)
    let attempt = try await store.prepareRefresh(item.id, permit: permit)
    let transfer = try await store.startResponse(attempt, response: dates.response("public", etag: "\"b\""))
    try await store.append(southOnly, to: transfer.ticket)
    _ = try await store.finishResponse(transfer)
    let update = try #require(try await reader.revisionChoices(in: store).first)
    try await reader.later(update, in: store)
    let result = try await reader.activate(update, in: store)
    #expect(result == .needsChoice(.missing(section: nil)))
    let current = try reader.perform(.read)
    #expect(current.revision == item.revision && current.anchor == firstPoint)
    #expect(try await store.item(item.id, permit: permit).revision == item.revision)
}

@Test(.libraryFixture) @MainActor
func aBookmarkRetainsItsSectionThroughRemovalAndReintroduction() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let file = space.root.appending(component: "Quays.pdf")
    try bothQuays.write(to: file)
    let files = LocalFiles()
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    try await reader.openFile(file, using: files)
    try await reader.showPage(0, at: firstPoint)
    _ = try await reader.rememberLocal(in: store, using: files)
    let saved = try await reader.addBookmark(in: store)
    try replaceFile(file, contents: southOnly)
    let offer = try #require(try await reader.replacement(using: files))
    try await reader.acceptReplacement(offer, using: files, resolution: .beginning)
    let start = try reader.perform(.read).anchor
    let mark = try #require(try await reader.bookmarks(in: store).first)
    #expect(try await reader.visit(mark, in: store) == .needsChoice(.missing(section: nil)))
    #expect(try reader.perform(.read).anchor == start)
    let kept = try #require(try await reader.bookmarks(in: store).first)
    #expect(kept.id == saved.id && !kept.isCurrentVersion && kept.position == firstPoint)
    #expect(try await reader.visit(kept, in: store, resolution: .beginning) == .displayed)

    // Both copies are back, but the original section is now second.
    try replaceFile(file, contents: SyntheticPDF.render([quay("South quay"), quay("North quay")]))
    let restored = try #require(try await reader.replacement(using: files))
    try await reader.acceptReplacement(restored, using: files, resolution: .beginning)
    let recovered = try #require(try await reader.bookmarks(in: store).first)
    #expect(recovered.id == saved.id)
    #expect(try await reader.visit(recovered, in: store) == .displayed)
    #expect(try reader.perform(.read).anchor == SourcePosition(page: 1, offset: 36))
}
