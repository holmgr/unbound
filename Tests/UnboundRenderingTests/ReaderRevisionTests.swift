import CryptoKit
import Foundation
import Testing
import UnboundCore
import UnboundFixtures

@testable import UnboundRendering

@MainActor private final class RevisionOwner: SessionAuthenticating {
    let key = SymmetricKey(size: .bits256)
    func authenticate() async throws -> SymmetricKey { key }
    func cancel() {}
}

@MainActor private final class ReadingPair {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let server: LocalPublisher
    let store: LibraryStore
    let client: LinkedLibrary
    let first: ReaderWindow
    let second: ReaderWindow
    let address = "https://manuals.example.com/book"
    private let owner = RevisionOwner()

    init(_ replies: [LocalPublisher.Reply], scope: Protection = .ordinary) async throws {
        server = try await ReaderFixture.publisher(
            [
                .init(200, headers: ["ETag": "\"a\""], body: ReferenceManual.pdf(.original))
            ] + replies)
        store = LibraryStore(root: root, scope: scope)
        client = LinkedLibrary(store: store, route: server.route)
        first = ReaderWindow(session: WindowSession(scope: scope, authenticator: owner), client: client)
        second = ReaderWindow(session: WindowSession(scope: scope, authenticator: owner), client: client)
    }

    func close() {
        first.close()
        second.close()
        server.stop()
        try? FileManager.default.removeItem(at: root)
    }

    func settle(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !condition() {
            guard ContinuousClock.now < deadline else { throw TransportFailure.timedOut }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    func openBoth() async throws {
        for window in [first, second] {
            if store.scope == .protected { try await window.session.unlock() }
            let draft = try #require(window.enterLink(address))
            try draft.choose(.manualOnly)
            let task = try #require(window.submitLink(draft))
            await task.value
            try await window.display.go(to: 1)
            let top = try #require(window.display.focus)
            try await window.display.follow(SourcePosition(page: 1, offset: 334), from: top)
            try await settle { window.link.status == .ready }
            #expect(await window.finishWrites())
        }
        #expect(server.requests.count == 1)
        let check = try #require(first.link.check())
        await check.value
        try await settle { self.first.link.choices.first != nil && self.second.link.choices.first != nil }
    }

    func reviewDuplicateInOriginal() async throws -> (RevisionChoice, SourcePosition) {
        try await openBoth()
        try await first.display.setMode(.original)
        let anchor = try #require(first.display.reading?.anchor)
        let target = SourcePosition(page: 2, offset: anchor.offset)
        let offer = try #require(first.versions.update)
        let review = try #require(first.acceptUpdate(offer))
        await review.value
        try await settle { self.first.link.status == .ready }
        try #require(first.versions.match == .ambiguous([anchor, target]))
        return (try #require(first.versions.update), target)
    }

    func viewOnFirstPage(_ offer: RevisionChoice) throws -> Task<Void, Never> {
        let focus = try #require(first.display.focus)
        first.display.observeOriginalPage(SourcePosition(page: 0, offset: 0), from: focus) {
            Issue.record("Page turn failed")
        }
        try #require(first.display.visiblePage == 0 && first.display.hasPendingOriginalPosition)
        try #require(first.versions.match == nil)
        return try #require(first.acceptUpdate(offer))
    }

    func restore(_ window: UUID) async throws -> ReaderWindow {
        let cold = LibraryStore(root: root, scope: store.scope)
        let session = WindowSession(scope: store.scope, id: window, authenticator: owner)
        if store.scope == .protected { try await session.unlock() }
        let reader = ReaderWindow(session: session, client: LinkedLibrary(store: cold, route: server.route))
        let opening = try #require(reader.restoreWindow(window))
        await opening.value
        try await settle { reader.link.status == .ready }
        #expect(await reader.finishWrites())
        return reader
    }
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func readerRevisionLaterSurvivesRestartOnlyInTheWindowThatChoseIt(scope: Protection) async throws {
    let pair = try await ReadingPair(
        [
            .init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.inserted)),
            .init(200, headers: ["ETag": "\"c\""], body: ReferenceManual.pdf(.duplicated)),
        ], scope: scope)
    defer { pair.close() }
    try await pair.openBoth()
    let one = pair.first
    let two = pair.second
    let before = try #require(one.display.reading)
    let focus = try #require(one.display.focus)
    let b = try #require(one.versions.update)
    #expect(!b.isDeferred && two.versions.update?.id == b.id)
    #expect(two.versions.later(b) == nil)
    let later = try #require(one.versions.later(b))
    #expect(one.versions.isDeferring && one.versions.later(b) == nil)
    #expect(one.hasPendingWrites)
    #expect(await one.finishWrites())
    await later.value
    #expect(!one.versions.isDeferring && one.versions.problem == nil)
    #expect(one.versions.update?.isDeferred == true && two.versions.update?.isDeferred == false)
    #expect(one.display.reading?.revision == before.revision && one.display.focus?.id == focus.id)
    #expect(one.versions.later(b) == nil)
    let window = one.session.id
    one.close()
    #expect(one.versions.update == nil && one.versions.later(b) == nil)
    let reopened = try await pair.restore(window)
    defer { reopened.close() }
    let old = try #require(reopened.versions.update)
    #expect(old.id == b.id && old.isDeferred)
    #expect(
        reopened.display.reading?.revision == before.revision
            && reopened.display.reading?.anchor == before.anchor)
    #expect(pair.server.requests.count == 2)
    let check = try #require(reopened.link.check())
    await check.value
    let newest = try #require(reopened.versions.update)
    #expect(newest.id != old.id && !newest.isDeferred)
    #expect(reopened.versions.later(old) == nil)
    #expect(reopened.display.reading?.revision == before.revision && pair.server.requests.count == 3)
}

@Test(.readerFixture) @MainActor
func readerRevisionRetriesTheSameDeferralWhenStorageReturnsDuringClose() async throws {
    let pair = try await ReadingPair([
        .init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.inserted))
    ])
    defer { pair.close() }
    try await pair.openBoth()
    let window = pair.first
    let choice = try #require(window.versions.update)
    let moved = pair.root.deletingLastPathComponent().appending(component: UUID().uuidString)
    let files = FileManager.default
    try files.moveItem(at: pair.root, to: moved)
    defer { try? files.removeItem(at: moved) }
    try Data([1]).write(to: pair.root)
    let attempt = try #require(window.versions.later(choice))
    #expect(await !window.finishWrites())
    await attempt.value
    #expect(window.versions.problem == .unavailable && !window.versions.isDeferring)
    #expect(window.hasPendingWrites)
    #expect(await !window.finishWrites())
    try files.removeItem(at: pair.root)
    try files.moveItem(at: moved, to: pair.root)
    window.retryWrite()
    #expect(await window.finishWrites())
    #expect(window.versions.problem == nil && !window.hasPendingWrites)
    let restored = try #require(try await window.session.revisionChoices(in: pair.store).first)
    #expect(restored.isDeferred && restored.id == choice.id && pair.server.requests.count == 2)
}

