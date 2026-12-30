import Foundation
import Testing
import UnboundFixtures
import os

@testable import UnboundCore
@testable import UnboundRendering

private final class CommittedFileGate: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: 0)
    private let release = DispatchSemaphore(value: 0)

    func arm() { state.withLock { $0 = 1 } }
    func signal() { release.signal() }

    func checkpoint(_ step: StorageCheckpoint) {
        guard step == .committedFileResume || step == .committedActivation else { return }
        let block = state.withLock { state in
            guard state == 1 else { return false }
            state = 2
            return true
        }
        if block { #expect(release.wait(timeout: .now() + 8) == .success) }
    }

    @MainActor func wait() async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !state.withLock({ $0 == 2 }) {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }
    }
}

private enum FileWriterState {
    case present, close, lock, reauthorize
}

@Test(.hostedScene, arguments: [false, true]) @MainActor
private func currentWriterRetiresChangedRows(newRevision: Bool) async throws {
    try await checkCommittedFileChange(.present, newRevision: newRevision)
}

@Test(.hostedScene, arguments: [FileWriterState.close, .lock, .reauthorize], [false, true]) @MainActor
private func committedFileChangeOutlivesItsWriter(_ action: FileWriterState, newRevision: Bool)
    async throws
{
    try await checkCommittedFileChange(action, newRevision: newRevision)
}

@MainActor private func checkCommittedFileChange(_ action: FileWriterState, newRevision: Bool) async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let original = directory.appending(component: "Gauge.pdf")
    let replacement = directory.appending(component: "Relinked.pdf")
    let other = directory.appending(component: "Other.pdf")
    let bytes = ReferenceManual.pdf(.original)
    try bytes.write(to: original)
    try bytes.write(to: replacement)
    try ReferenceManual.pdf(.inserted).write(to: other)
    let root = directory.appending(component: "store")
    let gate = CommittedFileGate()
    let owner = SceneOwner()
    let scope: Protection = action == .lock || action == .reauthorize ? .protected : .ordinary
    let store = LibraryStore(root: root, scope: scope, now: { Date() }, checkpoint: gate.checkpoint)
    let writer = WindowSession(scope: scope, authenticator: owner)
    let reader = ReaderWindow(session: writer, store: store)
    let peer = ReaderWindow(session: WindowSession(scope: scope, authenticator: owner), store: store)
    defer {
        reader.close()
        peer.close()
    }
    if scope == .protected {
        try await writer.unlock()
        try await peer.session.unlock()
    }
    await reader.openFile(original).value
    try await #require(reader.remember()).value
    let document = try #require(reader.rememberedDocument)
    if newRevision {
        try ReferenceManual.pdf(.inserted).write(to: original)
        await reader.changes.check()?.value
        try #require(reader.changes.hasOffer)
    } else {
        await reader.openFile(other).value
        try await #require(reader.remember()).value
        try FileManager.default.removeItem(at: original)
        await reader.reopenLocal(document).value
        try #require(reader.relinkTarget == document)
    }
    await peer.loadRecentFiles()
    let prior = try #require(peer.localItems.first { $0.id == document })
    try #require(peer.library.contains(prior))
    let permit = try writer.permit()
    gate.arm()
    let opening = try #require(
        newRevision ? reader.acceptChange(.beginning) : reader.relink(document, to: replacement))
    defer { gate.signal() }
    try await gate.wait()
    // The writer is still inside the store, after COMMIT but before
    // returning to the main actor. The peer must already refuse the old row.
    #expect(!prior.lifetime.isCurrent)
    #expect(!peer.library.contains(prior))
    var restore: Task<Void, Never>?
    switch action {
    case .present: break
    case .close: reader.close()
    case .lock, .reauthorize:
        writer.lock()
        #expect(reader.display.reading == nil && reader.localItems.isEmpty)
        #expect(throws: ReadingError.locked) { try writer.validate(permit) }
        if action == .reauthorize {
            try await writer.unlock()
            #expect(throws: ReadingError.stale) { try writer.validate(permit) }
            restore = reader.restoreWindow(writer.id)
            try #require(restore != nil)
        }
    }
    gate.signal()
    await opening.value
    await restore?.value
    let committed = try await store.localFile(document, permit: peer.session.permit())
    let changed =
        newRevision ? committed.current != prior.revision : committed.name == replacement.lastPathComponent
    try #require(changed)
    if action == .lock || action == .close {
        #expect(reader.display.reading == nil && !reader.isOpening)
    } else {
        #expect(reader.rememberedDocument == document)
    }
    let retired = !prior.lifetime.isCurrent && !peer.library.contains(prior)
    let stale = peer.openDocument(.file(prior))
    let refused = stale == nil
    await stale?.value
    let stayed = peer.display.reading == nil
    #expect(retired)
    #expect(refused && stayed)
}

