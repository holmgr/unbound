import Foundation
import Observation
import Testing
import UnboundFixtures
import os

@testable import UnboundCore

@Test(.libraryFixture) @MainActor
func forgetWindowClosesEverySavedCopyEvenIfTheSourceIsGoneButKeepsIndependentReaders() async throws {
    let source = try ScratchSpace()
    defer { try? source.remove() }
    let file = source.root.appending(component: "Missing.pdf")
    let store = LibraryStore(root: source.root.appending(component: "Library"), scope: .ordinary)
    let files = LocalFiles()
    let owner = WindowSession(scope: .ordinary)
    let peer = WindowSession(scope: .ordinary)
    let other = WindowSession(scope: .ordinary)
    let temporary = WindowSession(scope: .ordinary)
    let bytes = ReferenceManual.pdf(.original)
    try bytes.write(to: file)
    let active = try await temporary.openFile(file, using: files)
    let first = try await owner.openFile(file, using: files)
    let document = try await owner.rememberLocal(in: store, using: files)
    try await peer.reopenLocal(document, from: store, using: files)
    let display = ReadingPresentation(session: peer)
    try display.progress.begin(in: store)
    try await display.presentCurrent()
    let monitor = try await owner.monitorLocal(using: files) { _ in }
    try FileManager.default.removeItem(at: file)
    try await other.confirmRemoval(other.reviewLocalRemoval(document, in: store))
    #expect(try await store.localItems(permit: owner.permit()).isEmpty)
    #expect(try await owner.destination(in: store) == nil)
    #expect(throws: ReadingError.empty) { try owner.originalBytes(for: first.revision) }
    #expect(throws: ReadingError.empty) { try peer.perform(.copy) }
    #expect(!monitor.isActive && display.reading == nil && display.slice == nil)
    #expect(display.progress.document == nil && display.progress.status == .inactive)
    #expect(!owner.isClosed && !peer.isClosed)
    #expect(try temporary.originalBytes(for: active.revision) == bytes)
    let opened = try await owner.open(OpenPDF(data: bytes))
    #expect(opened.document != document)
    #expect(!FileManager.default.fileExists(atPath: file.path))
}

@Test(.libraryFixture, arguments: [StorageCheckpoint.willCommitRemoval, .committedRemoval])
@MainActor
func forgetWindowRevocationNotifiesPeersOnlyIfTheTransactionCommitted(_ stop: StorageCheckpoint) async throws
{
    let source = try ScratchSpace()
    defer { try? source.remove() }
    let file = source.root.appending(component: "Removed.pdf")
    let files = LocalFiles()
    let credentials = StorageOwner()
    let owner = WindowSession(scope: .protected, authenticator: credentials)
    let other = WindowSession(scope: .protected, authenticator: credentials)
    try await owner.unlock()
    try await other.unlock()
    let permit = try owner.permit()
    let store = LibraryStore(
        root: source.root.appending(component: "Library"), scope: .protected,
        now: { Date() }, checkpoint: { checkpoint in if checkpoint == stop { permit.revoke() } })
    let bytes = ReferenceManual.pdf(.original)
    try bytes.write(to: file)
    try await owner.openFile(file, using: files)
    let document = try await owner.rememberLocal(in: store, using: files)
    try await other.reopenLocal(document, from: store, using: files)
    await #expect(throws: ReadingError.stale) {
        try await owner.confirmRemoval(owner.reviewLocalRemoval(document, in: store))
    }
    let deleted = stop == .committedRemoval
    let hasPage = (try? other.perform(.inspect)) != nil
    let hasRecord = try await store.localItems(permit: other.permit()).count == 1
    #expect(hasPage == !deleted && hasRecord == !deleted)
    #expect(!other.isLocked)
    let unchanged = try Data(contentsOf: file) == bytes
    #expect(unchanged)
    owner.lock()
    other.lock()
}