@Test(.readerFixture, arguments: [false, true]) @MainActor
func readerRevisionHoldsAnUnsavedLinkChoiceAcrossAnotherOpen(pin: Bool) async throws {
    let pair = try await ReadingPair([
        .init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.inserted))
    ])
    defer { pair.close() }
    try await pair.openBoth()
    let window = pair.first
    let before = try #require(window.display.reading)
    let item = try #require(window.link.item)
    let files = FileManager.default
    let moved = pair.root.deletingLastPathComponent().appending(component: UUID().uuidString)
    let local = files.temporaryDirectory.appending(component: UUID().uuidString + ".pdf")
    try ReferenceManual.pdf(.deleted).write(to: local)
    defer { try? files.removeItem(at: local) }
    try files.moveItem(at: pair.root, to: moved)
    defer { try? files.removeItem(at: moved) }
    try Data([1]).write(to: pair.root)
    let setting: WindowLink.Setting = pin ? .pin(true) : .updates(.automatic)
    let work = try #require(window.link.change(setting, for: item))
    #expect(window.hasPendingWrites)
    #expect(await !window.finishWrites())
    await work.value
    #expect(window.link.settingFailure == .unavailable && !window.link.isSavingSetting)
    #expect(window.hasPendingWrites)
    try files.removeItem(at: pair.root)
    try files.moveItem(at: moved, to: pair.root)
    await window.openFile(local).value
    #expect(window.display.reading?.revision == before.revision && window.canRetry)
    #expect(window.problem == .linkSettings && window.hasPendingWrites)
    let retried = try #require(window.retry())
    await retried.value
    #expect(!window.hasPendingWrites && window.problem == nil)
    #expect(window.display.reading?.origin == .local && window.display.reading?.revision != before.revision)
    let saved = try await pair.store.item(item.id, permit: window.session.permit())
    #expect(saved.isPinned == pin && saved.updates == (pin ? .manualOnly : .automatic))
    #expect(pair.server.requests.count == 2)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func readerRevisionViewUpdateMapsOnlyTheConsentingWindowAndRestoresBoth(scope: Protection) async throws {
    let pair = try await ReadingPair(
        [
            .init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.inserted))
        ], scope: scope)
    defer { pair.close() }
    try await pair.openBoth()
    let one = pair.first
    let two = pair.second
    let prior = try #require(one.display.reading)
    let focus = try #require(two.display.focus)
    let b = try #require(one.versions.update)
    #expect(two.acceptUpdate(b) == nil)
    let later = try #require(one.versions.later(b))
    await later.value
    #expect(one.acceptUpdate(b) == nil)
    let offer = try #require(one.versions.update)
    var style = ReaderStyle()
    style.pointSize = 23
    try one.setStyle(style)
    try await one.display.setMode(.original)
    let view = try #require(one.acceptUpdate(offer))
    #expect(one.acceptUpdate(offer) == nil)
    await view.value
    let next = SourcePosition(page: 2, offset: 334)
    let updated = try #require(one.display.reading)
    #expect(updated.revision == offer.id && updated.anchor == next)
    #expect(updated.style == style && updated.mode == .original)
    #expect(one.problem == nil && one.versions.update == nil)
    #expect(two.display.reading?.revision == prior.revision && two.display.focus?.id == focus.id)
    #expect(try await pair.store.item(prior.document, permit: one.session.permit()).revision == offer.id)
    #expect(await one.finishWrites())
    #expect(await two.finishWrites())
    one.close()
    two.close()
    let opened = try await pair.restore(one.session.id)
    defer { opened.close() }
    let old = try await pair.restore(two.session.id)
    defer { old.close() }
    #expect(opened.display.reading?.revision == offer.id && opened.display.reading?.anchor == next)
    #expect(opened.display.reading?.mode == .original && opened.display.reading?.style == style)
    #expect(old.display.reading?.revision == prior.revision && old.display.reading?.anchor == prior.anchor)
    #expect(old.versions.update?.id == offer.id && pair.server.requests.count == 2)
}

