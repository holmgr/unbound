import Foundation
import Testing

@testable import UnboundCore
@testable import UnboundFixtures

@Test(arguments: [SearchDirection.forward, .backward]) @MainActor
func aScanAtTheStartingPageContributesCoverageOnlyOnce(direction: SearchDirection) async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    try await owner.open(OpenPDF(data: mixedScanPDF()))
    let start = try await owner.showPage(1)
    var steps: [Int] = []
    let result = try await owner.searchDocument("The first bud opened", direction: direction) { done, total in
        #expect(total == 3)
        steps.append(done)
    }
    guard case .incomplete(pages: 1, firstPage: 1) = result else {
        Issue.record("Expected only the image-only page to contribute a gap.")
        return
    }
    #expect(steps == [1, 2, 3])
    #expect(try owner.perform(.read).anchor == start.anchor)
    let hit = try #require(try await owner.find("A second impression", direction: direction))
    #expect(hit.position.page == 2 && hit.wrapped == (direction == .backward))
}

@Test @MainActor
func searchReturnsSourcePositionsForReflowedTextAndIgnoresGeneratedReaderLabels() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let opening = try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    let query = "same mark and record the time"
    let hit = try #require(try await owner.find(query.uppercased()))
    #expect(hit.position.page == 1)
    #expect(hit.utf16Count == query.utf16.count)
    #expect(!hit.wrapped)
    #expect(try owner.perform(.read).anchor == opening.anchor)
    let reading = try await owner.visit(hit)
    #expect(reading.anchor == hit.position)
    let slice = try await owner.slice(pages: 0..<4, for: reading.revision)
    let flow = try owner.read(slice)
    let start = try #require(flow.offset(for: hit.position))
    let selected = (flow.text as NSString).substring(with: NSRange(location: start, length: hit.utf16Count))
    #expect(selected == query)
    #expect(try await owner.find("View graphics on page") == nil)
    #expect(try await owner.find("  \t\n") == nil)
    #expect(try await owner.find("[a-z]*") == nil)
    #expect(try owner.perform(.read).anchor == hit.position)
}

@Test @MainActor
func nextPreviousAndWrappingCoverSamePageHitsAndThePassageUnderTheAnchor() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    var page = ProofPage()
    page.line("Here and here", y: 680)
    var last = ProofPage()
    last.line("Over here", y: 680)
    _ = try await owner.open(OpenPDF(data: SyntheticPDF.render([page, last])))
    let first = try #require(try await owner.find("here"))
    let second = try #require(try await owner.find("here", after: first))
    let third = try #require(try await owner.find("here", after: second))
    let wrap = try #require(try await owner.find("here", after: third))
    #expect(first.position == SourcePosition(page: 0, offset: 0))
    #expect(second.position == SourcePosition(page: 0, offset: 9))
    #expect(third.position == SourcePosition(page: 1, offset: 5))
    #expect(!first.wrapped && !second.wrapped && !third.wrapped)
    #expect(wrap.wrapped && wrap.position == first.position)
    let back = try #require(try await owner.find("here", after: first, direction: .backward))
    #expect(back.wrapped && back.position == third.position)
    let previous = try #require(try await owner.find("here", after: back, direction: .backward))
    #expect(!previous.wrapped && previous.position == second.position)
    let prefix = try #require(try await owner.find("re and"))
    try await owner.visit(prefix)
    let across = try #require(try await owner.find("Here and here"))
    #expect(across.position == first.position && across.wrapped)
}

@Test @MainActor
func searchAndActivationCannotEscapeTheOpeningOrFinishAfterCancellation() async throws {
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    defer { owner.close() }
    await #expect(throws: ReadingError.locked) { try await owner.find("") }
    try await owner.unlock()
    await #expect(throws: ReadingError.empty) { try await owner.find("test") }
    let request = OpenPDF(data: ReferenceManual.pdf(.original))
    let first = try await owner.open(request)
    let hit = try #require(try await owner.find("Compare the two readings"))
    let other = WindowSession(scope: .ordinary)
    _ = try await other.open(request)
    await #expect(throws: ReadingError.stale) { try await other.visit(hit) }
    _ = try await owner.open(request)
    await #expect(throws: ReadingError.stale) { try await owner.visit(hit) }
    await #expect(throws: ReadingError.stale) { try await owner.find("here", after: hit) }
    let cancelled = Task {
        try await owner.find(
            "Figure 1.",
            progress: { done, total in
                #expect(done == 1 && total == first.summary.pageCount)
                withUnsafeCurrentTask { $0?.cancel() }
            })
    }
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    #expect(try owner.perform(.read).anchor == first.anchor)
    await #expect(throws: ReadingError.locked) {
        try await owner.find("Compare the two", progress: { _, _ in owner.lock() })
    }
    await #expect(throws: ReadingError.locked) { try await owner.visit(hit) }
    await #expect(throws: ReadingError.locked) { try await owner.find("has content") }
    other.close()
}

@Test @MainActor
func searchStopsAsSoonAsTheFirstPageMatchesAndPreservesOriginalMode() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    _ = try await owner.open(OpenPDF(data: ScaleManual.text(), mode: .original))
    var scanned = 0
    let hit = try #require(try await owner.find("Station 1", progress: { done, _ in scanned = done }))
    #expect(scanned == 0)
    #expect(hit.position.page == 0)
    let last = try #require(try await owner.find("Record 2100.", after: hit, direction: .backward))
    #expect(last.position.page == 299)
    let reading = try await owner.visit(last)
    #expect(reading.mode == .original)
    #expect(reading.anchor == last.position)
}
