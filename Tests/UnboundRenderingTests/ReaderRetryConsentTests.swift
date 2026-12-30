import Foundation
import Testing
import UnboundCore
import UnboundFixtures

@testable import UnboundRendering

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [false, true]) @MainActor
func aPublisherRetryCannotReplaceAnUnsubmittedAddress(scope: Protection, afterFailure: Bool) async throws {
    let replies: [LocalPublisher.Reply] = afterFailure ? [.init(404), .init(304)] : [.init(304)]
    let fixture = try await SavedReader(replies, scope: scope)
    defer { fixture.close() }
    let old = try await fixture.save()
    let reader = try await fixture.cold()
    defer { reader.close() }
    try await #require(reader.restoreWindow(fixture.window)).value
    try #require(reader.problem == .publisher(.restricted))
    if afterFailure {
        try await #require(reader.recoveryActions.retry()).value
        try #require(reader.problem == .publisher(.missing))
    }
    let action = reader.recoveryActions
    try #require(action.current === reader && reader.publisherRecoveryDocument == old.document)
    let before = fixture.server.activity
    let draft = try #require(reader.enterLink("https://manuals.example.com/unsubmitted"))
    try #require(reader.linkDraft === draft && !draft.text.isEmpty)
    #expect(action.current == nil && !reader.canRetry)
    let obscured = reader.recoveryActions
    let task = action.retry()
    #expect(task == nil && !reader.isOpening)
    await task?.value
    #expect(reader.linkDraft === draft && !draft.text.isEmpty)
    let unchanged = reader.display.reading == nil && reader.publisherRecoveryDocument == old.document
    #expect(unchanged)
    #expect(reader.display.reading?.revision != old.revision)
    #expect(fixture.server.activity.routed == before.routed)
    #expect(fixture.server.activity.received == before.received)
    guard task == nil else { return }
    #expect(reader.retry() == nil)
    reader.dismissLink(draft)
    #expect(action.current == nil && obscured.current == nil)
    try #require(reader.canRetry)
    try await #require(reader.recoveryActions.retry()).value
    #expect(reader.display.reading?.anchor == old.anchor)
    #expect(fixture.server.activity.received == before.received + 1)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func returningFromLibraryRequiresANewPublisherDecision(scope: Protection) async throws {
    let fixture = try await SavedReader([.init(304)], scope: scope)
    defer { fixture.close() }
    let old = try await fixture.save()
    let reader = try await fixture.cold()
    defer { reader.close() }
    try await #require(reader.restoreWindow(fixture.window)).value
    let before = reader.recoveryActions
    try #require(before.current === reader && reader.publisherRecoveryDocument == old.document)
    let activity = fixture.server.activity
    reader.showLibrary()
    let token = try #require(reader.libraryID)
    let covered = reader.recoveryActions
    #expect(before.current == nil && covered.current == nil && !reader.canRetry)
    try #require(reader.dismissLibrary(token))
    #expect(before.current == nil && covered.current == nil)
    #expect(fixture.server.activity.received == activity.received)
    try await #require(reader.recoveryActions.retry()).value
    #expect(reader.display.reading?.anchor == old.anchor)
    #expect(fixture.server.activity.received == activity.received + 1)
}