@Test(.readerFixture) @MainActor
func readerRevisionViewUpdateRequiresANewDecisionAfterTheReaderMoves() async throws {
    let pair = try await ReadingPair([
        .init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.duplicated))
    ])
    defer { pair.close() }
    try await pair.openBoth()
    let reader = pair.first
    let old = try #require(reader.display.reading)
    let offer = try #require(reader.versions.update)
    let points = [old.anchor, SourcePosition(page: 2, offset: 334)]
    #expect(reader.acceptUpdate(offer, resolution: .match(points[1])) == nil)
    let inspect = try #require(reader.acceptUpdate(offer))
    await inspect.value
    #expect(reader.versions.match == .ambiguous(points))
    #expect(reader.display.reading?.revision == old.revision)
    #expect(try await pair.store.item(old.document, permit: reader.session.permit()).revision == old.revision)
    try await reader.display.go(to: 0)
    #expect(reader.versions.match == nil)
    #expect(reader.acceptUpdate(offer, resolution: .beginning) == nil)
    try await reader.display.go(to: 1)
    let top = try #require(reader.display.focus)
    try await reader.display.follow(old.anchor, from: top)
    let again = try #require(reader.acceptUpdate(offer))
    await again.value
    #expect(reader.versions.match == .ambiguous(points))
    let jump = try #require(reader.acceptUpdate(offer, resolution: .match(points[1])))
    await jump.value
    #expect(reader.display.reading?.anchor == points[1] && reader.display.reading?.revision == offer.id)
    #expect(reader.versions.match == nil && pair.server.requests.count == 2)
}

@Test(.readerFixture, arguments: [false, true]) @MainActor
func readerRevisionRejectsAnOldMatchAsSoonAsOriginalTurnsThePage(queued: Bool) async throws {
    let pair = try await ReadingPair([
        .init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.duplicated))
    ])
    defer { pair.close() }
    let (offer, target) = try await pair.reviewDuplicateInOriginal()
    let reader = pair.first
    let before = try #require(reader.display.reading)
    let focus = try #require(reader.display.focus)
    let first = SourcePosition(page: 0, offset: 0)
    let pending = queued ? reader.acceptUpdate(offer, resolution: .match(target)) : nil
    try #require((pending != nil) == queued)
    reader.display.observeOriginalPage(first, from: focus) { Issue.record("Page turn failed") }
    try #require(reader.display.visiblePage == 0 && reader.display.reading?.anchor == before.anchor)
    #expect(reader.versions.match == nil)
    if let pending {
        await pending.value
    } else {
        let stale = reader.acceptUpdate(offer, resolution: .match(target))
        #expect(stale == nil)
        await stale?.value
    }
    await reader.display.waitForOriginalPosition()
    #expect(reader.versions.problem == nil)
    #expect(reader.problem == nil && !reader.isOpening)
    #expect(reader.display.reading?.anchor == first && reader.display.reading?.revision == before.revision)
    let same = try #require(reader.versions.update)
    try #require(same.id == offer.id)

    let review = try #require(reader.acceptUpdate(same))
    await review.value
    #expect(reader.versions.match == .missing(section: nil) && reader.versions.problem == nil)
    #expect(reader.display.reading?.revision == before.revision)
    let start = try #require(reader.acceptUpdate(same, resolution: .beginning))
    await start.value
    #expect(reader.display.reading?.revision == offer.id && reader.problem == nil)
    #expect(pair.second.display.reading?.revision == before.revision && pair.server.requests.count == 2)
}

@Test(.readerFixture) @MainActor
func readerRevisionKeepsAQuestionWhenAnOriginalPageTurnIsCancelled() async throws {
    let pair = try await ReadingPair([
        .init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.duplicated))
    ])
    defer { pair.close() }
    let (offer, target) = try await pair.reviewDuplicateInOriginal()
    let reader = pair.first
    let question = try #require(reader.versions.match)
    let anchor = try #require(reader.display.reading?.anchor)
    let focus = try #require(reader.display.focus)
    reader.display.observeOriginalPage(SourcePosition(page: 0, offset: 0), from: focus) {
        Issue.record("Cancelled turn failed")
    }
    #expect(reader.versions.match == nil)
    let stale = reader.acceptUpdate(offer, resolution: .beginning)
    try #require(stale == nil)
    reader.display.observeOriginalPage(anchor, from: focus) { Issue.record("Return failed") }
    #expect(!reader.display.hasPendingOriginalPosition && reader.versions.match == question)
    let use = try #require(reader.acceptUpdate(offer, resolution: .match(target)))
    await use.value
    #expect(reader.display.reading?.revision == offer.id && reader.display.reading?.anchor == target)
    #expect(reader.versions.problem == nil && reader.problem == nil && pair.server.requests.count == 2)
}

@Test(.readerFixture) @MainActor
func readerRevisionImmediateViewUsesTheNewOriginalPageAndStillAllowsLater() async throws {
    let pair = try await ReadingPair([
        .init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.duplicated))
    ])
    defer { pair.close() }
    let (offer, target) = try await pair.reviewDuplicateInOriginal()
    let reader = pair.first
    let before = try #require(reader.display.reading)
    let view = try pair.viewOnFirstPage(offer)
    #expect(reader.isOpening && reader.acceptUpdate(offer) == nil)
    await view.value
    await reader.display.waitForOriginalPosition()
    #expect(reader.display.reading?.anchor == SourcePosition(page: 0, offset: 0))
    #expect(reader.display.progress.status == .saved && reader.display.reading?.revision == before.revision)
    #expect(reader.versions.match == .missing(section: nil))
    #expect(reader.versions.problem == nil && reader.problem == nil)
    #expect(reader.acceptUpdate(offer, resolution: .match(target)) == nil)
    let later = try #require(reader.versions.later(offer))
    await later.value
    #expect(reader.versions.update?.isDeferred == true && reader.versions.match == nil)
    #expect(reader.display.reading?.revision == before.revision && pair.server.requests.count == 2)
}