private enum SameFileInput: CaseIterable {
    case unchanged, moved, returned, many
}

@Test(.hostedScene, arguments: SameFileInput.allCases, [false, true]) @MainActor
private func sameFileReopenFollowsTheLastVisibleChoice(_ action: SameFileInput, beforeCommit: Bool)
    async throws
{
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: "Gauge.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let root = directory.appending(component: "store")
    let gate = CommittedFileGate()
    let store = LibraryStore(root: root, scope: .ordinary, now: { Date() }, checkpoint: gate.checkpoint)
    let reader = ReaderWindow(session: WindowSession(scope: .ordinary), store: store)
    let peer = ReaderWindow(session: WindowSession(scope: .ordinary), store: store)
    defer {
        reader.close()
        peer.close()
    }
    await reader.openFile(file).value
    try await #require(reader.remember()).value
    let document = try #require(reader.rememberedDocument)
    reader.checkFocus { true }
    let start = try #require(try await reader.session.find("upward arrow")).position
    let middle = try #require(try await reader.session.find("station log")).position
    _ = try reader.display.selectInReader(start, from: #require(reader.display.focus))
    try #require(await reader.finishWrites())
    reader.checkFocus { false }
    await peer.reopenLocal(document).value
    peer.checkFocus { true }
    try await peer.display.go(to: 3)
    let other = try #require(peer.display.reading?.anchor)
    try #require(other != start && other != middle && middle != start)
    try #require(await peer.finishWrites())
    peer.checkFocus { false }
    reader.checkFocus { true }
    let read = PendingReopen(file)
    var presenting = beforeCommit
    if beforeCommit {
        NSFileCoordinator.addFilePresenter(read)
    } else {
        gate.arm()
    }
    let opening = reader.reopenLocal(document)
    defer {
        gate.signal()
        read.resume.signal()
        if presenting { NSFileCoordinator.removeFilePresenter(read) }
        opening.cancel()
    }
    if beforeCommit {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !read.reading.withLock({ $0 }) {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }
    } else {
        try await gate.wait()
    }
    try #require(reader.display.reading?.anchor == start && reader.isOpening)
    var focus = try #require(reader.display.focus)
    let expected: SourcePosition
    switch action {
    case .unchanged: expected = other
    case .moved:
        focus = try reader.display.selectInReader(middle, from: focus)
        expected = middle
    case .returned, .many:
        for _ in 0..<(action == .many ? 40 : 1) {
            focus = try reader.display.selectInReader(middle, from: focus)
            focus = try reader.display.selectInReader(start, from: focus)
        }
        expected = start
    }
    if action != .unchanged { try #require(reader.display.reading?.anchor == expected) }
    gate.signal()
    read.resume.signal()
    await opening.value
    if presenting {
        NSFileCoordinator.removeFilePresenter(read)
        presenting = false
    }
    try #require(await reader.finishWrites())
    try #require(reader.problem == nil && reader.filePositionStatus == .saved)
    let cold = LibraryStore(root: root, scope: .ordinary)
    let window = WindowSession(scope: .ordinary, id: reader.session.id)
    let fresh = WindowSession(scope: .ordinary)
    defer {
        window.close()
        fresh.close()
    }
    let restored = try await window.reopenLocal(document, from: cold, using: LocalFiles(), restoring: true)
    let preferred = try await fresh.reopenLocal(document, from: cold, using: LocalFiles())
    #expect(restored.anchor == expected)
    #expect(preferred.anchor == expected)
    #expect(reader.display.reading?.anchor == expected)
    #expect(try reader.session.perform(.read).anchor == restored.anchor)
}
