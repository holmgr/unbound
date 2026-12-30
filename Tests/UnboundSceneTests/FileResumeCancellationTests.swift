import Foundation
import Testing
import UnboundFixtures
import UnboundRendering
import os

@testable import UnboundCore

// Alternate between resumeFile's uncommitted grant renewal and the subsequent
// focused position save. The latter runs only after the former has rolled back.
private final class FileResumePauses: Sendable {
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
    case task, beforeRollback, afterRollback, repeatedInput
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
        case .beforeRollback, .repeatedInput: break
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
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: "Gauge.pdf")
    let missing = directory.appending(component: "Missing.pdf")
    let cancelled = directory.appending(component: "Cancelled.pdf")
    let newer = directory.appending(component: "Newer.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let bytes = ReferenceManual.pdf(.inserted)
    for url in [missing, cancelled, newer] { try bytes.write(to: url) }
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
    let opening = try #require(reader.relink(target, to: cancelled))
    try await pauses.wait(for: 1)
    do {
        SourcePDF.workQueue.suspend()
        defer { SourcePDF.workQueue.resume() }
        try reader.display.selectInOriginal(point, from: initial) { #expect($0.position == point) }
        try #require(reader.display.hasPendingOriginalPosition)
        pauses.signal()
        let prior = try await store.localFile(target, permit: session.permit())
        try #require(prior.name == missing.lastPathComponent && pauses.commits == 0)
        if cancelTask { opening.cancel() } else { reader.cancelOpen() }
        try await store.setPositionStorageBlocked(true)
    }
    await opening.value
    try #require(!reader.isOpening && reader.filePositionStatus == .failed && pauses.commits == 0)
    try await store.setPositionStorageBlocked(false)
    if peerRelinks { try await peer.relinkLocal(target, to: newer, in: store, using: LocalFiles()) }
    let expected = try await store.localFile(target, permit: peer.permit())
    let commits = pauses.commits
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
    #expect(pauses.commits == commits && saved.access == expected.access)
    #expect(
        saved.name == expected.name && saved.pathKey == expected.pathKey
            && saved.bookmark == expected.bookmark)
    #expect(reader.rememberedDocument == current && reader.display.reading?.anchor == point)
    #expect(try await session.destination(in: cold) == .local(current))
}