@Test(.readerFixture, arguments: [false, true]) @MainActor
func readerRevisionImmediateViewStopsWhenAnotherTurnWinsOrTheUserCancels(cancel: Bool) async throws {
    let pair = try await ReadingPair([
        .init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.duplicated))
    ])
    defer { pair.close() }
    let (offer, _) = try await pair.reviewDuplicateInOriginal()
    let reader = pair.first
    let before = try #require(reader.display.reading)
    let focus = try #require(reader.display.focus)
    let view = try pair.viewOnFirstPage(offer)
    if cancel {
        reader.cancelOpen()
    } else {
        reader.display.observeOriginalPage(SourcePosition(page: 3, offset: 0), from: focus) {
            Issue.record("Next page turn failed")
        }
    }
    await view.value
    await reader.display.waitForOriginalPosition()
    #expect(reader.display.reading?.anchor.page == (cancel ? 0 : 3))
    #expect(reader.versions.match == nil && reader.versions.problem == nil && reader.problem == nil)
    #expect(reader.display.reading?.revision == before.revision && !reader.isOpening)
    #expect(reader.versions.update?.id == offer.id && pair.server.requests.count == 2)
}

@Test(.readerFixture, arguments: [false, true]) @MainActor
func readerRevisionImmediateViewHonorsPublisherSupersessionAndLock(lock: Bool) async throws {
    let pair = try await ReadingPair(
        [
            .init(
                200, headers: ["ETag": "\"b\"", "Cache-Control": "no-cache"],
                body: ReferenceManual.pdf(.duplicated)),
            .init(304),
            .init(200, headers: ["ETag": "\"c\""], body: ReferenceManual.pdf(.deleted), hold: lock),
        ], scope: .protected)
    defer { pair.close() }
    let (offer, _) = try await pair.reviewDuplicateInOriginal()
    let reader = pair.first
    let before = try #require(reader.display.reading)
    let view = try pair.viewOnFirstPage(offer)
    try await pair.settle { pair.server.requests.count == 4 || !reader.isOpening }
    try #require(pair.server.requests.count == 4)
    if lock { reader.session.lock() }
    await view.value
    #expect(reader.problem == nil && !reader.isOpening && !reader.canRetry)
    #expect(reader.versions.match == nil && reader.acceptUpdate(offer) == nil)
    if lock {
        #expect(reader.display.reading == nil && reader.versions.update == nil)
        #expect(reader.versions.problem == nil)
        try await reader.session.unlock()
        #expect(reader.acceptUpdate(offer) == nil)
    } else {
        let next = try #require(reader.versions.update)
        #expect(next.id != offer.id && reader.versions.problem == .superseded)
        #expect(reader.display.reading?.revision == before.revision)
        #expect(reader.display.reading?.anchor.page == 0)
    }
    let saved = try await pair.store.item(before.document, permit: pair.second.session.permit())
    #expect(saved.defaultRevision == before.revision)
    #expect(pair.server.requests.map { $0.fields["if-none-match"] } == [nil, "\"a\"", "\"b\"", "\"b\""])
}

@Test(.readerFixture) @MainActor
func readerRevisionViewUpdateRejectsAReplacementDuringValidation() async throws {
    let pair = try await ReadingPair(
        [
            .init(
                200, headers: ["ETag": "\"b\"", "Cache-Control": "no-cache"],
                body: ReferenceManual.pdf(.inserted)),
            .init(
                200, headers: ["ETag": "\"c\"", "Cache-Control": "no-cache"],
                body: ReferenceManual.pdf(.deleted)),
            .init(304), .init(304),
        ], scope: .protected)
    defer { pair.close() }
    try await pair.openBoth()
    let reader = pair.first
    let prior = try #require(reader.display.reading)
    let b = try #require(reader.versions.update)
    let attempt = try #require(reader.acceptUpdate(b))
    await attempt.value
    #expect(reader.versions.problem == .superseded && reader.problem == nil && !reader.canRetry)
    #expect(
        reader.display.reading?.revision == prior.revision && reader.display.reading?.anchor == prior.anchor)
    let c = try #require(reader.versions.update)
    #expect(c.id != b.id && c.reuse == .connectionRequired && reader.acceptUpdate(b) == nil)
    let inspect = try #require(reader.acceptUpdate(c))
    await inspect.value
    try await pair.settle { reader.link.status == .ready }
    #expect(reader.versions.match == .missing(section: nil) && reader.versions.problem == nil)
    let current = try #require(reader.versions.update)
    let start = try #require(reader.acceptUpdate(current, resolution: .beginning))
    await start.value
    #expect(reader.display.reading?.revision == c.id && reader.display.reading?.page.index == 0)
    #expect(
        pair.server.requests.map { $0.fields["if-none-match"] } == [nil, "\"a\"", "\"b\"", "\"c\"", "\"c\""])
    reader.session.lock()
    #expect(reader.versions.update == nil && reader.versions.problem == nil && reader.versions.match == nil)
    #expect(reader.acceptUpdate(current) == nil)
}

