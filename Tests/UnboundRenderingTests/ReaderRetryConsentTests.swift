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

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [true, false]) @MainActor
func onlineRetryRequiresFreshConsentAfterAPeerChange(scope: Protection, settings: Bool) async throws {
    let fixture = try await SavedReader(
        [
            .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.inserted)),
            .init(404),
            .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.deleted)),
        ], scope: scope, policy: "public")
    defer { fixture.close() }
    let saved = try await fixture.save()
    let reader = try await fixture.cold()
    defer { reader.close() }
    try await #require(reader.restoreWindow(fixture.window)).value
    await reader.link.inspect()?.value
    try await #require(reader.link.check()).value
    let current = try #require(reader.link.onlineUpdate)
    try await #require(reader.acceptOnline(current)).value
    try #require(reader.problem == .publisher(.missing) && reader.canRetry)
    try #require(
        reader.publisherRecoveryDocument == saved.document
            && reader.display.reading?.revision == saved.revision)
    let stale = reader.recoveryActions
    try #require(stale.current === reader)
    let before = fixture.server.activity
    let store = try #require(reader.library.store)
    let peer = try await fixture.manager()
    defer { peer.close() }
    reader.readingOrderChanged(UUID())
    reader.linkedDocumentChanged(UUID(), removed: nil)
    try #require(stale.current === reader && !reader.isOpening)
    if settings {
        try await store.setUpdates(.automatic, for: saved.document, permit: peer.permit())
    } else {
        let writer = ReaderWindow(
            session: peer, client: LinkedLibrary(store: store, route: fixture.server.route))
        writer.checkFocus { true }
        try await #require(writer.reopenLinked(saved.document)).value
        try #require(writer.display.reading?.revision == saved.revision)
        try await writer.display.go(to: 2)
        try #require(await writer.finishWrites() && writer.display.progress.status == .saved)
    }
    try #require(reader.problem == .publisher(.missing) && reader.canRetry)
    try #require(
        reader.recoveryActions.current === reader && fixture.server.activity.received == before.received)
    #expect(stale.current == nil)
    let task = stale.retry()
    #expect(task == nil && !reader.isOpening)
    await task?.value
    #expect(fixture.server.activity.routed == before.routed)
    #expect(fixture.server.activity.received == before.received)
    #expect(reader.display.reading?.revision == saved.revision && reader.problem == .publisher(.missing))
    #expect(reader.display.reading?.origin != .onlineOnly)
    guard task == nil else { return }
    try await #require(reader.recoveryActions.retry()).value
    #expect(reader.display.reading?.origin == .onlineOnly && reader.problem == nil)
    #expect(fixture.server.activity.received == before.received + 1)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func updateRetryRequiresFreshConsentAfterAPeerChange(scope: Protection) async throws {
    let fixture = try await SavedReader(
        [
            .init(
                200, headers: ["Cache-Control": "no-cache", "ETag": "\"b\""],
                body: ReferenceManual.pdf(.inserted)),
            .init(404), .init(304),
        ], scope: scope, policy: "public")
    defer { fixture.close() }
    let saved = try await fixture.save()
    let reader = try await fixture.cold()
    defer { reader.close() }
    try await #require(reader.restoreWindow(fixture.window)).value
    await reader.link.inspect()?.value
    try await #require(reader.link.check()).value
    let choice = try #require(reader.versions.update)
    try await #require(reader.acceptUpdate(choice)).value
    try #require(
        reader.problem == .publisher(.missing) && reader.canRetry && reader.versions.update?.id == choice.id)
    let held = reader.recoveryActions
    try #require(held.current === reader)
    let baseline = fixture.server.activity
    let store = try #require(reader.library.store)
    let peer = try await fixture.manager()
    defer { peer.close() }
    try await store.setUpdates(.automatic, for: saved.document, permit: peer.permit())
    await reader.link.inspect()?.value
    try #require(reader.problem == .publisher(.missing) && reader.versions.update?.id == choice.id)
    try #require(
        reader.recoveryActions.current === reader && fixture.server.activity.received == baseline.received)
    #expect(held.current == nil)
    let task = held.retry()
    #expect(task == nil && !reader.isOpening)
    await task?.value
    #expect(fixture.server.activity.routed == baseline.routed)
    #expect(fixture.server.activity.received == baseline.received)
    #expect(reader.display.reading?.revision == saved.revision && reader.problem == .publisher(.missing))
    #expect(reader.display.reading?.revision != choice.id)
    guard task == nil else { return }
    try await #require(reader.recoveryActions.retry()).value
    #expect(reader.display.reading?.revision == choice.id && reader.problem == nil)
    #expect(fixture.server.activity.received == baseline.received + 1)
}