@Test(.libraryFixture) @MainActor
func forgetWindowBlocksEditsOnlyForTheReviewedFileUntilCancellationRollsBack() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let file = space.root.appending(component: "Waves.pdf")
    let other = space.root.appending(component: "Tables.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    try ReferenceManual.pdf(.inserted).write(to: other)
    let gate = DispatchSemaphore(value: 0)
    let started = OSAllocatedUnfairLock(initialState: false)
    let store = LibraryStore(
        root: space.root.appending(component: "Library"), scope: .ordinary, now: { Date() },
        checkpoint: { step in
            if step == .willCommitRemoval {
                started.withLock { $0 = true }
                _ = gate.wait(timeout: .now() + 4)
            }
        })
    let files = LocalFiles()
    let owner = WindowSession(scope: .ordinary)
    let peer = WindowSession(scope: .ordinary)
    let independent = WindowSession(scope: .ordinary)
    try await owner.openFile(file, using: files)
    let document = try await owner.rememberLocal(in: store, using: files)
    try await peer.reopenLocal(document, from: store, using: files)
    try await independent.openFile(other, using: files)
    _ = try await independent.rememberLocal(in: store, using: files)
    let progress = WindowProgress(session: peer)
    try progress.begin(in: store)
    let review = try await owner.reviewLocalRemoval(document, in: store)
    let deletion = Task { try await owner.confirmRemoval(review) }
    defer {
        deletion.cancel()
        gate.signal()
    }
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    while !started.withLock({ $0 }) {
        try #require(ContinuousClock.now < deadline)
        try await Task.sleep(for: .milliseconds(5))
    }
    // Request rollback as soon as the writer reaches the checkpoint. A slow
    // page load in the independent window must not decide whether we commit.
    deletion.cancel()
    #expect(!peer.canEditBookmarks && !owner.canEditBookmarks)
    let refreshed = OSAllocatedUnfairLock(initialState: false)
    _ = withObservationTracking {
        peer.canEditBookmarks
    } onChange: {
        refreshed.withLock { $0 = true }
    }
    #expect(throws: ReadingError.stale) { try peer.prepareBookmark(in: store) }
    #expect(throws: ReadingError.stale) { try peer.captureProgress(.restoreWindow) }
    progress.note(.restoreWindow)
    #expect(progress.status == .saved)
    #expect(throws: ReadingError.stale) { try owner.perform(.mode(.original)) }
    await #expect(throws: ReadingError.stale) { try await peer.showPage(2) }
    #expect(try peer.perform(.read).anchor.page == 0)
    #expect(independent.canEditBookmarks)
    try await independent.showPage(1)
    gate.signal()
    await #expect(throws: CancellationError.self) { try await deletion.value }
    #expect(refreshed.withLock { $0 })
    #expect(owner.canEditBookmarks && peer.canEditBookmarks)
    try await peer.showPage(2)
    try await peer.addBookmark(in: store)
    #expect(try await owner.bookmarks(in: store).count == 1)
}

@Test(.libraryFixture) @MainActor
func forgetWindowRegistrationNeverRetainsThePrivatePDFWhileStorageIsBlocked() async throws {
    let source = try ScratchSpace()
    defer { try? source.remove() }
    let file = source.root.appending(component: "Temporary.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let gate = DispatchSemaphore(value: 0)
    let started = OSAllocatedUnfairLock(initialState: false)
    let store = LibraryStore(
        root: source.root.appending(component: "store"), scope: .protected,
        now: {
            started.withLock { $0 = true }
            _ = gate.wait(timeout: .now() + 4)
            return Date()
        })
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    try await owner.unlock()
    let files = LocalFiles()
    try await owner.openFile(file, using: files)
    weak var document: SourcePDF?
    document = try owner.activeSource().pdf
    let write = Task { try await owner.rememberLocal(in: store, using: files) }
    defer { gate.signal() }
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    while !started.withLock({ $0 }) {
        try #require(ContinuousClock.now < deadline)
        try await Task.sleep(for: .milliseconds(5))
    }
    owner.lock()
    let released = document == nil
    gate.signal()
    #expect(released)
    await #expect(throws: ReadingError.stale) { _ = try await write.value }
}