@Test(.readerFixture, arguments: [false, true], [false, true]) @MainActor
func readerRevisionRetryStaysWithTheReviewedOriginalPassage(answered: Bool, pending: Bool) async throws {
    let pair = try await ReadingPair([
        .init(
            200, headers: ["ETag": "\"b\"", "Cache-Control": "no-cache"],
            body: ReferenceManual.pdf(.duplicated)),
        .init(304), .init(404), .init(304),
    ])
    defer { pair.close() }
    let (offer, target) = try await pair.reviewDuplicateInOriginal()
    let reader = pair.first
    let before = try #require(reader.display.reading)
    let focus = try #require(reader.display.focus)
    let resolution: RevisionResolution = answered ? .match(target) : .automatic
    let attempt = try #require(reader.acceptUpdate(offer, resolution: resolution))
    await attempt.value
    try #require(reader.problem == .publisher(.missing) && reader.canRetry)
    reader.display.observeOriginalPage(SourcePosition(page: 0, offset: 0), from: focus) {
        Issue.record("Page turn failed")
    }
    if !pending { await reader.display.waitForOriginalPosition() }
    let retry = reader.retry()
    #expect(retry == nil)
    await retry?.value
    await reader.display.waitForOriginalPosition()
    #expect(reader.problem == nil && !reader.canRetry)
    #expect(reader.versions.problem == nil && reader.versions.match == nil)
    try #require(pair.server.requests.count == 4)
    let current = try #require(reader.versions.update)
    try #require(current.id == offer.id)
    let review = try #require(reader.acceptUpdate(current))
    await review.value
    try await pair.settle { reader.link.status == .ready }
    #expect(reader.versions.match == .missing(section: nil) && reader.problem == nil)
    #expect(reader.display.reading?.revision == before.revision && pair.server.requests.count == 5)
}

@Test(.readerFixture) @MainActor
func readerRevisionRetryStillExplainsAnActualPeerReplacementAfterNavigation() async throws {
    let pair = try await ReadingPair([
        .init(
            200, headers: ["ETag": "\"b\"", "Cache-Control": "no-cache"],
            body: ReferenceManual.pdf(.duplicated)),
        .init(304), .init(404),
        .init(200, headers: ["ETag": "\"c\""], body: ReferenceManual.pdf(.deleted)),
    ])
    defer { pair.close() }
    let (offer, target) = try await pair.reviewDuplicateInOriginal()
    let reader = pair.first
    let before = try #require(reader.display.reading)
    let attempt = try #require(reader.acceptUpdate(offer, resolution: .match(target)))
    await attempt.value
    try #require(reader.problem == .publisher(.missing) && reader.canRetry)
    try await reader.display.go(to: 0)
    let refresh = try #require(pair.second.link.check())
    await refresh.value
    try await pair.settle { reader.versions.update.map { $0.id != offer.id } == true }
    #expect(reader.retry() == nil && reader.versions.problem == .superseded)
    #expect(reader.problem == nil && !reader.canRetry && reader.versions.match == nil)
    #expect(reader.display.reading?.revision == before.revision && pair.server.requests.count == 5)
}

@Test(.readerFixture) @MainActor
func readerRevisionViewUpdateRetriesOnlyTheRequestedCopyAfterAnOutage() async throws {
    let pair = try await ReadingPair([
        .init(
            200, headers: ["ETag": "\"b\"", "Cache-Control": "no-cache"], body: ReferenceManual.pdf(.inserted)
        ),
        .init(404), .init(304),
    ])
    defer { pair.close() }
    try await pair.openBoth()
    let reader = pair.first
    let prior = try #require(reader.display.reading)
    let b = try #require(reader.versions.update)
    let request = try #require(reader.acceptUpdate(b))
    await request.value
    #expect(reader.problem == .publisher(.missing) && reader.canRetry && reader.versions.update?.id == b.id)
    #expect(
        reader.display.reading?.revision == prior.revision && reader.display.reading?.anchor == prior.anchor)
    let retry = try #require(reader.retry())
    await retry.value
    #expect(reader.problem == nil && reader.display.reading?.revision == b.id)
    #expect(pair.server.requests.map { $0.fields["if-none-match"] } == [nil, "\"a\"", "\"b\"", "\"b\""])
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func readerRevisionViewUpdateCanBeCancelledAndCannotOutliveAuthorization(scope: Protection) async throws {
    let pair = try await ReadingPair(
        [
            .init(
                200, headers: ["ETag": "\"b\"", "Cache-Control": "no-cache"],
                body: ReferenceManual.pdf(.inserted)),
            .init(200, hold: true),
        ], scope: scope)
    defer { pair.close() }
    try await pair.openBoth()
    let reader = pair.first
    let prior = try #require(reader.display.reading)
    let b = try #require(reader.versions.update)
    let request = try #require(reader.acceptUpdate(b))
    try await pair.settle { pair.server.requests.count == 3 }
    #expect(reader.openingHost == "manuals.example.com" && reader.isOpening)
    if scope == .ordinary { reader.cancelOpen() } else { reader.session.lock() }
    await request.value
    #expect(reader.transfer == nil && reader.openingHost == nil && !reader.isOpening)
    #expect(reader.problem == nil && !reader.canRetry)
    if scope == .ordinary {
        #expect(
            reader.display.reading?.revision == prior.revision
                && reader.display.reading?.anchor == prior.anchor)
    } else {
        #expect(
            reader.display.reading == nil && reader.versions.update == nil && reader.acceptUpdate(b) == nil)
    }
    #expect(
        try await pair.store.item(prior.document, permit: pair.second.session.permit()).revision
            == prior.revision)
    #expect(pair.server.requests.count == 3)
}

