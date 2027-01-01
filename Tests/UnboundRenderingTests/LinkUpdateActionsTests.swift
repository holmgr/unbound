import Foundation
import Testing
import UnboundCore
import UnboundFixtures

@testable import UnboundRendering

private enum LinkedReviewChange: CaseIterable {
    case repeatQuestion, scrollBack, differentPassage, renewAccess
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], LinkedReviewChange.allCases)
@MainActor private func retainedLinkedAnswersBelongToOneQuestion(
    scope: Protection, change: LinkedReviewChange
) async throws {
    let fixture = try await SavedReader(
        [.init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.duplicated))],
        scope: scope, policy: "public")
    defer { fixture.close() }
    let original = try await fixture.save(check: true)
    let reader = try await fixture.cold()
    defer { reader.close() }
    let session = reader.session
    func restore() async throws {
        try await #require(reader.restoreWindow(fixture.window)).value
        try await #require(reader.link.inspect()).value
    }
    try await restore()
    let offer = try #require(reader.versions.update)
    try await #require(reader.acceptUpdate(offer)).value
    let target = SourcePosition(page: 2, offset: original.anchor.offset)
    let question = PassageMatch.ambiguous([original.anchor, target])
    try #require(reader.versions.match == question)
    let choice = try #require(reader.versions.update)
    let resolution: RevisionResolution = change == .differentPassage ? .beginning : .match(target)
    let actions = reader.linkUpdateActions(for: choice)
    let answer = { actions.accept(resolution) }
    let focus = try #require(reader.display.focus)
    switch change {
    case .repeatQuestion: break
    case .scrollBack:
        _ = try reader.display.observeReaderViewport(SourcePosition(page: 1, offset: 335), from: focus)
        _ = try reader.display.observeReaderViewport(original.anchor, from: focus)
        try #require(
            reader.display.focus?.id == focus.id && reader.display.reading?.anchor == original.anchor)
    case .differentPassage:
        try await reader.display.follow(SourcePosition(page: 0, offset: 0), from: focus)
    case .renewAccess:
        if scope == .protected {
            let grant = try session.permit()
            session.lock()
            try #require(answer() == nil)
            try await session.unlock()
            try #require(try session.permit() !== grant)
            try await restore()
        } else {
            try await #require(reader.link.inspect()).value
        }
    }
    let latest = try #require(reader.versions.update)
    try #require(
        latest.id == choice.id && (latest.inspection != choice.inspection) == (change == .renewAccess))
    if change == .scrollBack || change == .differentPassage {
        try #require(reader.versions.match == nil && answer() == nil)
    }
    // A direct View Update can ask again even at the same passage.
    if change != .renewAccess || scope == .protected {
        try await #require(reader.acceptUpdate(latest)).value
    }
    let expected: PassageMatch = change == .differentPassage ? .missing(section: nil) : question
    try #require(reader.versions.match == expected)
    let late = answer()
    #expect(late == nil)
    await late?.value
    try #require(await reader.finishWrites())
    let fresh = LibraryStore(root: fixture.root, scope: scope)
    let saved = try await fresh.item(original.document, permit: session.permit(), restoring: session.id)
    #expect(saved.defaultRevision == original.revision && saved.revision == original.revision)
    try #require(reader.display.reading?.revision == original.revision && reader.versions.match == expected)

    let current = reader.linkUpdateActions(for: latest)
    try #require(current.accept() == nil)
    try await #require(current.accept(resolution)).value
    #expect(reader.display.reading?.revision == latest.id)
    #expect(reader.display.reading?.anchor.page == (change == .differentPassage ? 0 : 2))
    #expect(fixture.server.requests.count == 2)
}
