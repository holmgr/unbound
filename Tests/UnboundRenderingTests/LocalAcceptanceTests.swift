import CryptoKit
import Foundation
import Testing
import UnboundFixtures
import os

@testable import UnboundCore
@testable import UnboundRendering

@MainActor private final class AcceptanceOwner: SessionAuthenticating {
    let key = SymmetricKey(size: .bits256)
    func authenticate() async throws -> SymmetricKey { key }
    func cancel() {}
}

@MainActor private final class AcceptanceFixture {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let file: URL
    let owner = AcceptanceOwner()
    let store: LibraryStore
    let reader: ReaderWindow
    let original: ReadingSnapshot
    let window: UUID
    let initial: StoredFile
    var fresh: LibraryStore { LibraryStore(root: store.root, scope: store.scope) }

    init(_ scope: Protection, checkpoint: @escaping @Sendable (StorageCheckpoint) -> Void = { _ in })
        async throws
    {
        file = directory.appending(component: "Gauge.pdf")
        store = LibraryStore(
            root: directory.appending(component: "Library"), scope: scope, now: { Date() },
            checkpoint: checkpoint)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        try ReferenceManual.pdf(.original).write(to: file)
        let session = WindowSession(scope: scope, authenticator: owner)
        if scope == .protected { try await session.unlock() }
        window = session.id
        reader = ReaderWindow(session: session, store: store)
        reader.checkFocus { true }
        await reader.openFile(file).value
        try await reader.display.go(to: 1)
        try await #require(reader.remember()).value
        try #require(await reader.finishWrites())
        original = try #require(reader.display.reading)
        initial = try await store.localFile(original.document, permit: session.permit())
    }

    func close() {
        if !reader.session.isClosed { reader.close() }
        try? FileManager.default.removeItem(at: directory)
    }

    func restore(in library: LibraryStore) async throws -> ReaderWindow {
        let session = WindowSession(scope: store.scope, id: window, authenticator: owner)
        if store.scope == .protected { try await session.unlock() }
        let next = ReaderWindow(session: session, store: library)
        next.checkFocus { true }
        try await #require(next.restoreWindow(window)).value
        return next
    }

    func activeQuestion() async throws -> SourcePosition {
        try ReferenceManual.pdf(.duplicated).write(to: file)
        try await #require(reader.changes.check()).value
        try await #require(reader.acceptChange()).value
        guard case .choose(.ambiguous(let points)) = reader.changes.notice else {
            throw ReadingError.invalidPosition
        }
        return try #require(points.last)
    }
}

@Test(
    .readerFixture, arguments: [Protection.ordinary, .protected],
    [(cold: false, committed: false), (true, false), (false, true), (true, true)])
@MainActor private func cancellingAFileChoiceRespectsTheCommit(
    scope: Protection, timing: (cold: Bool, committed: Bool)
) async throws {
    let paused = OSAllocatedUnfairLock(initialState: false)
    let release = DispatchSemaphore(value: 0)
    let stop: StorageCheckpoint = timing.committed ? .committedActivation : .willCommitActivation
    let fixture = try await AcceptanceFixture(scope) { step in
        guard step == stop else { return }
        paused.withLock { $0 = true }
        #expect(release.wait(timeout: .now() + 6) == .success)
    }
    defer { fixture.close() }
    let reader: ReaderWindow
    let point: SourcePosition
    if timing.cold {
        fixture.reader.close()
        try ReferenceManual.pdf(.duplicated).write(to: fixture.file)
        reader = try await fixture.restore(in: fixture.store)
        try await #require(reader.acceptSavedChange()).value
        guard case .choose(.ambiguous(let points)) = reader.savedChange else {
            throw ReadingError.invalidPosition
        }
        point = try #require(points.last)
    } else {
        reader = fixture.reader
        point = try await fixture.activeQuestion()
    }
    defer { if !reader.session.isClosed { reader.close() } }
    let work = try #require(
        timing.cold ? reader.acceptSavedChange(.match(point)) : reader.acceptChange(.match(point)))
    defer { release.signal() }
    let deadline = ContinuousClock.now.advanced(by: .seconds(4))
    while !paused.withLock({ $0 }) {
        try #require(ContinuousClock.now < deadline)
        await Task.yield()
    }
    try #require(reader.isOpening)
    reader.cancelOpen()
    release.signal()
    await work.value
    #expect(!reader.isOpening && reader.problem == nil)

    let old = fixture.original
    let stored = try await fixture.fresh.localFile(old.document, permit: reader.session.permit())
    #expect((stored.access != fixture.initial.access) == timing.committed)
    #expect((stored.current != old.revision) == timing.committed)
    let expected = timing.committed ? point : old.anchor
    #expect(stored.history.windows[fixture.window]?.passage.position == expected)
    #expect(stored.history.focused[stored.current]?.passage.position == expected)
    #expect(reader.display.reading?.anchor == (timing.cold && !timing.committed ? nil : expected))
    reader.close()
    let restored = try await fixture.restore(in: fixture.fresh)
    defer { restored.close() }
    if timing.committed {
        #expect(restored.display.reading?.anchor == point && restored.savedChange == nil)
    } else {
        #expect(restored.display.reading == nil && restored.savedChange == .available)
    }
}