@Test(.readerFixture, arguments: [false, true]) @MainActor
func pendingFindCannotMoveThePageUnderContentsOrPreviousVersions(contents: Bool) async throws {
    let pair = try await ReadingPair(
        [.init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.inserted))])
    defer { pair.close() }
    try await pair.openBoth()
    let reader = pair.first
    let update = try #require(reader.versions.update)
    let task = try #require(reader.acceptUpdate(update))
    await task.value
    try await pair.settle { reader.canShowPreviousVersions }
    try await reader.display.go(to: 0)
    let initial = try #require(reader.display.focus)
    try reader.finder.begin()
    try reader.finder.edit("Compare the two readings")
    let pending = try reader.finder.search()
    try #require(reader.finder.isSearching)
    if contents {
        let headings = try reader.pages.show()
        await pending.value
        await headings.value
        #expect(reader.pages.isPresented)
        reader.pages.dismiss()
    } else {
        let token = try #require(reader.showPreviousVersions())
        await pending.value
        #expect(reader.versions.previousID == token)
        reader.versions.dismissPrevious(token)
    }
    #expect(reader.finder.focus == nil && reader.finder.query.isEmpty)
    #expect(reader.display.focus?.id == initial.id)
    #expect(reader.display.reading?.anchor.page == 0)
    #expect(try reader.session.perform(.inspect).anchor.page == 0)
    try reader.finder.begin()
    try reader.finder.edit("Compare the two readings")
    try await reader.finder.search().value
    #expect(reader.display.reading?.anchor.page == 2)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func readerPreviousVersionsNeedFreshConsentAndRestoreOnlyTheChoosingWindow(scope: Protection) async throws {
    let pair = try await ReadingPair(
        [.init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.inserted))], scope: scope)
    defer { pair.close() }
    try await pair.openBoth()
    let one = pair.first
    let two = pair.second
    let a = try #require(one.display.reading)
    #expect(one.showPreviousVersions() == nil)
    let update = try #require(one.versions.update)
    let task = try #require(one.acceptUpdate(update))
    await task.value
    try await pair.settle { one.link.status == .ready && one.versions.previous.first != nil }
    let b = try #require(one.display.reading)
    try #require(b.revision == update.id)
    let other = try #require(two.versions.update)
    let accept = try #require(two.acceptUpdate(other))
    await accept.value
    try await pair.settle { two.link.status == .ready && one.link.status == .ready }
    let sibling = try #require(two.display.reading)
    let otherFocus = try #require(two.display.focus)
    try #require(sibling.revision == b.revision)
    try await one.display.go(to: 3)
    #expect(await one.finishWrites())
    let focus = try #require(one.display.focus)
    let old = try #require(one.versions.previous.first)
    try #require(old.id == a.revision && old.hasPreviousPosition)
    #expect(one.acceptUpdate(old) == nil)
    let dismissed = try #require(one.showPreviousVersions())
    #expect(!one.canReceiveDrop && !one.canEnterLink)
    #expect(one.showPreviousVersions() == nil)
    one.showLibrary()
    #expect(one.libraryID == nil)
    one.versions.dismissPrevious(dismissed)
    #expect(one.display.focus?.id == focus.id && one.display.reading?.revision == b.revision)
    let token = try #require(one.showPreviousVersions())
    #expect(token != dismissed)
    one.versions.dismissPrevious(dismissed)
    #expect(one.versions.previousID == token)
    #expect(one.returnToVersion(old, from: dismissed) == nil)
    #expect(two.returnToVersion(old, from: token) == nil)
    #expect(one.returnToVersion(update, from: token) == nil)
    if scope == .protected {
        one.session.lock()
        #expect(one.versions.previousID == nil && one.versions.previous.isEmpty)
        #expect(one.returnToVersion(old, from: token) == nil)
        try await one.session.unlock()
        #expect(one.returnToVersion(old, from: token) == nil)
        await one.restoreWindow(one.session.id)?.value
        try await pair.settle { one.link.status == .ready && one.versions.previous.first != nil }
    }
    let current = try #require(one.versions.previous.first)
    let review = try #require(scope == .protected ? one.showPreviousVersions() : one.versions.previousID)
    let restore = try #require(one.returnToVersion(current, from: review, resolution: .previousPosition))
    await restore.value
    try await pair.settle { one.link.status == .ready && one.versions.update != nil }
    #expect(one.versions.previousID == nil && one.problem == nil)
    #expect(one.display.reading?.revision == a.revision && one.display.reading?.anchor == a.anchor)
    #expect(
        two.display.reading?.revision == sibling.revision && two.display.reading?.anchor == sibling.anchor)
    #expect(two.display.focus?.id == otherFocus.id)
    let item = try await pair.store.item(a.document, permit: one.session.permit())
    #expect(item.defaultRevision == a.revision && item.publisher == b.revision)
    #expect(pair.server.requests.count == 2)
}

