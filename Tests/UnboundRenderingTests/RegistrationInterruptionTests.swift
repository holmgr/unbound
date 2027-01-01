import CryptoKit
import Foundation
import SQLite3
import Testing
import UnboundFixtures
import UnboundRendering
import os

@testable import UnboundCore

@MainActor private final class RegistrationOwner: SessionAuthenticating {
    let key = SymmetricKey(size: .bits256)
    func authenticate() async throws -> SymmetricKey { key }
    func cancel() {}
}

private final class RegistrationGate: Sendable {
    private let entered = OSAllocatedUnfairLock(initialState: false)
    private let committed = OSAllocatedUnfairLock(initialState: false)
    private let resume = DispatchSemaphore(value: 0)

    // The local file's first timestamp is assigned inside the registration transaction.
    func now() -> Date {
        let first = entered.withLock { started in
            defer { started = true }
            return !started
        }
        if first { pause() }
        return Date(timeIntervalSinceReferenceDate: 100)
    }

    func pause() { #expect(resume.wait(timeout: .now() + 8) == .success) }
    func release() { resume.signal() }

    func checkpoint(_ step: StorageCheckpoint) {
        guard step == .committedFileRegistration else { return }
        committed.withLock { $0 = true }
        pause()
    }

    @MainActor func wait(afterCommit: Bool = false) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !(afterCommit ? committed : entered).withLock({ $0 }) {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }
    }
}

private enum RejectedWrite: String {
    case registration = "INSERT"
    case progress = "UPDATE"
}

extension LibraryStore {
    fileprivate func holdProgress(_ gate: RegistrationGate) { gate.pause() }

    // Reject either the first registration or a later progress update. Leave
    // reads and the separate interrupted-save marker transaction available.
    fileprivate func rejectLocalWrite(_ write: RejectedWrite?) throws {
        let parent = try #require(realpath(files.directory.path, nil))
        defer { free(parent) }
        let path = String(cString: parent) + "/catalog.sqlite"
        var db: OpaquePointer?
        let result = sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW, nil)
        defer { if let db { sqlite3_close(db) } }
        try #require(result == SQLITE_OK)
        var sql = "DROP TRIGGER reject_local"
        if let write {
            sql = """
                CREATE TRIGGER reject_local BEFORE \(write.rawValue) ON objects
                WHEN NEW.kind = \(CatalogKind.local.rawValue)
                BEGIN SELECT RAISE(ABORT, 'rejected'); END;
                """
        }
        try #require(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
    }
}

@MainActor private final class RegistrationFixture {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let owner = RegistrationOwner()
    let gate = RegistrationGate()
    let store: LibraryStore
    let reader: ReaderWindow
    var session: WindowSession { reader.session }
    var file: URL { directory.appending(component: "Gauge.pdf") }

