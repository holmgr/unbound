import CryptoKit
import Foundation
import Observation
import Testing
import UnboundCore
import UnboundFixtures
import os

@testable import UnboundRendering

@MainActor private final class OperationOwner: SessionAuthenticating {
    let key = SymmetricKey(size: .bits256)
    func authenticate() async throws -> SymmetricKey { key }
    func cancel() {}
}

@MainActor private struct OperationWindow {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let clock = FixtureWindowClock()
    let protection: WindowProtection
    let store: LibraryStore
    let reader: ReaderWindow

    init() async throws {
        let session = WindowSession(scope: .protected, authenticator: OperationOwner())
        let controller = WindowProtection(session: session, clock: clock, visible: { true }, cover: {})
        protection = try #require(controller)
        store = LibraryStore(root: root, scope: .protected)
        reader = ReaderWindow(session: session, store: store)
        await protection.unlock()?.value
        try #require(protection.state == .unlocked)
    }

    func close() {
        reader.close()
        try? FileManager.default.removeItem(at: root)
    }
}

private enum FileStage: CaseIterable, Sendable {
    case checking, ready, changed, removing
}

@Test(.readerFixture, arguments: FileStage.allCases) @MainActor
private func privateFileRemovalWithholdsReviewBeforeTheIdleAlarm(_ stage: FileStage) async throws {
    let window = try await OperationWindow()
    defer { window.close() }
    let reader = window.reader
    let file = window.root.appending(component: "Chart.pdf")
    try FileManager.default.createDirectory(at: window.root, withIntermediateDirectories: true)
    try ReferenceManual.pdf(.original).write(to: file)
    await reader.openFile(file).value
    await reader.remember()?.value
    let document = try #require(reader.rememberedDocument)
    let removal = reader.removal
    window.clock.advance(.seconds(299), deliver: false)
    let check = try #require(reader.requestRemoval(document))
    if stage != .checking { await check.value }
    let question = try #require(removal.prompt)
    var deletion: Task<Void, Never>?
    switch stage {
    case .checking: try #require(removal.state == .checking)
    case .ready: try #require(removal.state == .ready && question.name == file.lastPathComponent)
    case .changed:
        try await reader.session.addBookmark(in: window.store)
        await removal.confirm(question.id)?.value
        try #require(removal.state == .changed && removal.failed)
    case .removing:
        deletion = removal.confirm(question.id)
        try #require(deletion != nil && removal.isRemoving)
    }

    // Neither the alarm nor queued main-actor work can clear the review during these reads.
    window.clock.advance(.seconds(1), deliver: false)
    let hiddenPrompt = removal.prompt == nil
    let hiddenState = removal.state == nil
    let hiddenName = question.name == nil
    let failed = removal.failed
    let removing = removal.isRemoving
    try #require(!reader.session.canPresentMetadata && window.protection.state == .unlocked)
    #expect(hiddenPrompt)
    #expect(hiddenState)
    #expect(hiddenName)
    #expect(!failed)
    #expect(!removing)
    #expect(removal.hasPendingWrites == (stage == .removing))
    #expect(reader.hasPendingWrites == (stage == .removing))

    if stage == .removing {
        removal.cancel()
        #expect(await removal.finish())
        try #require(window.protection.state == .locked())
    } else {
        #expect(removal.confirm(question.id) == nil)
        window.protection.lock()
    }
    let observed = OSAllocatedUnfairLock(initialState: false)
    withObservationTracking {
        _ = removal.state
    } onChange: {
        observed.withLock { $0 = true }
    }
    await window.protection.unlock()?.value
    await check.value
    await deletion?.value
    await reader.checkLibrary()
    #expect(removal.state == nil && removal.prompt == nil && question.name == nil)
    #expect(!removal.hasPendingWrites)
    try #require(reader.localItems.first?.id == document)
    await reader.requestRemoval(document)?.value
    #expect(observed.withLock { $0 })
    #expect(removal.confirm(question.id) == nil)
    #expect(removal.state == .ready && removal.prompt?.name == file.lastPathComponent)
}
