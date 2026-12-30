import Foundation
import SQLite3
import Testing
import UnboundFixtures
import UnboundRendering
import os

@testable import UnboundCore

// Alternate between resumeFile's uncommitted grant renewal and the subsequent
// focused position save. The latter runs only after the former has rolled back.
final class FileResumePauses: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (count: 0, limit: 0, commits: 0))
    private let release = DispatchSemaphore(value: 0)
    func hold(_ count: Int) { state.withLock { $0.limit = count } }
    func signal() { release.signal() }
    var commits: Int { state.withLock { $0.commits } }

    func checkpoint(_ step: StorageCheckpoint) {
        if step == .committedFileResume { state.withLock { $0.commits += 1 } }
    }

    func now() -> Date {
        let block = state.withLock { state in
            guard state.count < state.limit else { return false }
            state.count += 1
            return true
        }
        if block { #expect(release.wait(timeout: .now() + 8) == .success) }
        return Date()
    }

    @MainActor func wait(for count: Int) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !state.withLock({ $0.count == count }) {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }
    }
}

private enum ResumeInterruption: CaseIterable {
    case task, beforeRollback, afterRollback, repeatedInput, withoutMovement
}

@Test(.hostedScene, arguments: ResumeInterruption.allCases) @MainActor
private func windowCancelPreventsAFreshGrantAfterResumeRollsBack(_ action: ResumeInterruption) async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: "Gauge.pdf")
    let missing = directory.appending(component: "Missing.pdf")
    let replacement = directory.appending(component: "Relinked.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let bytes = ReferenceManual.pdf(.inserted)
    try bytes.write(to: missing)
    try bytes.write(to: replacement)
    let root = directory.appending(component: "store")
    let pauses = FileResumePauses()
    let store = LibraryStore(root: root, scope: .ordinary, now: pauses.now, checkpoint: pauses.checkpoint)
    let session = WindowSession(scope: .ordinary)
    let reader = ReaderWindow(session: session, store: store)
    defer { reader.close() }
    await reader.openFile(missing).value
    try await #require(reader.remember()).value
    let destination = try #require(reader.rememberedDocument)
    let prior = try await store.localFile(destination, permit: session.permit())
    await reader.openFile(file).value
    try await #require(reader.remember()).value
    let source = try #require(reader.rememberedDocument)
    let first = try #require(try await session.find("upward arrow")).position
    let second = try #require(try await session.find("station log")).position
    try FileManager.default.removeItem(at: missing)
    await reader.reopenLocal(destination).value
    try #require(reader.relinkTarget == destination)
    reader.checkFocus { true }

    let rounds = action == .repeatedInput ? 12 : 1
    pauses.hold(rounds * 2)
    let opening = try #require(reader.relink(destination, to: replacement))
    defer {
        pauses.hold(0)
        pauses.signal()
        opening.cancel()
    }
    if action == .withoutMovement {
        try await pauses.wait(for: 1)
        try #require(session.fileResume != nil && reader.isOpening && pauses.commits == 0)
        let listed = try #require(reader.localItems.first { $0.id == destination })
        reader.cancelOpen()
        pauses.hold(0)
        pauses.signal()
        await opening.value
        try #require(await reader.finishWrites() && !reader.isOpening)
        let cold = LibraryStore(root: root, scope: .ordinary)
        let saved = try await cold.localFile(destination, permit: session.permit())
        #expect(pauses.commits == 0 && listed.lifetime.isCurrent)
        #expect(saved.access == prior.access && saved.bookmark == prior.bookmark)
        #expect(saved.pathKey == prior.pathKey && saved.name == prior.name)
        #expect(reader.rememberedDocument == source && reader.problem == nil)
        #expect(try await session.destination(in: cold) == .local(source))
        return
    }
    var last = first
    for index in 0..<rounds {
        try await pauses.wait(for: 2 * index + 1)
        try #require(reader.isOpening && session.fileResume != nil && reader.filePositionStatus == .saved)
        try #require(pauses.commits == 0)
        last = index.isMultiple(of: 2) ? first : second
        _ = try reader.display.selectInReader(last, from: #require(reader.display.focus))
        if action == .beforeRollback { reader.cancelOpen() }
        pauses.signal()
        try await pauses.wait(for: 2 * index + 2)
        try #require(reader.isOpening && reader.filePositionStatus == .saving && pauses.commits == 0)
        switch action {
        case .task: opening.cancel()
        case .afterRollback: reader.cancelOpen()
        case .beforeRollback, .repeatedInput, .withoutMovement: break
        }
        pauses.signal()
    }
    await opening.value
    try #require(await reader.finishWrites() && !reader.isOpening)
    let cold = LibraryStore(root: root, scope: .ordinary)
    let outgoing = try await cold.localFile(source, permit: session.permit())
    let saved = try await cold.localFile(destination, permit: session.permit())
    let restored = try await session.destination(in: cold)
    #expect(outgoing.history.windows[session.id]?.passage.position == last)
    #expect(outgoing.history.focused[outgoing.current]?.passage.position == last)
    if action == .repeatedInput {
        #expect(pauses.commits == 1 && saved.access != prior.access)
        #expect(reader.rememberedDocument == destination && restored == .local(destination))
    } else {
        #expect(pauses.commits == 0)
        #expect(saved.access == prior.access && saved.bookmark == prior.bookmark)
        #expect(reader.rememberedDocument == source && restored == .local(source))
    }
}

extension LibraryStore {
    fileprivate func setPositionStorageBlocked(_ blocked: Bool) throws {
        let aside = root.deletingLastPathComponent().appending(component: "aside")
        if blocked {
            try FileManager.default.moveItem(at: root, to: aside)
            try Data([0]).write(to: root)
        } else {
            try #require(try Data(contentsOf: root) == Data([0]))
            try FileManager.default.removeItem(at: root)
            try FileManager.default.moveItem(at: aside, to: root)
        }
    }
}

@Test(.hostedScene, arguments: [false, true], [false, true]) @MainActor
func cancelledLocateCannotReturnOnPositionRetry(peerRelinks: Bool, cancelTask: Bool) async throws {
    try await retryAfterRollback(peerRelinks: peerRelinks, action: cancelTask ? .cancelTask : .cancelWindow)
}

@Test(.hostedScene, arguments: [false, true]) @MainActor
func retryingLocateAfterRollbackRequiresTheOriginalGrant(peerRelinks: Bool) async throws {
    try await retryAfterRollback(peerRelinks: peerRelinks, action: .tryAgain)
}

private enum RollbackAction { case cancelTask, cancelWindow, tryAgain }

@MainActor private func retryAfterRollback(peerRelinks: Bool, action: RollbackAction) async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: "Gauge.pdf")
    let missing = directory.appending(component: "Missing.pdf")
    let selected = directory.appending(component: "Selected.pdf")
    let newer = directory.appending(component: "Newer.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let bytes = ReferenceManual.pdf(.inserted)
    for url in [missing, selected, newer] { try bytes.write(to: url) }
    let root = directory.appending(component: "store")
    let pauses = FileResumePauses()
    let store = LibraryStore(root: root, scope: .ordinary, now: pauses.now, checkpoint: pauses.checkpoint)
    let session = WindowSession(scope: .ordinary)
    let reader = ReaderWindow(session: session, store: store)
    let peer = WindowSession(scope: .ordinary)
    defer {
        pauses.signal()
        reader.close()
        peer.close()
    }
    await reader.openFile(missing).value
    try await #require(reader.remember()).value
    let target = try #require(reader.rememberedDocument)
    await reader.openFile(file).value
    try await reader.display.go(to: 2, mode: .original)
    try await #require(reader.remember()).value
    let current = try #require(reader.rememberedDocument)
    let point = try #require(try await session.find("station log")).position
    let initial = try #require(reader.display.focus)
    try FileManager.default.removeItem(at: missing)
    await reader.reopenLocal(target).value
    reader.checkFocus { true }
    pauses.hold(1)
    let opening = try #require(reader.relink(target, to: selected))
    try await pauses.wait(for: 1)
    do {
        SourcePDF.workQueue.suspend()
        defer { SourcePDF.workQueue.resume() }
        try reader.display.selectInOriginal(point, from: initial) { #expect($0.position == point) }
        try #require(reader.display.hasPendingOriginalPosition)
        pauses.signal()
        let prior = try await store.localFile(target, permit: session.permit())
        try #require(prior.name == missing.lastPathComponent && pauses.commits == 0)
        switch action {
        case .cancelTask: opening.cancel()
        case .cancelWindow: reader.cancelOpen()
        case .tryAgain: break
        }
        try await store.setPositionStorageBlocked(true)
    }
    await opening.value
    try #require(!reader.isOpening && reader.filePositionStatus == .failed && pauses.commits == 0)
    try await store.setPositionStorageBlocked(false)
    if peerRelinks { try await peer.relinkLocal(target, to: newer, in: store, using: LocalFiles()) }
    let expected = try await store.localFile(target, permit: peer.permit())
    let commits = pauses.commits
    if action == .tryAgain { try #require(reader.problem == .progress && reader.canRetry) }
    if reader.problem == .progress {
        try await #require(reader.retry()).value
    } else {
        reader.retryWrite()
    }
    try #require(await reader.finishWrites())
    let cold = LibraryStore(root: root, scope: .ordinary)
    let saved = try await cold.localFile(target, permit: session.permit())
    let outgoing = try await cold.localFile(current, permit: session.permit())
    #expect(outgoing.history.windows[session.id]?.passage.position == point)
    #expect(outgoing.history.focused[outgoing.current]?.passage.position == point)
    if action == .tryAgain && !peerRelinks {
        #expect(pauses.commits == commits + 1 && saved.name == selected.lastPathComponent)
        #expect(reader.rememberedDocument == target && reader.problem == nil)
        #expect(try await session.destination(in: cold) == .local(target))
        return
    }
    if action == .tryAgain { #expect(reader.problem == .savedAccessChanged && !reader.canRetry) }
    #expect(pauses.commits == commits && saved.access == expected.access)
    #expect(
        saved.name == expected.name && saved.pathKey == expected.pathKey
            && saved.bookmark == expected.bookmark)
    #expect(reader.rememberedDocument == current && reader.display.reading?.anchor == point)
    #expect(try await session.destination(in: cold) == .local(current))
}

extension LibraryStore {
    // As in CatalogPressureTests, the disposable SQLite catalog
    // returns SQLITE_FULL during db.save, before FileResumeAttempt.requireCurrent.
    fileprivate func rejectLocalWrites(_ enabled: Bool) throws {
        let parent = try #require(realpath(files.directory.path, nil))
        defer { free(parent) }
        let path = String(cString: parent) + "/catalog.sqlite"
        var raw: OpaquePointer?
        let status = sqlite3_open_v2(path, &raw, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW, nil)
        defer { if let raw { sqlite3_close(raw) } }
        try #require(status == SQLITE_OK)
        let sql =
            enabled
            ? """
            CREATE TABLE pressure (id INTEGER PRIMARY KEY AUTOINCREMENT, value INTEGER);
            INSERT INTO pressure(id) VALUES(9223372036854775807);
            CREATE TRIGGER reject_local BEFORE INSERT ON objects
            WHEN NEW.kind = \(CatalogKind.local.rawValue)
            BEGIN
                INSERT INTO pressure(value) VALUES(1);
            END;
            """ : "DROP TRIGGER reject_local; DROP TABLE pressure;"
        try #require(sqlite3_exec(raw, sql, nil, nil, nil) == SQLITE_OK)
    }
}

private enum StopLocate: CaseIterable { case none, task, window }

@Test(.hostedScene, arguments: StopLocate.allCases) @MainActor
private func cancelPreventsRetryWhenTheLocateWriteFailsBeforeCheckingForMovement(_ action: StopLocate)
    async throws
{
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: "Gauge.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let root = directory.appending(component: "store")
    let pauses = FileResumePauses()
    let store = LibraryStore(root: root, scope: .ordinary, now: pauses.now, checkpoint: pauses.checkpoint)
    let session = WindowSession(scope: .ordinary)
    let reader = ReaderWindow(session: session, store: store)
    defer {
        pauses.signal()
        reader.close()
    }
    let missing = directory.appending(component: "Missing.pdf")
    let replacement = directory.appending(component: "Located.pdf")
    let bytes = ReferenceManual.pdf(.inserted)
    try bytes.write(to: missing)
    try bytes.write(to: replacement)
    await reader.openFile(missing).value
    try await #require(reader.remember()).value
    let destination = try #require(reader.rememberedDocument)
    await reader.openFile(file).value
    try await #require(reader.remember()).value
    let source = try #require(reader.rememberedDocument)
    let text = try #require(try await session.find("station log")).position
    let prior = try await store.localFile(destination, permit: session.permit())
    try FileManager.default.removeItem(at: missing)
    await reader.reopenLocal(destination).value
    try #require(reader.relinkTarget == destination)
    reader.checkFocus { true }
    try await store.rejectLocalWrites(true)
    pauses.hold(1)
    let opening = try #require(reader.relink(destination, to: replacement))
    try await pauses.wait(for: 1)
    try #require(reader.isOpening && session.fileResume != nil)
    _ = try reader.display.selectInReader(text, from: #require(reader.display.focus))
    switch action {
    case .task: opening.cancel()
    case .window: reader.cancelOpen()
    case .none: break
    }
    pauses.signal()
    await opening.value
    try #require(await reader.display.progress.flush() == .failed)
    try #require(!reader.isOpening && reader.rememberedDocument == source && pauses.commits == 0)
    try await store.rejectLocalWrites(false)
    let rolledBack = try await store.localFile(destination, permit: session.permit())
    try #require(rolledBack.access == prior.access && rolledBack.bookmark == prior.bookmark)
    if action != .none {
        #expect(reader.relinkTarget == nil)
        #expect(reader.problem == nil || reader.problem == .progress)
    }
    // Use only the available recovery actions. After Cancel the only remaining
    // unsaved input should be the position on the still-visible PDF.
    if reader.canRetry && reader.problem != .progress {
        try #require(reader.problem == .unavailable && reader.relinkTarget == destination)
        try await #require(reader.retry()).value
        try #require(reader.problem == .progress && reader.filePositionStatus == .failed)
    }
    if reader.problem == .progress {
        try await #require(reader.retry()).value
    } else {
        reader.display.progress.retry()
    }
    try #require(await reader.finishWrites())
    let cold = LibraryStore(root: root, scope: .ordinary)
    let saved = try await cold.localFile(destination, permit: session.permit())
    let outgoing = try await cold.localFile(source, permit: session.permit())
    #expect(outgoing.history.windows[session.id]?.passage.position == text)
    #expect(outgoing.history.focused[outgoing.current]?.passage.position == text)
    if action == .none {
        #expect(pauses.commits == 1 && saved.name == replacement.lastPathComponent)
        #expect(reader.rememberedDocument == destination)
    } else {
        #expect(pauses.commits == 0)
        #expect(saved.access == prior.access)
        #expect(saved.bookmark == prior.bookmark)
        #expect(saved.name == prior.name)
        #expect(saved.pathKey == prior.pathKey)
        #expect(reader.rememberedDocument == source)
        #expect(try await session.destination(in: cold) == .local(source))
    }
}
