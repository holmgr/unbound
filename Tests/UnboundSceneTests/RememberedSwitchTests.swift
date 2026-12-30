import AppKit
import PDFKit
import Testing
import UnboundFixtures
import UnboundRendering
import os

@testable import UnboundCore

/// Pause the coordinated read after the window has looked up the destination's grant.
private final class PendingReopen: NSObject, NSFilePresenter, Sendable {
    let presentedItemURL: URL?
    let presentedItemOperationQueue = OperationQueue()
    let reading = OSAllocatedUnfairLock(initialState: false)
    let resume = DispatchSemaphore(value: 0)

    init(_ url: URL) { presentedItemURL = url }

    func relinquishPresentedItem(toReader reader: @escaping @Sendable ((@Sendable () -> Void)?) -> Void) {
        reading.withLock { $0 = true }
        #expect(resume.wait(timeout: .now() + 6) == .success)
        reader(nil)
    }
}

private enum RememberedSwitch {
    case beforeInstallation, installed, cancelled, stale
}

@Test(.hostedScene) @MainActor
func originalTurnBeforeRememberedInstallationSurvivesReopening() async throws {
    try await turnDuringRememberedSwitch(.beforeInstallation)
}

@Test(.hostedScene) @MainActor
func originalTurnDuringRememberedInstallationSurvivesReopening() async throws {
    try await turnDuringRememberedSwitch(.installed)
}

@Test(.hostedScene) @MainActor
func cancellingRememberedInstallationTaskKeepsTheVisibleOriginalTurn() async throws {
    try await turnDuringRememberedSwitch(.cancelled)
}

@Test(.hostedScene) @MainActor
func staleRememberedInstallationKeepsTheVisibleOriginalTurn() async throws {
    try await turnDuringRememberedSwitch(.stale)
}

@MainActor private func turnDuringRememberedSwitch(_ outcome: RememberedSwitch) async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let first = directory.appending(component: "Gauge.pdf")
    let second = directory.appending(component: "North.pdf")
    try ReferenceManual.pdf(.original).write(to: first)
    try ReferenceManual.pdf(.inserted).write(to: second)
    let root = directory.appending(component: "store")
    let held = OSAllocatedUnfairLock(initialState: false)
    let resume = DispatchSemaphore(value: 0)
    let store = LibraryStore(
        root: root, scope: .ordinary, now: { Date() },
        checkpoint: { step in
            guard step == .committedBookmarks else { return }
            held.withLock { $0 = true }
            #expect(resume.wait(timeout: .now() + 6) == .success)
        })
    let files = LocalFiles()
    let peer = WindowSession(scope: .ordinary)
    defer { peer.close() }
    try await peer.openFile(second, using: files)
    let destination = try await peer.rememberLocal(in: store, using: files)
    let scene = OrdinaryScene(dark: false, store: store)
    defer { scene.close() }
    let reader = scene.reader
    let session = reader.session
    await reader.openFile(first).value
    try await reader.display.go(to: 2, mode: .original)
    try await #require(reader.remember()).value
    let document = try #require(reader.rememberedDocument)
    try await scene.settle { scene.child(OriginalReader.self)?.pageIndex == 2 }
    reader.checkFocus { true }
    let original = try #require(scene.child(OriginalReader.self))
    let pdf = try #require(scene.child(PDFView.self))
    let page = try #require(pdf.document?.page(at: 3))
    let target = SourcePosition(page: 3, offset: 0)

    let read = PendingReopen(second)
    NSFileCoordinator.addFilePresenter(read)
    let opening = reader.reopenLocal(destination)
    defer {
        opening.cancel()
        read.resume.signal()
        NSFileCoordinator.removeFilePresenter(read)
    }
    try await scene.settle { read.reading.withLock { $0 } }
    if outcome == .stale {
        // Renewing the grant invalidates the prepared request at resumeFile.
        let replacement = directory.appending(component: "Relinked.pdf")
        try FileManager.default.copyItem(at: second, to: replacement)
        try await peer.relinkLocal(destination, to: replacement, in: store, using: files)
    }
    // Let extraction proceed while a peer holds the store. Only resumeFile
    // remains once the open has drained the previous document's edits.
    let bookmark = Task { try await peer.addBookmark(in: store) }
    defer {
        resume.signal()
        bookmark.cancel()
    }
    try await scene.settle { held.withLock { $0 } }
    try #require(session.canEditBookmarks && reader.filePositionStatus == .saved && !reader.hasPendingWrites)
    if outcome != .beforeInstallation {
        read.resume.signal()
        try await scene.settle { !session.canEditBookmarks }
    }
    try #require(reader.isOpening && reader.rememberedDocument == document)
    try #require(original.pageIndex == 2 && reader.display.reading?.anchor.page == 2)
    try #require(!pdf.isHiddenOrHasHiddenAncestor)
    pdf.go(to: page)
    try #require(original.pageIndex == 3 && reader.display.visiblePage == 3)
    try #require(reader.display.hasPendingOriginalPosition)
    await reader.display.waitForOriginalPosition()
    // The store is still held. It cannot yet have saved the visible page.
    #expect(reader.filePositionStatus != .saved)
    if outcome == .beforeInstallation { read.resume.signal() }
    // Cancel the task before SQLite starts the queued write.
    if outcome == .cancelled { opening.cancel() }
    resume.signal()
    _ = try await bookmark.value
    await opening.value
    let expected = outcome == .beforeInstallation || outcome == .installed ? destination : document
    try #require(!reader.isOpening && session.canEditBookmarks)
    try #require(reader.rememberedDocument == expected && reader.display.reading?.document == expected)
    try #require(await reader.finishWrites())
    if expected == document {
        #expect(original.pageIndex == 3)
        #expect(reader.display.reading?.anchor == target)
    }
    session.close()
    let cold = LibraryStore(root: root, scope: .ordinary)
    let window = WindowSession(scope: .ordinary, id: session.id)
    let fresh = WindowSession(scope: .ordinary)
    defer {
        window.close()
        fresh.close()
    }
    // Saving a late turn for the first PDF must not redirect a successful switch.
    #expect(try await window.destination(in: cold) == .local(expected))
    let restored = try await window.reopenLocal(document, from: cold, using: files, restoring: true)
    let preferred = try await fresh.reopenLocal(document, from: cold, using: files)
    #expect(restored.anchor == target)
    #expect(preferred.anchor == target)
}