@Test(.readerFixture) @MainActor
func readerPreviousVersionsWithholdTheOldQuestionWhileOriginalTurnsThePage() async throws {
    let pair = try await ReadingPair([
        .init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.inserted))
    ])
    defer { pair.close() }
    try await pair.openBoth()
    let reader = pair.first
    let update = try #require(reader.versions.update)
    await reader.acceptUpdate(update)?.value
    try await pair.settle { reader.canShowPreviousVersions }
    try await reader.display.go(to: 1, mode: .original)
    let focus = try #require(reader.display.focus)
    let previous = try #require(reader.versions.previous.first)
    let token = try #require(reader.showPreviousVersions())
    let review = try #require(reader.returnToVersion(previous, from: token))
    await review.value
    let question = try #require(reader.versions.previousID)
    try #require(reader.versions.previousMatch != nil)

    reader.display.observeOriginalPage(SourcePosition(page: 0, offset: 0), from: focus) {
        Issue.record("Page turn failed")
    }
    try #require(reader.display.hasPendingOriginalPosition)
    #expect(reader.versions.previousID == nil && reader.versions.previousMatch == nil)
    #expect(!reader.versions.canReturn(to: previous) && !reader.canShowPreviousVersions)
    #expect(reader.showPreviousVersions() == nil)
    let stale = reader.returnToVersion(previous, from: question, resolution: .beginning)
    #expect(stale == nil)
    await stale?.value
    await reader.display.waitForOriginalPosition()
    #expect(reader.problem == nil && reader.display.reading?.revision == update.id)
    let fresh = try #require(reader.showPreviousVersions())
    #expect(fresh != question && reader.versions.previousMatch == nil)
    #expect(reader.returnToVersion(previous, from: question, resolution: .previousPosition) == nil)
    #expect(pair.server.requests.count == 2)
}

@Test(.readerFixture) @MainActor
func readerPreviousVersionsKeepAnUnresolvedPassageUntilTheReaderChooses() async throws {
    let pair = try await ReadingPair([
        .init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.inserted))
    ])
    defer { pair.close() }
    try await pair.openBoth()
    let reader = pair.first
    let a = try #require(reader.display.reading)
    let update = try #require(reader.versions.update)
    let advance = try #require(reader.acceptUpdate(update))
    await advance.value
    try await pair.settle { reader.link.status == .ready && reader.versions.previous.first != nil }
    try await reader.display.go(to: 1)
    let start = try #require(reader.display.focus)
    try await reader.display.follow(SourcePosition(page: 1, offset: 75), from: start)
    let page = try #require(reader.display.reading)
    let previous = try #require(reader.versions.previous.first)
    let token = try #require(reader.showPreviousVersions())
    #expect(reader.returnToVersion(previous, from: token, resolution: .beginning) == nil)
    let attempt = try #require(reader.returnToVersion(previous, from: token))
    await attempt.value
    try #require(reader.versions.previousMatch != nil)
    #expect(reader.versions.match == nil)
    #expect(
        reader.display.reading?.anchor == page.anchor && reader.display.reading?.revision == page.revision)
    #expect(
        try await pair.store.item(a.document, permit: reader.session.permit()).defaultRevision == update.id)
    let decision = try #require(reader.versions.previousID)
    #expect(reader.returnToVersion(previous, from: token, resolution: .beginning) == nil)
    #expect(reader.returnToVersion(previous, from: decision, resolution: .match(a.anchor)) == nil)
    let beginning = try #require(reader.returnToVersion(previous, from: decision, resolution: .beginning))
    await beginning.value
    #expect(reader.display.reading?.revision == a.revision && reader.display.reading?.anchor.page == 0)
    #expect(reader.versions.previousID == nil && reader.versions.previousMatch == nil)
    #expect(pair.server.requests.count == 2)
}

@Test(.readerFixture, arguments: [false, true]) @MainActor
func readerRevisionWaitsForABookmarkBeforeUpdatingOrRollingBack(rollback: Bool) async throws {
    let pair = try await ReadingPair([
        .init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.inserted))
    ])
    defer { pair.close() }
    try await pair.openBoth()
    let reader = pair.first
    let update = try #require(reader.versions.update)
    if rollback {
        await reader.acceptUpdate(update)?.value
        try await pair.settle { reader.canShowPreviousVersions }
        try #require(await reader.finishWrites())
    }
    let before = try #require(reader.display.reading)
    let files = FileManager.default
    let aside = files.temporaryDirectory.appending(component: UUID().uuidString)
    try files.moveItem(at: pair.root, to: aside)
    defer { try? files.removeItem(at: aside) }
    try Data([1]).write(to: pair.root)
    if rollback {
        let choice = try #require(reader.versions.previous.first)
        let token = try #require(reader.showPreviousVersions())
        let opening = try #require(reader.returnToVersion(choice, from: token))
        let edit = try #require(reader.addBookmark())
        await opening.value
        await edit.value
    } else {
        await reader.addBookmark()?.value
        await reader.acceptUpdate(update)?.value
    }
    #expect(reader.display.reading?.revision == before.revision)
    #expect(reader.problem == .bookmark && reader.canRetry && reader.hasPendingWrites)
    #expect(reader.bookmarks.state == .failed(.save))
    try files.removeItem(at: pair.root)
    try files.moveItem(at: aside, to: pair.root)
    let retry = try #require(reader.retry())
    await retry.value
    if rollback {
        // A rollback retry requests fresh consent on the original version.
        #expect(reader.display.reading?.revision == before.revision)
        let review = try #require(reader.versions.previousID)
        let previous = try #require(reader.versions.previous.first)
        await reader.returnToVersion(previous, from: review)?.value
    }
    #expect(reader.problem == nil && reader.display.reading?.revision != before.revision)
    #expect(await reader.finishWrites())
    let rows = try await reader.session.bookmarks(in: pair.store)
    #expect(rows.count == 1 && rows.first?.position == before.anchor)
    #expect(rows.first?.isCurrentVersion == false && pair.server.requests.count == 2)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [false, true]) @MainActor
