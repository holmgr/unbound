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