@Test(.readerFixture, arguments: [StorageCheckpoint.willCommitActivation, .committedActivation])
@MainActor private func lockingDuringLocalReplacementReportsAWithdrawnGrant(_ stop: StorageCheckpoint)
    async throws
{
    let paused = OSAllocatedUnfairLock(initialState: false)
    let release = DispatchSemaphore(value: 0)
    let fixture = try await AcceptanceFixture(.protected) { step in
        guard step == stop else { return }
        paused.withLock { $0 = true }
        #expect(release.wait(timeout: .now() + 6) == .success)
    }
    defer { fixture.close() }
    let writer = fixture.reader.session
    let grant = try writer.permit()
    try ReferenceManual.pdf(.inserted).write(to: fixture.file)
    let files = LocalFiles()
    let offer = try #require(try await writer.replacement(using: files))
    let work = Task { try await writer.acceptReplacement(offer, using: files, resolution: .beginning) }
    defer { release.signal() }
    let deadline = ContinuousClock.now.advanced(by: .seconds(4))
    while !paused.withLock({ $0 }) {
        try #require(ContinuousClock.now < deadline)
        await Task.yield()
    }
    writer.lock()
    release.signal()
    #expect(throws: ReadingError.stale) { try grant.check() }
    await #expect(throws: ReadingError.stale) { try await work.value }
    #expect(writer.isLocked && fixture.reader.display.reading == nil)

    let peer = WindowSession(scope: .protected, authenticator: fixture.owner)
    defer { peer.close() }
    try await peer.unlock()
    let stored = try await fixture.fresh.localFile(fixture.original.document, permit: peer.permit())
    let committed = stop == .committedActivation
    #expect(stored.current == (committed ? offer.id : fixture.original.revision))
    #expect((stored.access != fixture.initial.access) == committed)
}