    init(_ scope: Protection, pauseAfterCommit: Bool = false) throws {
        store = LibraryStore(
            root: directory.appending(component: "store"), scope: scope, now: gate.now,
            checkpoint: { [gate] step in
                if pauseAfterCommit { gate.checkpoint(step) }
            })
        reader = ReaderWindow(session: WindowSession(scope: scope, authenticator: owner), store: store)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    func close() {
        gate.release()
        reader.close()
        try? FileManager.default.removeItem(at: directory)
    }

    func open(_ edition: ReferenceManual = .original) async throws -> ReadingSnapshot {
        try ReferenceManual.pdf(edition).write(to: file)
        if session.isLocked { try await session.unlock() }
        await reader.openFile(file).value
        try #require(reader.canRemember)
        try #require(try await store.localItems(permit: session.permit()).isEmpty)
        return try session.perform(.read)
    }

    typealias Staged = (task: Task<Void, Never>, chosen: SourcePosition, visible: SourcePosition)

    func stage(scroll: Bool = true) async throws -> Staged {
        let selection = try #require(try await session.find("the two readings")).position
        let viewport = try #require(try await session.find("upward arrow")).position
        let start = try #require(reader.display.reading?.anchor)
        try #require(start != selection && start != viewport && selection != viewport)
        reader.checkFocus { true }
        let task = try #require(reader.remember())
        try await gate.wait()
        try #require(reader.isRemembering && reader.rememberedDocument == nil && reader.hasPendingWrites)
        let focus = try reader.display.selectInReader(selection, from: #require(reader.display.focus))
        try #require(reader.display.reading?.anchor == selection)
        if scroll {
            reader.checkFocus { false }
            try #require(try reader.display.observeReaderViewport(viewport, from: focus) == nil)
            try #require(reader.display.reading?.anchor == viewport)
        }
        return (task, selection, scroll ? viewport : selection)
    }

    func savedAnchor(_ document: UUID, restoring: Bool = false) async throws -> SourcePosition {
        let cold = LibraryStore(root: store.root, scope: store.scope)
        let window = WindowSession(
            scope: store.scope, id: restoring ? session.id : UUID(), authenticator: owner)
        defer { window.close() }
        if window.isLocked { try await window.unlock() }
        if restoring { #expect(try await window.destination(in: cold) == .local(document)) }
        return try await window.reopenLocal(
            document, from: cold, using: LocalFiles(), restoring: restoring
        ).anchor
    }
}

@Test(.readerFixture, arguments: [false, true]) @MainActor
func interruptedRegistrationRetriesOnlyTheVisiblePassage(cancel: Bool) async throws {
    let fixture = try RegistrationFixture(.ordinary)
    defer { fixture.close() }
    let reader = fixture.reader
    let initial = try await fixture.open()
    if !cancel { try await fixture.store.rejectLocalWrite(.registration) }
    let pending = try await fixture.stage()
    if cancel { pending.task.cancel() }
    fixture.gate.release()
    await pending.task.value
    try #require(!reader.isRemembering && !reader.hasPendingWrites && reader.canRemember)
    #expect(reader.rememberedDocument == nil && reader.filePositionStatus == .inactive)
    #expect(reader.display.reading?.anchor == pending.visible && reader.localItems.isEmpty)
    let cold = LibraryStore(root: fixture.store.root, scope: .ordinary)
    #expect(try await cold.localItems(permit: reader.session.permit()).isEmpty)
    #expect(try await reader.session.destination(in: cold) == nil)
    #expect(try await reader.session.interruptions(in: cold) == nil)
    reader.checkFocus { true }
    if cancel {
        try await #require(reader.remember()).value
    } else {
        try #require(reader.problem == .retention)
        try await fixture.store.rejectLocalWrite(nil)
        reader.retryWrite()
    }
    try #require(await reader.finishWrites())
    #expect(reader.problem == nil && reader.rememberedDocument == initial.document)
    #expect(try await fixture.savedAnchor(initial.document) == pending.visible)
    #expect(try await fixture.savedAnchor(initial.document, restoring: true) == pending.visible)
}

@Test(.readerFixture) @MainActor
func failedProgressAfterRememberRetriesTheSelection() async throws {
    try await checkRememberProgressRetry(scroll: false)
}

@Test(.readerFixture) @MainActor
func failedProgressAfterRememberSeparatesSelectionFromPassiveScroll() async throws {
    try await checkRememberProgressRetry(scroll: true)
}

@MainActor private func checkRememberProgressRetry(scroll: Bool) async throws {
    let fixture = try RegistrationFixture(.ordinary)
    defer { fixture.close() }
    let reader = fixture.reader
    let initial = try await fixture.open()
    try await fixture.store.rejectLocalWrite(.progress)
    let pending = try await fixture.stage(scroll: scroll)
    fixture.gate.release()
    await pending.task.value
    try #require(await !reader.finishWrites())
    #expect(reader.filePositionStatus == .failed && reader.hasPendingWrites)
    #expect(reader.rememberedDocument == initial.document && !reader.canRemember)
    #expect(reader.problem != .retention && reader.display.reading?.anchor == pending.visible)
    let cold = LibraryStore(root: fixture.store.root, scope: .ordinary)
    let saved = try await cold.localFile(initial.document, permit: reader.session.permit())
    #expect(saved.history.focused[initial.revision]?.passage.position == initial.anchor)
    #expect(saved.history.windows[reader.session.id]?.passage.position == initial.anchor)
    #expect(try await reader.session.interruptions(in: cold) != nil)
    try await fixture.store.rejectLocalWrite(nil)
    reader.retryWrite()
    try #require(await reader.finishWrites())
    #expect(reader.filePositionStatus == .saved && !reader.hasPendingWrites)
    #expect(try await reader.session.interruptions(in: cold) == nil)
    #expect(try await fixture.savedAnchor(initial.document) == pending.chosen)
    #expect(try await fixture.savedAnchor(initial.document, restoring: true) == pending.visible)
}

@Test(.readerFixture, arguments: [false, true]) @MainActor
func lockingDuringRememberKeepsOnlyCommittedProgress(afterCommit: Bool) async throws {
    let fixture = try RegistrationFixture(.protected)
    defer { fixture.close() }
    let reader = fixture.reader
    let session = reader.session
    let initial = try await fixture.open()
    let grant = try session.permit()
    let pending = try await fixture.stage()
    let gate = fixture.gate
    let interrupt = Task {
        defer { gate.release() }
        if afterCommit {
            gate.release()
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            while reader.rememberedDocument == nil && reader.isRemembering {
                try #require(ContinuousClock.now < deadline)
                await Task.yield()
            }
            try #require(reader.rememberedDocument == initial.document)
            try #require(reader.filePositionStatus == .saving)
        }
        session.lock()
        #expect(session.isLocked && reader.display.reading == nil && reader.localItems.isEmpty)
        #expect(reader.rememberedDocument == nil && !reader.hasPendingWrites && !reader.isRemembering)
        #expect(reader.filePositionStatus == .inactive && reader.display.focus == nil)
        #expect(reader.recovery.state == .clear && reader.restoreWindow(session.id) == nil)
        #expect(fixture.store.hasPendingWarnings == afterCommit)
        try await session.unlock()
        #expect(throws: ReadingError.stale) { try session.validate(grant) }
    }
    // Enqueue a second pause behind registration before the main actor can
    // release it. The progress worker cannot even write its own marker yet.
    if afterCommit { await fixture.store.holdProgress(gate) }
    try await interrupt.value
    await pending.task.value
    try #require(await fixture.store.finishWarnings())
    #expect(reader.display.reading == nil && reader.problem == nil && !reader.hasPendingWrites)
    #expect(reader.rememberedDocument == nil && reader.localItems.isEmpty)
    let cold = LibraryStore(root: fixture.store.root, scope: .protected)
    let documents = try await cold.localItems(permit: session.permit()).map(\.id)
    let destination = try await session.destination(in: cold)
    await reader.recovery.check()
    if afterCommit {
        try #require(documents == [initial.document] && destination == .local(initial.document))
        guard case .interrupted(let id) = reader.recovery.state else {
            Issue.record("Missing interrupted-save warning after unlock")
            return
        }
        #expect(try await cold.recover(permit: session.permit()).interrupted == 1)
        await reader.recovery.acknowledge(id)
        try await #require(reader.restoreWindow(session.id)).value
    } else {
        try #require(documents.isEmpty && destination == nil && reader.recovery.state == .clear)
        reader.checkFocus { true }
        await reader.openFile(fixture.file).value
        try await #require(reader.remember()).value
    }
    reader.retryWrite()
    try #require(await reader.finishWrites())
    #expect(reader.recovery.state == .clear && reader.display.reading?.anchor == initial.anchor)
    #expect(try await session.interruptions(in: cold) == nil)
    let document = try #require(reader.rememberedDocument)
    #expect(try await fixture.savedAnchor(document) == initial.anchor)
    #expect(try await fixture.savedAnchor(document, restoring: true) == initial.anchor)
}

private enum CapturePoint: CaseIterable { case beforeCommit, afterCommit, attached }

@Test(.readerFixture, arguments: CapturePoint.allCases, [false, true]) @MainActor
private func losingAccessAtTheFocusSampleLeavesTheNextOpeningUsable(
    point: CapturePoint, expiry: Bool
) async throws {
    let fixture = try RegistrationFixture(.protected, pauseAfterCommit: true)
    defer { fixture.close() }
    let clock = FixtureWindowClock()
    let binding = WindowProtection(session: fixture.session, clock: clock, visible: { true }, cover: {})
    let controller = try #require(binding)
    await controller.unlock()?.value
    let initial = try await fixture.open()
    let reader = fixture.reader
    let viewport = try #require(try await fixture.session.find("upward arrow")).position
    let focus = try #require(reader.display.focus)
    try #require(initial.anchor != viewport)
    let task = try #require(reader.remember())
    try await fixture.gate.wait()
    if point != .beforeCommit {
        fixture.gate.release()
        try await fixture.gate.wait(afterCommit: true)
    }
    if point == .attached {
        fixture.gate.release()
        await task.value
        try #require(reader.filePositionStatus == .saved)
    }
    try #require(clock.count == 1)
    // The viewport has passed authorization. Cross the deadline at the
    // synchronous focus sample immediately before progress capture.
    clock.advance(.seconds(300) - .nanoseconds(1), deliver: false)
    reader.checkFocus {
        if expiry {
            clock.advance(.nanoseconds(1), deliver: false)
        } else {
            controller.lock()
        }
        return false
    }
    _ = try reader.display.observeReaderViewport(viewport, from: focus)
    reader.checkFocus { true }
    try #require(fixture.session.isLocked && reader.display.reading == nil)
    if point != .attached { fixture.gate.release() }
    await task.value
    #expect(!reader.hasPendingWrites)
    #expect(reader.filePositionStatus == .inactive)
    await controller.unlock()?.value
    try #require(controller.state == .unlocked)
    #expect(reader.display.focus == nil && reader.display.slice == nil && !reader.display.isExpanding)
    reader.retryWrite()
    #expect(await reader.finishWrites())
    await reader.openFile(fixture.file).value
    #expect(reader.display.reading?.anchor == initial.anchor)
    #expect(reader.problem != .progress)
}

@Test(.readerFixture, arguments: [ReadingMode.reader, .original], [false, true]) @MainActor
func expiryDuringSelectionOrModeChangeLeavesNoFocusAfterUnlock(mode: ReadingMode, selecting: Bool)
    async throws
{
    let fixture = try RegistrationFixture(.protected)
    defer { fixture.close() }
    let reader = fixture.reader
    let display = reader.display
    let clock = FixtureWindowClock()
    let binding = WindowProtection(session: fixture.session, clock: clock, visible: { true }, cover: {})
    let controller = try #require(binding)
    await controller.unlock()?.value
    let initial = try await fixture.open()
    let grant = try fixture.session.permit()
    let destination = try #require(try await fixture.session.find("Before you begin")).position
    try #require(destination.page == initial.anchor.page && destination != initial.anchor)
    if mode == .original { try await display.setMode(mode) }
    fixture.gate.release()
    try await #require(reader.remember()).value
    try #require(await reader.finishWrites() && reader.filePositionStatus == .saved)
    let focus = try #require(display.focus)

    // Let progress capture discover the expiry while publishing the new snapshot.
    clock.advance(.seconds(300) - .nanoseconds(1), deliver: false)
    reader.checkFocus {
        clock.advance(.nanoseconds(1), deliver: false)
        return false
    }
    var deliveredSelection = false
    do {
        if !selecting {
            try await display.setMode(mode == .reader ? .original : .reader)
        } else if mode == .reader {
            _ = try display.selectInReader(destination, from: focus)
            deliveredSelection = true
        } else {
            try display.selectInOriginal(destination, from: focus) { _ in deliveredSelection = true }
        }
    } catch ReadingError.stale {
    } catch ReadingError.locked {}
    reader.checkFocus { true }
    try #require(fixture.session.isLocked && display.reading == nil && display.focus == nil)
    #expect(!deliveredSelection)
    #expect(throws: ReadingError.stale) { try grant.check() }
    #expect(throws: ReadingError.locked) { try fixture.session.perform(.read) }
    #expect(!reader.hasPendingWrites && reader.filePositionStatus == .inactive)
    await controller.unlock()?.value
    try #require(controller.state == .unlocked)
    #expect(throws: ReadingError.empty) { try fixture.session.perform(.read) }
    #expect(display.reading == nil && display.slice == nil && !display.isExpanding)
    #expect(display.focus == nil)
    await reader.reopenLocal(initial.document).value
    #expect(reader.problem == nil && display.reading?.mode == mode)
    #expect(display.reading?.anchor == initial.anchor && display.focus?.position == initial.anchor)
}

@Test(.readerFixture, arguments: [false, true]) @MainActor
func scrollingToTheSliceEdgeOnlyRequestsMorePagesWhileAuthorized(expire: Bool) async throws {
    let fixture = try RegistrationFixture(.protected)
    defer { fixture.close() }
    let reader = fixture.reader
    let display = reader.display
    let clock = FixtureWindowClock()
    let binding = WindowProtection(session: fixture.session, clock: clock, visible: { true }, cover: {})
    let controller = try #require(binding)
    await controller.unlock()?.value
    let initial = try await fixture.open(.inserted)
    fixture.gate.release()
    try await #require(reader.remember()).value
    try #require(reader.filePositionStatus == .saved)
    let focus = try #require(display.focus)
    let edge = SourcePosition(page: 3, offset: 0)
    try #require(display.slice?.pages == 0..<4 && initial.summary.pageCount == 5)
    clock.advance(.seconds(300) - .nanoseconds(1), deliver: false)
    reader.checkFocus {
        if expire { clock.advance(.nanoseconds(1), deliver: false) }
        return false
    }
    let request = try display.observeReaderViewport(edge, from: focus)
    if expire {
        try #require(fixture.session.isLocked)
        #expect(request == nil)
        await controller.unlock()?.value
        try #require(controller.state == .unlocked)
        #expect(!display.isExpanding)
        #expect(display.reading == nil && display.focus == nil && display.slice == nil)
    } else {
        try await display.prepareReaderViewport(#require(request), from: focus)
        #expect(display.slice?.pages == 0..<5 && !display.isExpanding)
        #expect(display.reading?.anchor == edge && display.focus?.id == focus.id)
        try #require(await reader.finishWrites())
        #expect(try await fixture.savedAnchor(initial.document) == initial.anchor)
        #expect(try await fixture.savedAnchor(initial.document, restoring: true) == edge)
    }
}

@Test(.readerFixture, arguments: [false, true], [false, true]) @MainActor
func originalMappingIsNotQueuedAfterAccessEndsAtTheFocusSample(selecting: Bool, expiry: Bool)
    async throws
{
    let fixture = try RegistrationFixture(.protected)
    defer { fixture.close() }
    let display = fixture.reader.display
    let clock = FixtureWindowClock()
    let binding = WindowProtection(session: fixture.session, clock: clock, visible: { true }, cover: {})
    let controller = try #require(binding)
    await controller.unlock()?.value
    let initial = try await fixture.open()
    try await display.setMode(.original)
    let focus = try #require(display.focus)
    let adjacent = try #require(try await fixture.session.find("upward arrow")).position
    try #require(adjacent.page != initial.anchor.page)
    fixture.reader.checkFocus {
        if expiry {
            clock.advance(.seconds(300), deliver: false)
        } else {
            controller.lock()
        }
        return true
    }
    if selecting {
        do {
            try display.selectInOriginal(adjacent, from: focus) { _ in Issue.record("Retired selection") }
        } catch ReadingError.locked {
        } catch ReadingError.stale {}
    } else {
        display.observeOriginalPage(adjacent, from: focus) { Issue.record("Retired page turn") }
    }
    // Sample before yielding to the mapping worker or delivering the idle alarm.
    let queued = display.hasPendingOriginalPosition
    #expect(!queued)
    #expect(display.reading == nil && display.focus == nil && display.visiblePage == nil)
    #expect(throws: ReadingError.locked) { try fixture.session.perform(.read) }
    await controller.unlock()?.value
    try #require(controller.state == .unlocked)
    #expect(display.focus == nil && display.visiblePage == nil && !display.hasPendingOriginalPosition)
}

private enum RegistrationExpiry: CaseIterable { case beforeCommit, afterCommit, afterCommitWithoutEdits }

@Test(.readerFixture, arguments: RegistrationExpiry.allCases) @MainActor
private func idleExpiryOnlyWarnsAboutStagedEditsAfterCommit(_ timing: RegistrationExpiry) async throws {
    let fixture = try RegistrationFixture(.protected, pauseAfterCommit: true)
    defer { fixture.close() }
    let clock = FixtureWindowClock()
    let binding = WindowProtection(session: fixture.session, clock: clock, visible: { true }, cover: {})
    let controller = try #require(binding)
    await controller.unlock()?.value
    try #require(controller.state == .unlocked)
    let initial = try await fixture.open()
    let grant = try fixture.session.permit()
    let pending: Task<Void, Never>
    if timing == .afterCommitWithoutEdits {
        pending = try #require(fixture.reader.remember())
        try await fixture.gate.wait()
    } else {
        pending = try await fixture.stage().task
    }
    try #require(clock.count == 1)
    if timing != .beforeCommit {
        fixture.gate.release()
        try await fixture.gate.wait(afterCommit: true)
    }
    try #require(fixture.reader.isRemembering && fixture.reader.rememberedDocument == nil)
    clock.advance(.seconds(300), deliver: false)
    try #require(controller.state == .unlocked && fixture.reader.display.reading == nil)
    fixture.gate.release()
    await pending.value
    #expect(fixture.session.isLocked && !fixture.reader.hasPendingWrites)
    #expect(throws: ReadingError.stale) { try grant.check() }
    try #require(await fixture.store.finishWarnings())
    await controller.unlock()?.value
    try #require(controller.state == .unlocked)
    let cold = LibraryStore(root: fixture.store.root, scope: .protected)
    await fixture.reader.recovery.check()
    let committed = timing != .beforeCommit
    let expectedWarning = committed && timing != .afterCommitWithoutEdits
    let destination = try await fixture.session.destination(in: cold)
    #expect(destination == (committed ? .local(initial.document) : nil))
    if committed {
        #expect(try await fixture.savedAnchor(initial.document) == initial.anchor)
        #expect(try await fixture.savedAnchor(initial.document, restoring: true) == initial.anchor)
    }
    let recovered = try await cold.recover(permit: fixture.session.permit())
    if !expectedWarning {
        #expect(recovered.interrupted == 0 && fixture.reader.recovery.state == .clear)
        return
    }
    #expect(recovered.interrupted == 1)
    guard case .interrupted = fixture.reader.recovery.state else {
        Issue.record("Missing interrupted-save warning after reauthorization")
        return
    }
}

private enum PreferenceSave: CaseIterable { case drained, queued, rejected }

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], PreferenceSave.allCases) @MainActor
private func coalescedStylesPreserveThePassageChosenByAnotherWindow(
    scope: Protection, when: PreferenceSave
) async throws {
    let fixture = try RegistrationFixture(scope)
    defer { fixture.close() }
    let initial = try await fixture.open()
    let reader = fixture.reader
    fixture.gate.release()
    try await #require(reader.remember()).value
    try #require(reader.filePositionStatus == .saved)
    let peer = ReaderWindow(
        session: WindowSession(scope: scope, authenticator: fixture.owner), store: fixture.store)
    defer { peer.close() }
    if peer.session.isLocked { try await peer.session.unlock() }
    await peer.reopenLocal(initial.document).value
    let preferred = try #require(try await reader.session.find("upward arrow")).position
    let final = try #require(try await reader.session.find("in your notebook")).position
    try #require(initial.anchor != preferred && preferred != final && initial.anchor != final)
    peer.checkFocus { true }
    _ = try peer.display.selectInReader(preferred, from: #require(peer.display.focus))
    try #require(await peer.finishWrites())
    peer.checkFocus { false }
    if when == .rejected { try await fixture.store.rejectLocalWrite(.progress) }
    reader.checkFocus { false }
    let focus = try #require(reader.display.focus)
    _ = try reader.display.observeReaderViewport(preferred, from: focus)
    let saved = await reader.finishWrites()
    try #require(saved == (when != .rejected))
    var atPreferred = initial.style
    atPreferred.pointSize = 23
    var atFinal = initial.style
    atFinal.pointSize = 27
    reader.checkFocus { true }
    try reader.setStyle(atPreferred)
    if when == .drained { try #require(await reader.finishWrites()) }
    reader.checkFocus { false }
    _ = try reader.display.observeReaderViewport(final, from: focus)
    reader.checkFocus { true }
    try reader.setStyle(atFinal)
    if when == .rejected {
        try await fixture.store.rejectLocalWrite(nil)
        reader.retryWrite()
    }
    try #require(await reader.finishWrites() && reader.filePositionStatus == .saved)
    let cold = LibraryStore(root: fixture.store.root, scope: scope)
    let fresh = WindowSession(scope: scope, authenticator: fixture.owner)
    let returning = WindowSession(scope: scope, id: reader.session.id, authenticator: fixture.owner)
    defer {
        fresh.close()
        returning.close()
    }
    if scope == .protected {
        try await fresh.unlock()
        try await returning.unlock()
    }
    let shared = try await fresh.reopenLocal(initial.document, from: cold, using: LocalFiles())
    let restored = try await returning.reopenLocal(
        initial.document, from: cold, using: LocalFiles(), restoring: true)
    #expect(restored.anchor == final && restored.style == atFinal)
    #expect(shared.anchor == preferred)
    #expect(shared.style == atPreferred)
}

@Test(.readerFixture) @MainActor
func lockingAfterRegistrationCommitsButBeforeAttachmentWarnsAboutStagedEdits() async throws {
    let fixture = try RegistrationFixture(.protected, pauseAfterCommit: true)
    defer { fixture.close() }
    let initial = try await fixture.open()
    let pending = try await fixture.stage()
    fixture.gate.release()
    try await fixture.gate.wait(afterCommit: true)
    try #require(fixture.reader.isRemembering && fixture.reader.rememberedDocument == nil)
    fixture.session.lock()
    #expect(fixture.store.hasPendingWarnings)
    fixture.gate.release()
    await pending.task.value
    try #require(await fixture.store.finishWarnings())
    try await fixture.session.unlock()
    let cold = LibraryStore(root: fixture.store.root, scope: .protected)
    #expect(try await cold.recover(permit: fixture.session.permit()).interrupted == 1)
    #expect(try await fixture.savedAnchor(initial.document) == initial.anchor)
    #expect(try await fixture.savedAnchor(initial.document, restoring: true) == initial.anchor)
}