private enum LateInput: CaseIterable {
    case readerScroll, sameFile, newRevision, unfocused, peerNavigation, laterTurn, selection
    case close, failedWrite, lock, cancelAfterCommit
}

// Hold the store after a successful transaction but before the main actor
// can publish its result. The old surface is still on screen at this point.
@Test(arguments: LateInput.allCases) @MainActor
private func inputAfterRememberedInstallationCommits(_ action: LateInput) async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: "Gauge.pdf")
    let next = directory.appending(component: "North.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    try ReferenceManual.pdf(.inserted).write(to: next)

    let scope: Protection = action == .lock ? .protected : .ordinary
    let owner = SceneOwner()
    let root = directory.appending(component: "store")
    let armed = OSAllocatedUnfairLock(initialState: false)
    let held = OSAllocatedUnfairLock(initialState: false)
    let resume = DispatchSemaphore(value: 0)
    let store = LibraryStore(
        root: root, scope: scope, now: { Date() },
        checkpoint: { step in
            guard step == .committedFileResume, armed.withLock({ $0 }) else { return }
            held.withLock { $0 = true }
            #expect(resume.wait(timeout: .now() + 6) == .success)
        })
    let session = WindowSession(scope: scope, authenticator: owner)
    let reader = ReaderWindow(session: session, store: store)
    let peer = ReaderWindow(session: WindowSession(scope: scope, authenticator: owner), store: store)
    defer {
        peer.close()
        reader.close()
    }
    if scope == .protected {
        try await session.unlock()
        try await peer.session.unlock()
    }
    await peer.openFile(next).value
    try await #require(peer.remember()).value
    let other = try #require(peer.rememberedDocument)
    await reader.openFile(file).value
    let original = action == .laterTurn || action == .lock || action == .close || action == .selection
    if original { try await reader.display.go(to: 2, mode: .original) }
    try await #require(reader.remember()).value
    let first = try #require(reader.rememberedDocument)
    let focus = try #require(reader.display.focus)
    let line = try #require(try await session.find("upward arrow")).position
    let newer = try #require(try await session.find("station log")).position
    try #require(focus.position != line && newer != line)
    let revision = try session.perform(.read).revision
    if action == .peerNavigation || action == .newRevision { await peer.reopenLocal(first).value }
    if action == .newRevision {
        let files = LocalFiles()
        try ReferenceManual.pdf(.inserted).write(to: file)
        let offer = try #require(try await peer.session.replacement(using: files))
        try #require(
            try await peer.session.acceptReplacement(offer, using: files, resolution: .beginning)
                == .displayed(offer.id))
    }
    reader.checkFocus { action != .unfocused }
    let destination = action == .sameFile || action == .newRevision ? first : other
    armed.withLock { $0 = true }
    let opening = reader.reopenLocal(destination)
    defer {
        resume.signal()
        opening.cancel()
    }
    let deadline = ContinuousClock.now.advanced(by: .seconds(5))
    while !held.withLock({ $0 }) {
        try #require(ContinuousClock.now < deadline)
        await Task.yield()
    }
    try #require(!session.canEditBookmarks && reader.rememberedDocument == first)
    let target: SourcePosition
    if action == .selection {
        target = line
        try #require(line.page != focus.position.page)
        try reader.display.selectInOriginal(line, from: focus) { selected in
            #expect(selected.position == line)
        }
    } else if original {
        target = SourcePosition(page: 1, offset: 0)
        reader.display.observeOriginalPage(SourcePosition(page: 3, offset: 0), from: focus) {
            Issue.record("First turn failed")
        }
        reader.display.observeOriginalPage(target, from: focus) { Issue.record("Last turn failed") }
        if action == .lock {
            session.lock()
            #expect(reader.display.reading == nil && !reader.display.hasPendingOriginalPosition)
            resume.signal()
            await opening.value
            #expect(session.isLocked && reader.display.reading == nil && !reader.hasPendingWrites)
            return
        }
    } else {
        target = line
        if action == .readerScroll {
            try await reader.display.follow(line, from: focus)
        } else {
            _ = try reader.display.selectInReader(line, from: focus)
        }
    }
    if action == .peerNavigation {
        peer.checkFocus { true }
        _ = try peer.display.selectInReader(newer, from: #require(peer.display.focus))
    }
    let backup = directory.appending(component: "aside")
    if action == .failedWrite {
        try FileManager.default.moveItem(at: root, to: backup)
        try Data([0]).write(to: root)
    }
    if action == .cancelAfterCommit {
        reader.cancelOpen()
        #expect(reader.isOpening)
    }
    let closing = action == .close ? Task { await reader.finishWrites() } : nil
    resume.signal()
    await opening.value
    if let closing { #expect(await closing.value) }
    if action == .failedWrite {
        #expect(reader.problem == .progress && reader.display.progress.status == .failed)
        #expect(reader.display.reading?.anchor == target)
        try #require(try Data(contentsOf: root) == Data([0]))
        try FileManager.default.removeItem(at: root)
        try FileManager.default.moveItem(at: backup, to: root)
        reader.retryWrite()
    }
    if action == .sameFile { #expect(reader.display.reading?.anchor == target) }
    let expected = action == .failedWrite ? first : destination
    #expect(reader.rememberedDocument == expected)
    try #require(await reader.finishWrites() && !reader.hasPendingWrites)
    try #require(await peer.finishWrites())
    reader.close()
    peer.close()

    let cold = LibraryStore(root: root, scope: .ordinary)
    let restored = WindowSession(scope: .ordinary, id: session.id)
    let fresh = WindowSession(scope: .ordinary)
    defer {
        restored.close()
        fresh.close()
    }
    #expect(try await restored.destination(in: cold) == .local(expected))
    let window = try await restored.reopenLocal(first, from: cold, using: LocalFiles(), restoring: true)
    let preferred = try await fresh.reopenLocal(first, from: cold, using: LocalFiles())
    if action == .newRevision {
        #expect(window.revision != revision && window.revision == preferred.revision)
        #expect(window.anchor == preferred.anchor && window.anchor.page == 0)
        let saved = try await cold.localFile(first, permit: fresh.permit())
        #expect(saved.history.focused[revision]?.passage.position == target)
        return
    }
    #expect(window.anchor == target)
    let expectedFresh = action == .unfocused ? focus.position : action == .peerNavigation ? newer : target
    #expect(preferred.anchor == expectedFresh)
}
