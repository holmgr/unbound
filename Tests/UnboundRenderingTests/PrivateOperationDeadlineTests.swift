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

private enum StorageStage: CaseIterable, Sendable {
    case managingLink, checking, confirming, changed, saving
}

@Test(.readerFixture, arguments: StorageStage.allCases) @MainActor
private func privateStorageWithholdsUsageBeforeTheIdleAlarm(_ stage: StorageStage) async throws {
    let window = try await OperationWindow()
    defer { window.close() }
    let reader = window.reader
    let storage = reader.storage
    let source = try PublisherURL("https://manuals.example.com/current")
    let now = Date(timeIntervalSince1970: 1_744_170_000)
    let response = Representation(
        effective: source, headers: ["Cache-Control": "public"], requested: now, received: now)
    let transfer = try await window.store.startLink(
        source, response: response, permit: reader.session.permit(), updates: .manualOnly)
    try await window.store.append(ReferenceManual.pdf(.original), to: transfer.ticket)
    _ = try await window.store.finishLink(transfer)
    await reader.checkLibrary()
    reader.showLibrary()
    let library = try #require(reader.libraryID)
    window.clock.advance(.seconds(299), deliver: false)
    if stage == .managingLink {
        let link = try #require(reader.library.linkedItems.first)
        try #require(reader.manageLink(link, from: library) != nil && storage.id == nil)
    } else {
        try #require(reader.manageStorage(from: library) != nil)
    }
    try #require(storage.isChecking)
    if stage != .checking {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while storage.isChecking {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }
        try #require(storage.usage?.count == 1 && storage.usage?.limit == .standard)
    }
    let panel = storage.id
    try #require((panel == nil) == (stage == .managingLink))
    let desired = try #require(DownloadLimit(bytes: stage == .confirming ? 1 : 250_000_000))
    var saving: Task<Void, Never>?
    if let panel, stage != .checking {
        let token = try #require(storage.review(desired, from: panel))
        try #require(storage.prompt?.limit == desired)
        switch stage {
        case .confirming: try #require(storage.prompt?.willReclaim == true)
        case .changed:
            reader.downloadLimitChanged()
            try #require(storage.problem == .changed && storage.prompt == nil)
        case .saving:
            saving = storage.confirm(token)
            try #require(saving != nil && storage.isSaving)
        case .managingLink, .checking: Issue.record("Unexpected review")
        }
    }
    let question = storage.prompt
    let usage = storage.usage
    window.clock.advance(.seconds(1), deliver: false)
    let hiddenPanel = storage.id == nil
    let hiddenUsage = storage.usage == nil
    let hiddenProblem = storage.problem == nil
    let hiddenPrompt = storage.prompt == nil
    let hiddenLimit = question == nil || question?.limit == .standard
    let checking = storage.isChecking
    let isSaving = storage.isSaving
    try #require(!reader.session.canPresentMetadata && window.protection.state == .unlocked)
    #expect(hiddenPanel)
    #expect(hiddenUsage)
    #expect(hiddenProblem)
    #expect(hiddenPrompt)
    #expect(hiddenLimit)
    #expect(question?.willReclaim != true && usage?.bytes == nil && usage?.limit == nil)
    #expect(!checking)
    #expect(!isSaving)
    #expect(storage.hasPendingWrites == (stage == .saving))
    #expect(reader.hasPendingWrites == (stage == .saving))

    if stage == .saving {
        await storage.finish()
        try #require(window.protection.state == .locked())
    } else {
        if let panel {
            #expect(!storage.back(panel) && storage.retry(panel) == nil)
            #expect(storage.review(desired, from: panel) == nil)
        }
        if let question {
            #expect(!storage.cancel(question.id) && storage.confirm(question.id) == nil)
        }
        window.protection.lock()
    }
    let observed = OSAllocatedUnfairLock(initialState: false)
    withObservationTracking {
        _ = storage.usage
    } onChange: {
        observed.withLock { $0 = true }
    }
    await window.protection.unlock()?.value
    await saving?.value
    #expect(storage.id == nil && storage.usage == nil && storage.prompt == nil && storage.problem == nil)
    #expect(!storage.isChecking && !storage.isSaving && question?.limit != desired)
    #expect(!storage.hasPendingWrites)
    reader.showLibrary()
    let reopened = try #require(reader.libraryID)
    let fresh = try #require(reader.manageStorage(from: reopened))
    await storage.retry(fresh)?.value
    #expect(observed.withLock { $0 })
    #expect(storage.usage?.limit == .standard && storage.usage?.count == 1)
    if let panel {
        #expect(!storage.back(panel) && storage.retry(panel) == nil)
        #expect(storage.review(desired, from: panel) == nil)
    }
    let current = try #require(storage.review(desired, from: fresh))
    if let question {
        #expect(!storage.cancel(question.id) && storage.confirm(question.id) == nil)
    }
    #expect(storage.cancel(current) && storage.back(fresh))
}

@Test(.readerFixture) @MainActor
private func privateStorageOutlivingItsReaderCannotReviveAnOldConfirmation() async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let session = WindowSession(scope: .protected, authenticator: OperationOwner())
    defer {
        session.close()
        try? FileManager.default.removeItem(at: root)
    }
    try await session.unlock()
    var reader: ReaderWindow? = ReaderWindow(
        session: session, store: LibraryStore(root: root, scope: .protected))
    let storage = try #require(reader?.storage)
    reader?.showLibrary()
    let library = try #require(reader?.libraryID)
    let panel = try #require(reader?.manageStorage(from: library))
    await storage.retry(panel)?.value
    let desired = try #require(DownloadLimit.presets.first)
    let token = try #require(storage.review(desired, from: panel))

    // A retained panel can outlive the window's weak cleanup binding.
    reader = nil
    session.lock()
    try await session.unlock()
    let hidden = storage.id == nil && storage.prompt == nil && storage.usage == nil
    #expect(hidden)
    let stale = storage.confirm(token)
    #expect(stale == nil)
    await stale?.value
    let retry = storage.retry(panel)
    #expect(retry == nil)
    await retry?.value
}

@Test(.readerFixture, arguments: [false, true]) @MainActor
func privateOverlayExpiresWithoutTransferringItsActions(address: Bool) async throws {
    let window = try await OperationWindow()
    defer { window.close() }
    let reader = window.reader
    window.clock.advance(.seconds(299), deliver: false)
    let draft = address ? reader.enterLink("https://example.com/chart.pdf") : nil
    if !address { reader.showLibrary() }
    let library = reader.libraryID
    try #require((library != nil) != address && (reader.linkDraft != nil) == address)

    window.clock.advance(.seconds(1), deliver: false)
    #expect(reader.libraryID == nil && reader.linkDraft == nil)
    try #require(window.protection.state == .unlocked)
    window.protection.lock()
    await window.protection.unlock()?.value
    try #require(reader.libraryID == nil && reader.linkDraft == nil)
    if let draft {
        #expect(draft.text.isEmpty)
        let fresh = try #require(reader.enterLink())
        reader.dismissLink(draft)
        #expect(reader.submitLink(draft) == nil)
        #expect(reader.linkDraft === fresh)
        reader.dismissLink(fresh)
    } else if let library {
        reader.showLibrary()
        let current = try #require(reader.libraryID)
        #expect(!reader.dismissLibrary(library))
        #expect(reader.dismissLibrary(current))
    }
}
