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
        server = try await LocalPublisher.start(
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

@Test(arguments: [Protection.ordinary, .protected]) @MainActor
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

@Test @MainActor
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

@Test(arguments: [false, true]) @MainActor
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

@Test(arguments: [Protection.ordinary, .protected]) @MainActor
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

@Test @MainActor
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

@Test @MainActor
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

@Test @MainActor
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

@Test(arguments: [Protection.ordinary, .protected]) @MainActor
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