private enum NewReadingInput: CaseIterable {
    case selectAgain, returnToPage, changeModeTwice
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], NewReadingInput.allCases)
@MainActor private func aNewFocusWithdrawsAnAnswerDuringTheFileRead(
    scope: Protection, input: NewReadingInput
) async throws {
    let fixture = try await AcceptanceFixture(scope)
    defer { fixture.close() }
    let reader = fixture.reader
    let choice = try await fixture.activeQuestion()
    let old = fixture.original
    let focus = try #require(reader.display.focus)
    let hold = BlockedDocument(fixture.file)
    NSFileCoordinator.addFilePresenter(hold)
    defer {
        hold.releaseRead()
        NSFileCoordinator.removeFilePresenter(hold)
    }
    let opening = try #require(reader.acceptChange(.match(choice)))
    try await hold.waitForRead()
    try #require(reader.isOpening)
    switch input {
    case .selectAgain: _ = try reader.display.selectInReader(old.anchor, from: focus)
    case .returnToPage:
        try await reader.display.go(to: 0)
        try await reader.display.go(to: old.anchor.page)
    case .changeModeTwice:
        try await reader.display.setMode(.original)
        try await reader.display.setMode(.reader)
    }
    let current = try #require(reader.display.focus?.id)
    try #require(current != focus.id && reader.display.reading?.anchor == old.anchor)
    try #require(reader.changes.notice == .available)
    try #require(await reader.finishWrites())
    hold.releaseRead()
    await opening.value
    try #require(await reader.finishWrites())

    #expect(reader.display.focus?.id == current && reader.display.reading?.revision == old.revision)
    #expect(reader.problem == nil && reader.changes.notice == .available)
    let saved = try await fixture.fresh.localFile(old.document, permit: reader.session.permit())
    #expect(saved.access == fixture.initial.access && saved.current == old.revision)
    #expect(saved.history.windows[fixture.window]?.revision == old.revision)
    #expect(saved.history.focused[saved.current]?.passage.position == old.anchor)
    reader.close()
    let restored = try await fixture.restore(in: fixture.fresh)
    defer { restored.close() }
    #expect(restored.display.reading == nil && restored.savedChange == .available)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [true, false])
@MainActor private func reopeningTheSamePassageKeepsNewlySavedPreferences(
    scope: Protection, changeMode: Bool
) async throws {
    let fixture = try await AcceptanceFixture(scope)
    defer { fixture.close() }
    let reader = fixture.reader
    let old = fixture.original
    await reader.loadRecentFiles()
    reader.showLibrary()
    let row = try #require(reader.library.results.first { $0.id == old.document })
    let token = try #require(reader.libraryID)
    let hold = BlockedDocument(fixture.file)
    NSFileCoordinator.addFilePresenter(hold)
    defer {
        hold.releaseRead()
        NSFileCoordinator.removeFilePresenter(hold)
    }
    let opening = try #require(reader.openDocument(row, from: token))
    try await hold.waitForRead()
    try #require(reader.isOpening)
    if changeMode {
        try await reader.display.setMode(.original)
    } else {
        var style = old.style
        style.pointSize = 25
        try reader.setStyle(style)
    }
    let chosen = try #require(reader.display.reading)
    try #require(chosen.anchor == old.anchor && (chosen.mode != old.mode || chosen.style != old.style))
    try #require(await reader.finishWrites() && reader.filePositionStatus == .saved)
    let grant = try reader.session.permit()
    let interim = try await fixture.fresh.localFile(old.document, permit: grant)
    let acknowledged = try #require(interim.history.windows[fixture.window])
    try #require(acknowledged.mode == chosen.mode && acknowledged.style == chosen.style)
    hold.releaseRead()
    await opening.value
    try #require(await reader.finishWrites() && reader.problem == nil)

    let visible = try #require(reader.display.reading)
    #expect(visible.mode == chosen.mode && visible.style == chosen.style)
    let latest = try await fixture.fresh.localFile(old.document, permit: grant)
    let window = try #require(latest.history.windows[fixture.window])
    #expect(window.mode == chosen.mode && window.style == chosen.style)
    let preferred = try #require(latest.history.focused[old.revision])
    #expect(preferred.order == fixture.initial.history.focused[old.revision]?.order)
    reader.close()
    let restored = try await fixture.restore(in: fixture.fresh)
    defer { restored.close() }
    let reading = try #require(restored.display.reading)
    #expect(reading.anchor == chosen.anchor && reading.mode == chosen.mode && reading.style == chosen.style)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [true, false])
@MainActor private func anActiveQuestionRequiresTheSameFileGrantAfterMapping(
    scope: Protection, relink: Bool
) async throws {
    let fixture = try await AcceptanceFixture(scope)
    defer { fixture.close() }
    let reader = fixture.reader
    let old = fixture.original
    let peer = WindowSession(scope: scope, authenticator: fixture.owner)
    defer { peer.close() }
    if scope == .protected { try await peer.unlock() }
    let files = LocalFiles()
    try await peer.reopenLocal(old.document, from: fixture.store, using: files)
    let copy = fixture.directory.appending(component: "Moved.pdf")
    try FileManager.default.copyItem(at: fixture.file, to: copy)
    try ReferenceManual.pdf(.duplicated).write(to: fixture.file)
    try await #require(reader.changes.check()).value
    let hold = BlockedDocument(fixture.file)
    NSFileCoordinator.addFilePresenter(hold)
    defer {
        hold.releaseRead()
        NSFileCoordinator.removeFilePresenter(hold)
    }
    let opening = try #require(reader.acceptChange())
    try await hold.waitForRead()
    if relink {
        try await peer.relinkLocal(old.document, to: copy, in: fixture.store, using: files)
    } else {
        try await peer.showPage(2)
        try await fixture.store.save(peer.captureProgress(.focusedNavigation))
    }
    let before = try await fixture.fresh.localFile(old.document, permit: peer.permit())
    try #require((before.access != fixture.initial.access) == relink)
    hold.releaseRead()
    await opening.value
    #expect(reader.display.reading?.revision == old.revision && reader.display.reading?.anchor == old.anchor)
    if relink {
        if case .choose = reader.changes.notice { Issue.record("Offered matches for a replaced file grant") }
    } else {
        guard case .choose(.ambiguous(let points)) = reader.changes.notice else {
            Issue.record("A peer page turn withdrew the active window’s question")
            return
        }
        #expect(points.contains(old.anchor))
    }
    let latest = try await fixture.fresh.localFile(old.document, permit: peer.permit())
    #expect(latest.access == before.access && latest.current == before.current)
    #expect(latest.history.focused[latest.current]?.order == before.history.focused[before.current]?.order)
}

private enum DirectNavigation: CaseIterable {
    case modeRoundTrip, samePassage, rejected, redraw
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], DirectNavigation.allCases)
@MainActor private func onlyAcceptedNavigationRetiresADirectAnswer(
    scope: Protection, input: DirectNavigation
) async throws {
    let fixture = try await AcceptanceFixture(scope)
    defer { fixture.close() }
    fixture.reader.close()
    // The driver has no presentation or focus object.
    let session = WindowSession(scope: scope, id: fixture.window, authenticator: fixture.owner)
    defer { session.close() }
    if scope == .protected { try await session.unlock() }
    let store = fixture.fresh
    let files = LocalFiles()
    let old = try await session.reopenLocal(
        fixture.original.document, from: store, using: files, restoring: true)
    try ReferenceManual.pdf(.duplicated).write(to: fixture.file)
    let change = try #require(try await session.replacement(using: files))
    let review = try await session.acceptReplacement(change, using: files)
    guard case .needsChoice(.ambiguous(let points)) = review, let answer = points.last else {
        throw ReadingError.invalidPosition
    }
    let hold = BlockedDocument(fixture.file)
    NSFileCoordinator.addFilePresenter(hold)
    defer {
        hold.releaseRead()
        NSFileCoordinator.removeFilePresenter(hold)
    }
    let work = Task {
        try await session.acceptReplacement(change, using: files, resolution: .match(answer))
    }
    try await hold.waitForRead()
    switch input {
    case .modeRoundTrip:
        try session.perform(.mode(.original))
        try session.perform(.mode(.reader))
    case .samePassage:
        try await session.showPage(old.anchor.page, at: old.anchor)
    case .rejected:
        do {
            try await session.showPage(old.summary.pageCount)
            Issue.record("Invalid page accepted")
        } catch PDFReadError.pageOutOfBounds {}
    case .redraw:
        try session.perform(.move(revision: old.revision, to: old.anchor))
    }
    let before = try session.perform(.inspect)
    try #require(before.anchor == old.anchor && before.mode == old.mode)
    hold.releaseRead()
    let shouldSwitch = input == .rejected || input == .redraw
    do {
        let result = try await work.value
        #expect(shouldSwitch && result == .displayed(change.id))
    } catch is CancellationError {
        #expect(!shouldSwitch)
    }
    let after = try session.perform(.inspect)
    let saved = try await fixture.fresh.localFile(old.document, permit: session.permit())
    let expected = shouldSwitch ? change.id : old.revision
    #expect(after.revision == expected && after.anchor == (shouldSwitch ? answer : old.anchor))
    #expect(saved.current == expected && saved.history.windows[fixture.window]?.revision == expected)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected])
@MainActor private func aFileQuestionExpiresWhenTheReaderScrollsAwayAndBack(scope: Protection) async throws {
    let fixture = try await AcceptanceFixture(scope)
    defer { fixture.close() }
    let session = fixture.reader.session
    let old = fixture.original
    try ReferenceManual.pdf(.duplicated).write(to: fixture.file)
    let change = try #require(try await session.replacement(using: LocalFiles()))
    let hold = BlockedDocument(fixture.file)
    NSFileCoordinator.addFilePresenter(hold)
    defer {
        hold.releaseRead()
        NSFileCoordinator.removeFilePresenter(hold)
    }
    let work = Task { try await session.acceptReplacement(change, using: LocalFiles()) }
    try await hold.waitForRead()
    let later = SourcePosition(page: old.anchor.page, offset: 334)
    try #require(old.anchor != later)
    try session.perform(.move(revision: old.revision, to: later))
    try session.perform(.move(revision: old.revision, to: old.anchor))
    hold.releaseRead()
    await #expect(throws: CancellationError.self) { try await work.value }
    let after = try session.perform(.inspect)
    #expect(after.revision == old.revision && after.anchor == old.anchor)
    let saved = try await fixture.fresh.localFile(old.document, permit: session.permit())
    #expect(saved.current == old.revision && saved.access == fixture.initial.access)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [false, true])
@MainActor private func scrollingBackCannotReviveAFileAnswer(scope: Protection, retry: Bool) async throws {
    let fixture = try await AcceptanceFixture(scope)
    defer { fixture.close() }
    let reader = fixture.reader
    let answer = try await fixture.activeQuestion()
    let old = fixture.original
    let focus = try #require(reader.display.focus)
    let root = fixture.store.root
    let aside = fixture.directory.appending(component: "Unavailable")
    if retry {
        try FileManager.default.moveItem(at: root, to: aside)
        try Data([1]).write(to: root)
    }
    let pending = try #require(reader.acceptChange(.match(answer)))
    if retry {
        await pending.value
        try #require(reader.problem == .unavailable && reader.canRetry)
        try #require(try Data(contentsOf: root) == Data([1]))
        try FileManager.default.removeItem(at: root)
        try FileManager.default.moveItem(at: aside, to: root)
    }
    // Both observations reach the window before a queued answer can run.
    let other = SourcePosition(page: old.anchor.page, offset: 334)
    _ = try reader.display.observeReaderViewport(other, from: focus)
    try #require(reader.display.reading?.anchor == other && reader.changes.notice == .available)
    _ = try reader.display.observeReaderViewport(old.anchor, from: focus)
    try #require(reader.display.focus?.id == focus.id && reader.display.reading?.anchor == old.anchor)
    if retry {
        try #require(await reader.finishWrites())
        await reader.recoveryActions.retry()?.value
    } else {
        await pending.value
    }
    try #require(await reader.finishWrites())
    #expect(reader.changes.notice == .available && reader.problem == nil)
    #expect(reader.display.reading?.revision == old.revision)
    let saved = try await fixture.fresh.localFile(old.document, permit: reader.session.permit())
    #expect(saved.current == old.revision && saved.access == fixture.initial.access)
    #expect(saved.history.windows[fixture.window]?.revision == old.revision)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [false, true])
@MainActor private func movingTheSavedFileWithdrawsAnExistingQuestion(scope: Protection, cold: Bool)
    async throws
{
    let fixture = try await AcceptanceFixture(scope)
    defer { fixture.close() }
    let old = fixture.original
    let peer = WindowSession(scope: scope, authenticator: fixture.owner)
    defer { peer.close() }
    if scope == .protected { try await peer.unlock() }
    let files = LocalFiles()
    try await peer.reopenLocal(old.document, from: fixture.store, using: files)
    let moved = fixture.directory.appending(component: "Moved.pdf")
    try FileManager.default.copyItem(at: fixture.file, to: moved)

    let reader: ReaderWindow
    if cold {
        fixture.reader.close()
        try ReferenceManual.pdf(.duplicated).write(to: fixture.file)
        reader = try await fixture.restore(in: fixture.store)
        try await #require(reader.acceptSavedChange()).value
        guard case .choose = reader.savedChange else { throw ReadingError.invalidPosition }
        try #require(reader.relinkTarget == old.document)
    } else {
        reader = fixture.reader
        _ = try await fixture.activeQuestion()
    }
    defer { reader.close() }
    let local = reader.localUpdateActions
    let saved = reader.recoveryActions
    try await peer.relinkLocal(old.document, to: moved, in: fixture.store, using: files)
    #expect(reader.savedChange == nil && reader.relinkTarget == nil)
    #expect(!reader.changes.hasOffer)
    if case .choose = reader.changes.notice { Issue.record("Kept choices for the previous location") }
    try #require(reader.savedChange == nil && !reader.changes.hasOffer)
    #expect(saved.acceptSavedChange(.beginning) == nil)
    #expect(local.accept(.beginning) == nil)
    if cold {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while reader.problem != .savedAccessChanged {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }
        #expect(!reader.canRetry && reader.display.reading == nil)
    } else {
        #expect(
            reader.display.reading?.revision == old.revision && reader.display.reading?.anchor == old.anchor)
    }
    let latest = try await fixture.fresh.localFile(old.document, permit: peer.permit())
    #expect(latest.current == old.revision && latest.access != fixture.initial.access)
    #expect(latest.pathKey == StoredFile.key(for: moved))
}