func selectingAPassageDuringValidationWithdrawsTheLinkedAnswer(scope: Protection, move: Bool)
    async throws
{
    let pair = try await ReadingPair(
        [
            .init(
                200, headers: ["ETag": "\"b\"", "Cache-Control": "no-cache"],
                body: ReferenceManual.pdf(.duplicated)),
            .init(304), .init(304),
        ], scope: scope)
    defer { pair.close() }
    let (choice, target) = try await pair.reviewDuplicateInOriginal()
    let reader = pair.first
    let prior = try #require(reader.display.reading)
    let focus = try #require(reader.display.focus)
    let gate = ExtractionGate()
    defer { gate.release() }
    gate.close()
    let opening = try #require(reader.acceptUpdate(choice, resolution: .match(target)))
    try await pair.settle { pair.server.requests.count == 4 }
    try #require(reader.isOpening)
    let selected = SourcePosition(page: prior.anchor.page, offset: prior.anchor.offset + (move ? 1 : 0))
    let selection = try reader.display.selectInOriginal(selected, from: focus)
    try #require(reader.versions.match == nil && selection.id != focus.id)
    gate.release()
    await opening.value
    try #require(await reader.finishWrites())
    #expect(reader.display.focus?.id == selection.id && reader.display.reading?.revision == prior.revision)
    #expect(reader.versions.update?.id == choice.id && reader.versions.problem == nil)
    #expect(reader.problem == nil && !reader.isOpening)
    let saved = try await pair.store.item(prior.document, permit: pair.second.session.permit())
    #expect(saved.defaultRevision == prior.revision && pair.server.requests.count == 4)
    let cold = try await pair.restore(reader.session.id)
    defer { cold.close() }
    #expect(cold.display.reading?.revision == prior.revision && cold.display.reading?.anchor == selected)
}

private enum PendingQuestion: CaseIterable {
    case cancel, scrollAndReturn, unchanged
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], PendingQuestion.allCases)
@MainActor private func cachedMappingReturnsOnlyTheCurrentQuestion(
    scope: Protection, action: PendingQuestion
) async throws {
    let pair = try await ReadingPair(
        [.init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.duplicated))],
        scope: scope)
    defer { pair.close() }
    try await pair.openBoth()
    let reader = pair.first
    let session = reader.session
    let prior = try session.perform(.inspect)
    let choice = try #require(reader.versions.update)
    let gate = ExtractionGate()
    defer { gate.release() }
    gate.close()
    // activate reserves its open ticket on this actor before visiting the store.
    var started = false
    let work = Task {
        started = true
        return try await session.activate(choice, in: pair.store)
    }
    try await pair.settle { started }
    switch action {
    case .cancel: try #require(session.cancelOpen())
    case .scrollAndReturn:
        let top = SourcePosition(page: prior.anchor.page, offset: 0)
        try #require(prior.anchor != top)
        try session.perform(.move(revision: prior.revision, to: top))
        try session.perform(.move(revision: prior.revision, to: prior.anchor))
    case .unchanged: break
    }
    gate.release()
    do {
        let result = try await work.value
        guard case .needsChoice(.ambiguous(let points)) = result else { throw ReadingError.invalidPosition }
        #expect(action == .unchanged && points.count == 2)
    } catch is CancellationError {
        #expect(action != .unchanged)
    } catch ReadingError.stale {
        #expect(action != .unchanged)
    }
    let current = try session.perform(.inspect)
    #expect(current.revision == prior.revision && current.anchor == prior.anchor)
    let saved = try await pair.store.item(prior.document, permit: session.permit())
    #expect(saved.defaultRevision == prior.revision && pair.server.requests.count == 2)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [false, true])
@MainActor private func scrollingBackCannotReviveALinkedAnswer(scope: Protection, retry: Bool) async throws {
    let pair = try await ReadingPair(
        [
            .init(
                200, headers: ["ETag": "\"b\"", "Cache-Control": "no-cache"],
                body: ReferenceManual.pdf(.duplicated)),
            .init(304), .init(retry ? 404 : 304), .init(304),
        ], scope: scope)
    defer { pair.close() }
    try await pair.openBoth()
    let reader = pair.first
    let old = try #require(reader.display.reading)
    let focus = try #require(reader.display.focus)
    let target = SourcePosition(page: 2, offset: old.anchor.offset)
    let offer = try #require(reader.versions.update)
    try await #require(reader.acceptUpdate(offer)).value
    try await pair.settle { reader.link.status == .ready }
    try #require(reader.versions.match == .ambiguous([old.anchor, target]))
    let current = try #require(reader.versions.update)
    let pending = try #require(reader.acceptUpdate(current, resolution: .match(target)))
    if retry {
        await pending.value
        try #require(reader.problem == .publisher(.missing) && reader.canRetry)
    }
    let top = SourcePosition(page: old.anchor.page, offset: 0)
    _ = try reader.display.observeReaderViewport(top, from: focus)
    try #require(reader.display.reading?.anchor == top && reader.versions.match == nil)
    _ = try reader.display.observeReaderViewport(old.anchor, from: focus)
    try #require(reader.display.focus?.id == focus.id && reader.display.reading?.anchor == old.anchor)
    if retry {
        try #require(await reader.finishWrites())
        await reader.recoveryActions.retry()?.value
    } else {
        await pending.value
    }
    try #require(await reader.finishWrites())
    #expect(reader.versions.match == nil && reader.versions.update?.id == offer.id)
    #expect(reader.display.reading?.revision == old.revision && reader.problem == nil)
    #expect(pair.server.requests.count == (retry ? 4 : 3))
    let saved = try await pair.store.item(
        old.document, permit: reader.session.permit(), restoring: reader.session.id)
    #expect(saved.defaultRevision == old.revision && saved.revision == old.revision)
}
