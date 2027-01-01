import CryptoKit
import Foundation
import Testing
import UnboundFixtures
import UnboundRendering

@testable import UnboundCore
@testable import UnboundViews

@MainActor private final class ClosingOwner: SessionAuthenticating {
    let key = SymmetricKey(size: .bits256)
    func authenticate() async throws -> SymmetricKey { key }
    func cancel() {}
}

@MainActor private final class ClosingFixture {
    let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let credentials = ClosingOwner()
    let reader: ReaderWindow
    let store: LibraryStore
    let root: URL
    let other: URL
    init(
        scope: Protection = .ordinary, now: @escaping @Sendable () -> Date = { Date() },
        checkpoint: @escaping @Sendable (StorageCheckpoint) -> Void = { _ in }
    ) async throws {
        root = folder.appending(component: "store")
        other = folder.appending(component: "aside")
        store = LibraryStore(root: root, scope: scope, now: now, checkpoint: checkpoint)
        reader = ReaderWindow(
            session: WindowSession(scope: scope, authenticator: credentials), store: store)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let file = folder.appending(component: "Weather.pdf")
        try ReferenceManual.pdf(.original).write(to: file)
        if scope == .protected { try await reader.session.unlock() }
        await reader.openFile(file).value
        reader.checkFocus { true }
    }
    func blockStorage() throws {
        try FileManager.default.moveItem(at: root, to: other)
        try Data([0]).write(to: root)
    }
    func restoreStorage() throws {
        guard try Data(contentsOf: root) == Data([0]) else { throw CocoaError(.fileReadCorruptFile) }
        try FileManager.default.removeItem(at: root)
        try FileManager.default.moveItem(at: other, to: root)
    }
    func remove() {
        reader.close()
        try? FileManager.default.removeItem(at: folder)
    }
    func trackingReader() -> ReaderWindows {
        let windows = ReaderWindows {
            Issue.record("Unexpected save failure")
            return false
        }
        windows.attach(reader)
        return windows
    }
    func rememberDiagram() async throws -> ReadingFocus {
        await reader.remember()?.value
        try await reader.display.go(to: 2, mode: .original)
        try #require(await reader.display.progress.flush() == .saved)
        let diagram = try #require(reader.display.focus)
        try #require(diagram.position.page == 2 && !reader.hasPendingWrites)
        return diagram
    }
    func rememberWhileMapping() async throws {
        try #require(reader.display.hasPendingOriginalPosition && !reader.hasPendingWrites)
        try #require(try await store.localItems(permit: reader.session.permit()).isEmpty)
        let registration = try #require(reader.remember())
        // Registration must not wait on the suspended PDF executor.
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while reader.isRemembering {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }
        await registration.value
        try #require(reader.rememberedDocument != nil && reader.display.hasPendingOriginalPosition)
    }
    func savedReading(restoring: Bool = false) async throws -> ReadingSnapshot {
        let session = WindowSession(scope: .ordinary, id: restoring ? reader.session.id : UUID())
        defer { session.close() }
        let store = LibraryStore(root: root, scope: .ordinary)
        let items = try await store.localItems(permit: session.permit())
        let document = try #require(items.first?.id)
        return try await session.reopenLocal(
            document, from: store, using: LocalFiles(), restoring: restoring
        )
    }
    func savedPage() async throws -> Int {
        try await savedReading().anchor.page
    }
}

// Advance a suspended extraction queue past the work already submitted.
// Let its main-actor continuation run before handing the held queue back.
@MainActor private func finishQueuedExtraction() async {
    await withCheckedContinuation { ready in
        SourcePDF.workQueue.async {
            SourcePDF.workQueue.suspend()
            DispatchQueue.main.async { ready.resume() }
        }
        SourcePDF.workQueue.resume()
    }
}

private enum DuringSwitch: CaseIterable { case turn, supersedeTurn, cancelOpen, failedWrite, lock }

@Test(arguments: DuringSwitch.allCases) @MainActor
private func switchingDocumentsDrainsTheLastOriginalTurn(_ action: DuringSwitch) async throws {
    let fixture = try await ClosingFixture(scope: action == .lock ? .protected : .ordinary)
    defer { fixture.remove() }
    let reader = fixture.reader
    let diagram = try await fixture.rememberDiagram()
    let notebook = SourcePosition(page: 3, offset: 0)
    let next = OpenPDF(data: ReferenceManual.pdf(.inserted))
    if action == .failedWrite { try fixture.blockStorage() }

    SourcePDF.workQueue.suspend()
    let turn = Task {
        defer { SourcePDF.workQueue.resume() }
        // The open yields to us at inspection. Queue the turn behind the
        // new first page, then hold its mapping while the open tries to install.
        await finishQueuedExtraction()
        reader.display.observeOriginalPage(notebook, from: diagram) { Issue.record("Page turn failed") }
        await finishQueuedExtraction()
        #expect(
            reader.display.reading?.anchor == diagram.position && reader.display.hasPendingOriginalPosition)
        if action == .lock {
            reader.session.lock()
            #expect(reader.session.isLocked && reader.display.reading == nil)
            #expect(!reader.display.hasPendingOriginalPosition)
        }
        if action == .cancelOpen { reader.session.cancelOpen() }
        if action == .supersedeTurn {
            reader.display.observeOriginalPage(SourcePosition(page: 1, offset: 0), from: diagram) {
                Issue.record("Later turn failed")
            }
        }
    }
    switch action {
    case .lock:
        await #expect(throws: ReadingError.locked) { try await reader.session.open(next) }
        await turn.value
        #expect(reader.session.installedOpening == nil)
        return
    case .turn, .supersedeTurn:
        #expect(try await reader.session.open(next).document == next.document)
    case .cancelOpen:
        await #expect(throws: ReadingError.stale) { try await reader.session.open(next) }
        #expect(await reader.finishWrites())
        #expect(reader.display.reading?.anchor == notebook)
    case .failedWrite:
        await #expect(throws: UnsavedProgress.self) { try await reader.session.open(next) }
        #expect(reader.display.reading?.anchor == notebook && reader.display.progress.status == .failed)
        try fixture.restoreStorage()
        reader.retryWrite()
        #expect(try await reader.session.open(next).document == next.document)
    }
    await turn.value
    let last = action == .supersedeTurn ? SourcePosition(page: 1, offset: 0) : notebook
    #expect(try await fixture.savedReading().anchor == last)
    #expect(try await fixture.savedReading(restoring: true).anchor == last)
}

@Test @MainActor
func interruptedNextKeepsThePendingOriginalTurn() async throws {
    try await checkNextDuringOriginalTurn(switchToReader: true, expectedPage: 2)
}

@Test @MainActor
func completedNextSupersedesThePendingOriginalTurn() async throws {
    try await checkNextDuringOriginalTurn(switchToReader: false, expectedPage: 3)
}

@MainActor private func checkNextDuringOriginalTurn(switchToReader: Bool, expectedPage: Int) async throws {
    let fixture = try await ClosingFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    let display = reader.display
    try await display.go(to: 1, mode: .original)
    await reader.remember()?.value
    try #require(reader.rememberedDocument != nil && display.progress.status == .saved)
    let second = try #require(display.focus)
    try #require(second.position.page == 1)

    // Let each already-enqueued main-actor action reach its first suspension
    // while no PDF extraction can finish.
    func runPendingInput() async {
        await withCheckedContinuation { ready in
            DispatchQueue.main.async { ready.resume() }
        }
    }

    let next: Task<Void, any Error>
    let modeChange: Task<Void, any Error>?
    do {
        SourcePDF.workQueue.suspend()
        defer { SourcePDF.workQueue.resume() }
        display.observeOriginalPage(SourcePosition(page: 2, offset: 0), from: second) {
            Issue.record("Page turn failed")
        }
        await runPendingInput()
        try #require(display.hasPendingOriginalPosition && display.visiblePage == 2)
        var request: Task<Void, any Error>?
        var started = false
        PageNavigation(display: display) { jump in
            guard case .page(let target) = jump else { return }
            #expect(target == 3)
            request = Task {
                started = true
                try await display.go(to: target)
            }
        }.turn(.next)
        next = try #require(request)
        await runPendingInput()
        try #require(started && display.hasPendingOriginalPosition)
        try #require(try reader.session.perform(.read).anchor == second.position)

        if switchToReader {
            // ReaderScene.move cancels Next before starting the mode change.
            next.cancel()
            modeChange = Task { try await display.setMode(.reader) }
            await runPendingInput()
        } else {
            modeChange = nil
        }
    }
    if let modeChange {
        await #expect(throws: CancellationError.self) { try await next.value }
        do {
            try await modeChange.value
        } catch ReadingError.stale {
            Issue.record("The cancelled jump prevented the switch to Reader")
        }
    } else {
        try await next.value
    }
    try #require(await reader.finishWrites())
    let expectedMode: ReadingMode = switchToReader ? .reader : .original
    #expect(display.reading?.mode == expectedMode)
    #expect(display.visiblePage == expectedPage)
    #expect(try reader.session.perform(.read).anchor.page == expectedPage)
    reader.close()
    let fresh = try await fixture.savedReading()
    let restored = try await fixture.savedReading(restoring: true)
    #expect(fresh.anchor.page == expectedPage)
    #expect(restored.anchor.page == expectedPage)
    #expect(fresh.mode == expectedMode && restored.mode == expectedMode)
}

@Test(arguments: [false, true], [false, true]) @MainActor
func readerClosingSavesTheLastOriginalPositionBeforeCloseOrQuit(closing: Bool, selecting: Bool) async throws {
    let fixture = try await ClosingFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    let windows = fixture.trackingReader()
    let protectedStore = LibraryStore(root: fixture.folder.appending(component: "private"), scope: .protected)
    let diagram = try await fixture.rememberDiagram()
    let text = try #require(try await reader.session.find("station log")).position
    try #require(text.page == 3 && text.offset > 0)
    let chosen = selecting ? text : SourcePosition(page: 3, offset: 0)
    try #require(!windows.needsTerminationWait(including: protectedStore))
    do {
        SourcePDF.workQueue.suspend()
        defer { SourcePDF.workQueue.resume() }
        if selecting {
            try reader.display.selectInOriginal(chosen, from: diagram) { _ in }
        } else {
            reader.display.observeOriginalPage(chosen, from: diagram) { Issue.record("Page turn failed") }
        }
        try #require(reader.display.reading?.anchor == diagram.position)
        #expect(windows.hasPendingWrites)
        // The key window goes away before its final PDFKit input can be mapped.
        reader.checkFocus { false }
        if closing { windows.close(reader) }
        #expect(!reader.session.isClosed)
        #expect(windows.needsTerminationWait(including: protectedStore))
    }
    if windows.needsTerminationWait(including: protectedStore) {
        #expect(await windows.finishForTermination(including: protectedStore))
    }
    #expect(reader.session.isClosed == closing && !windows.hasPendingWrites)
    if !closing { reader.close() }
    #expect(try await fixture.savedReading().anchor == chosen)
    #expect(try await fixture.savedReading(restoring: true).anchor == chosen)
}

@Test @MainActor
func readerClosingKeepsANewerFocusedSelectionInAnotherWindow() async throws {
    let fixture = try await ClosingFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    let diagram = try await fixture.rememberDiagram()
    let peer = ReaderWindow(session: WindowSession(scope: .ordinary), store: fixture.store)
    defer { peer.close() }
    await peer.reopenLocal(try #require(reader.rememberedDocument)).value
    let origin = try #require(peer.display.focus)
    let latest = try #require(try await peer.session.find("painted scale")).position
    try #require(origin.position == diagram.position && latest.page == diagram.position.page)
    let windows = fixture.trackingReader()
    windows.attach(peer)
    let earlier = SourcePosition(page: 3, offset: 0)
    reader.display.observeOriginalPage(earlier, from: diagram) { Issue.record("Page turn failed") }
    reader.checkFocus { false }
    windows.close(reader)
    peer.checkFocus { true }
    _ = try peer.display.selectInOriginal(latest, from: origin)
    #expect(await windows.finishWrites())
    #expect(try await fixture.savedReading().anchor == latest)
    #expect(try await fixture.savedReading(restoring: true).anchor == earlier)
}

private enum DuringGo: CaseIterable { case selectInPeer, loseFocus, gainFocus }

@Test(arguments: DuringGo.allCases) @MainActor
private func delayedGoKeepsTheOriginalFocusAndYieldsToALaterPeerSelection(_ action: DuringGo) async throws {
    let fixture = try await ClosingFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    await reader.remember()?.value
    let initial = try #require(reader.display.reading?.anchor)
    let peer = ReaderWindow(session: WindowSession(scope: .ordinary), store: fixture.store)
    defer { peer.close() }
    await peer.reopenLocal(try #require(reader.rememberedDocument)).value
    let origin = try #require(peer.display.focus)
    let text = try #require(try await peer.session.find("upward arrow")).position
    try #require(initial == origin.position && text != initial && text.page != 3)
    let windows = fixture.trackingReader()
    windows.attach(peer)

    reader.checkFocus { action != .gainFocus }
    let ticket = reader.session.navigation
    SourcePDF.workQueue.suspend()
    let jump = Task { try await reader.display.go(to: 3) }
    do {
        defer { SourcePDF.workQueue.resume() }
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while reader.session.navigation == ticket {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }
        try #require(reader.display.reading?.anchor == initial)
        reader.checkFocus { false }
        if action == .selectInPeer {
            peer.checkFocus { true }
            _ = try peer.display.selectInReader(text, from: origin)
            peer.checkFocus { false }
        }
        // Returning focus alone must not make the older jump a new navigation.
        reader.checkFocus { action != .loseFocus }
    }
    try await jump.value
    #expect(await windows.finishWrites())
    let destination = try #require(reader.display.reading?.anchor)
    #expect(destination.page == 3)
    #expect(try await fixture.savedReading(restoring: true).anchor == destination)
    let fresh = try await fixture.savedReading()
    switch action {
    case .selectInPeer:
        #expect(peer.display.reading?.anchor == text)
        #expect(fresh.anchor == text)
        // A subsequent selection in the first window has its own, newer order.
        let later = try #require(try await reader.session.find("station log")).position
        _ = try reader.display.selectInReader(later, from: #require(reader.display.focus))
        #expect(await windows.finishWrites())
        #expect(try await fixture.savedReading().anchor == later)
    case .loseFocus: #expect(fresh.anchor == destination)
    case .gainFocus: #expect(fresh.anchor == initial)
    }
}

@Test(arguments: [false, true], [false, true]) @MainActor
func readerClosingPreservesTheOrderOfTheAcceptedOriginalInput(turnFirst: Bool, mapped: Bool) async throws {
    let fixture = try await ClosingFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    let diagram = try await fixture.rememberDiagram()
    let peer = ReaderWindow(session: WindowSession(scope: .ordinary), store: fixture.store)
    defer { peer.close() }
    await peer.reopenLocal(try #require(reader.rememberedDocument)).value
    let origin = try #require(peer.display.focus)
    let middle = try #require(try await peer.session.find("painted scale")).position
    let page = SourcePosition(page: 3, offset: 0)
    let text = try #require(try await reader.session.find("station log")).position
    try #require(middle.page == origin.position.page && text.page == page.page && text.offset > 0)
    let chosen = mapped ? text : page
    let windows = fixture.trackingReader()
    windows.attach(peer)
    func turn() {
        reader.display.observeOriginalPage(page, from: diagram) { Issue.record("Page turn failed") }
    }
    func select() throws {
        // The repeated header at offset zero is absent from Reader.
        try reader.display.selectInOriginal(chosen, from: diagram) { _ in #expect(mapped) }
    }
    // Both notifications arrive before extraction can run. A different
    // reader makes a focused edit between them.
    if turnFirst { turn() } else { try select() }
    peer.checkFocus { true }
    _ = try peer.display.selectInOriginal(middle, from: origin)
    if turnFirst { try select() } else { turn() }
    reader.checkFocus { false }
    windows.close(reader)
    #expect(await windows.finishWrites())
    let last = turnFirst == mapped ? chosen : middle
    #expect(try await fixture.savedReading().anchor == last)
    #expect(try await fixture.savedReading(restoring: true).anchor == chosen)
}

@Test @MainActor
func readerClosingFollowsANewerTurnWhenAnOlderSelectionIsCancelledDuringFlush() async throws {
    let fixture = try await ClosingFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    let diagram = try await fixture.rememberDiagram()
    let text = try #require(try await reader.session.find("station log")).position
    let samePage = try #require(try await reader.session.find("painted scale")).position
    let latest = SourcePosition(page: 1, offset: 0)
    try reader.display.selectInOriginal(text, from: diagram) { _ in
        Issue.record("A cancelled selection was applied")
    }
    SourcePDF.workQueue.suspend()
    // The later input can run only after finishWrites suspends. It changes
    // focus before the last turn, then a callback from the old view arrives.
    let later = Task {
        defer { SourcePDF.workQueue.resume() }
        let current = try reader.display.selectInOriginal(samePage, from: diagram)
        reader.display.observeOriginalPage(latest, from: current) { Issue.record("Page turn failed") }
        reader.display.observeOriginalPage(text, from: diagram) { Issue.record("Stale observation") }
    }
    #expect(await reader.finishWrites())
    try await later.value
    #expect(!reader.hasPendingWrites && reader.display.reading?.anchor == latest)
    reader.close()
    #expect(try await fixture.savedReading().anchor == latest)
    #expect(try await fixture.savedReading(restoring: true).anchor == latest)
}

@Test @MainActor
func readerClosingRetriesTheLastOriginalPositionAfterASupersededSelectionAndFailedWrite() async throws {
    let fixture = try await ClosingFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    let windows = fixture.trackingReader()
    let diagram = try await fixture.rememberDiagram()
    let text = try #require(try await reader.session.find("station log")).position
    try fixture.blockStorage()
    let page = SourcePosition(page: 1, offset: 0)
    try reader.display.selectInOriginal(text, from: diagram) { _ in
        Issue.record("A superseded selection was applied")
    }
    reader.display.observeOriginalPage(page, from: diagram) { Issue.record("Page turn failed") }
    #expect(await !windows.finishWrites())
    #expect(reader.display.progress.status == .failed && reader.display.reading?.anchor == page)
    #expect(!reader.session.isClosed && windows.hasPendingWrites)
    try fixture.restoreStorage()
    reader.retryWrite()
    #expect(await windows.finishWrites())
    #expect(try await fixture.savedReading().anchor == page)
}

@Test(arguments: [false, true]) @MainActor
func readerClosingRevokesUnmappedPrivateInputBeforeCloseOrQuit(closing: Bool) async throws {
    let fixture = try await ClosingFixture(scope: .protected)
    defer { fixture.remove() }
    let reader = fixture.reader
    let windows = fixture.trackingReader()
    let diagram = try await fixture.rememberDiagram()
    let document = try #require(reader.rememberedDocument)
    let grant = try reader.session.permit()
    let text = try #require(try await reader.session.find("station log")).position
    try reader.display.selectInOriginal(text, from: diagram) { _ in
        Issue.record("A revoked selection was applied")
    }
    try #require(reader.display.hasPendingOriginalPosition)
    if closing { windows.close(reader) } else { reader.session.lock() }
    #expect(reader.session.isClosed == closing && reader.session.isLocked)
    let revoked: ReadingError = closing ? .closed : .locked
    #expect(throws: revoked) { try reader.session.validate(grant) }
    #expect(reader.display.reading == nil && !reader.display.hasPendingOriginalPosition)
    #expect(!windows.needsTerminationWait(including: fixture.store))
    let fresh = WindowSession(scope: .protected, authenticator: fixture.credentials)
    defer { fresh.close() }
    try await fresh.unlock()
    let store = LibraryStore(root: fixture.root, scope: .protected)
    let restored = try await fresh.reopenLocal(document, from: store, using: LocalFiles())
    #expect(restored.anchor == diagram.position)
}

@Test(.hostedScene, arguments: [Protection.ordinary, .protected]) @MainActor
func fileButtonWithholdsSavedConfirmationUntilOriginalInputSettles(scope: Protection) async throws {
    let fixture = try await ClosingFixture(scope: scope)
    defer { fixture.remove() }
    let reader = fixture.reader
    let display = reader.display
    let diagram = try await fixture.rememberDiagram()
    let text = try #require(try await reader.session.find("station log")).position
    try #require(text.page != diagram.position.page && text.offset > 0)
    let host = ShieldedHost(dark: scope == .protected) { FileAccessButton(reader: reader) }
    defer { host.window.close() }
    try await host.settle { host.element("file.saved") != nil }
    do {
        SourcePDF.workQueue.suspend()
        defer { SourcePDF.workQueue.resume() }
        let page = SourcePosition(page: text.page, offset: 0)
        display.observeOriginalPage(page, from: diagram) { Issue.record("Page turn failed") }
        try #require(display.hasPendingOriginalPosition && display.progress.status == .saved)
        try await host.settle { host.element("file.saving") != nil && host.element("file.saved") == nil }
        display.observeOriginalPage(diagram.position, from: diagram) { Issue.record("Return failed") }
        try await host.settle { host.element("file.saved") != nil }
        #expect(!display.hasPendingOriginalPosition && display.reading?.anchor == diagram.position)

        try display.selectInOriginal(text, from: diagram) { _ in #expect(scope == .ordinary) }
        try await host.settle { host.element("file.saving") != nil && host.element("file.saved") == nil }
        try #require(display.hasPendingOriginalPosition && display.progress.status == .saved)
        if scope == .protected {
            #expect(!reader.hasPendingWrites)
            reader.session.lock()
            #expect(reader.session.isLocked && display.reading == nil && !display.hasPendingOriginalPosition)
            try await host.settle { host.element("file.saving") == nil && host.element("file.saved") == nil }
            return
        }
    }
    try #require(await reader.finishWrites())
    try await host.settle { host.element("file.saved") != nil }
    #expect(try await fixture.savedReading().anchor == text)
}

@Test(.hostedScene) @MainActor
func fileButtonKeepsRetryAvailableWhileOriginalInputIsPending() async throws {
    let fixture = try await ClosingFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    let display = reader.display
    let diagram = try await fixture.rememberDiagram()
    let page = SourcePosition(page: 3, offset: 0)
    try fixture.blockStorage()
    var style = ReaderStyle()
    style.pointSize = 23
    try display.setStyle(style)
    try #require(await display.progress.flush() == .failed)
    try fixture.restoreStorage()
    do {
        SourcePDF.workQueue.suspend()
        defer { SourcePDF.workQueue.resume() }
        display.observeOriginalPage(page, from: diagram) { Issue.record("Page turn failed") }
        let host = ShieldedHost(dark: true) { FileAccessButton(reader: reader) }
        defer { host.window.close() }
        try await host.settle { host.element("file.retry") != nil }
        try #require(host.press("file.retry"))
        try #require(await display.progress.flush() == .saved && display.hasPendingOriginalPosition)
        try await host.settle { host.element("file.saving") != nil && host.element("file.saved") == nil }
    }
    try #require(await reader.finishWrites())
    #expect(try await fixture.savedReading().anchor == page)
}

@Test(arguments: [false, true]) @MainActor
func readerClosingDoesNotWaitForTemporaryOrCancelledOriginalInput(remembered: Bool) async throws {
    let fixture = try await ClosingFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    let windows = fixture.trackingReader()
    if remembered { await reader.remember()?.value }
    try await reader.display.go(to: 2, mode: .original)
    try #require(await reader.finishWrites())
    let diagram = try #require(reader.display.focus)
    let page = SourcePosition(page: 3, offset: 0)
    reader.display.observeOriginalPage(page, from: diagram) { Issue.record("Page turn failed") }
    try #require(reader.display.hasPendingOriginalPosition)
    if remembered {
        reader.display.observeOriginalPage(diagram.position, from: diagram) { Issue.record("Return failed") }
    }
    #expect(!windows.hasPendingWrites)
    windows.close(reader)
    #expect(reader.session.isClosed && !reader.display.hasPendingOriginalPosition)
    if remembered { #expect(try await fixture.savedReading().anchor == diagram.position) }
}

@Test(arguments: [false, true]) @MainActor
func readerClosingKeepsTheOriginalTurnAndNewStyleWithoutPromotingBackgroundInput(focused: Bool) async throws {
    let fixture = try await ClosingFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    let windows = fixture.trackingReader()
    let diagram = try await fixture.rememberDiagram()
    let page = SourcePosition(page: 3, offset: 0)
    var style = ReaderStyle()
    style.pointSize = 23
    reader.checkFocus { focused }
    do {
        SourcePDF.workQueue.suspend()
        defer { SourcePDF.workQueue.resume() }
        reader.display.observeOriginalPage(page, from: diagram) { Issue.record("Page turn failed") }
        try reader.display.setStyle(style)
        try #require(await reader.display.progress.flush() == .saved)
        try #require(reader.display.reading?.anchor == diagram.position)
        reader.checkFocus { !focused }
        windows.close(reader)
    }
    #expect(await windows.finishWrites())
    let restored = try await fixture.savedReading(restoring: true)
    #expect(restored.anchor == page)
    #expect(restored.style == style)
    let fresh = try await fixture.savedReading()
    #expect(fresh.anchor == (focused ? page : diagram.position))
    if focused { #expect(fresh.style == style) }
}

@Test(arguments: [false, true], [false, true]) @MainActor
func rememberingDuringOriginalMappingPreservesTheInputFocus(focused: Bool, selecting: Bool) async throws {
    let fixture = try await ClosingFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    let windows = fixture.trackingReader()
    try await reader.display.go(to: 2, mode: .original)
    let diagram = try #require(reader.display.focus)
    let text = try #require(try await reader.session.find("station log")).position
    let chosen = selecting ? text : SourcePosition(page: 3, offset: 0)
    var style = try #require(reader.display.reading?.style)
    do {
        SourcePDF.workQueue.suspend()
        defer { SourcePDF.workQueue.resume() }
        reader.checkFocus { focused }
        if selecting {
            try reader.display.selectInOriginal(text, from: diagram) { _ in }
            reader.checkFocus { !focused }
        } else {
            reader.display.observeOriginalPage(chosen, from: diagram) { Issue.record("Page turn failed") }
        }
        try await fixture.rememberWhileMapping()
        if selecting {
            style.pointSize = 23
            try reader.display.setStyle(style)
            try #require(await reader.display.progress.flush() == .saved)
        }
        reader.checkFocus { !focused }
        windows.close(reader)
    }
    #expect(await windows.finishWrites())
    let restored = try await fixture.savedReading(restoring: true)
    #expect(restored.anchor == chosen && restored.style == style)
    let fresh = try await fixture.savedReading()
    #expect(fresh.anchor == (focused ? chosen : diagram.position))
    if focused { #expect(fresh.style == style) }
}

@Test(.hostedScene, arguments: [ReadingMode.reader, .original], [false, true]) @MainActor
func rememberStartsAtConsentEvenWhenASelectionPrecedesItsWorker(mode: ReadingMode, returns: Bool)
    async throws
{
    let pauses = FileResumePauses()
    let fixture = try await ClosingFixture(now: pauses.now)
    defer {
        pauses.signal()
        fixture.remove()
    }
    let reader = fixture.reader
    try await reader.display.go(to: 2, mode: mode)
    let initial = try #require(reader.display.reading?.anchor)
    let text = try #require(try await reader.session.find("painted scale")).position
    try #require(initial != text && initial.page == text.page)
    func select(_ point: SourcePosition) throws {
        let focus = try #require(reader.display.focus)
        if mode == .reader {
            _ = try reader.display.selectInReader(point, from: focus)
        } else {
            _ = try reader.display.selectInOriginal(point, from: focus)
        }
        try #require(reader.display.reading?.anchor == point)
    }
    pauses.hold(1)
    let saving = try #require(reader.remember())
    // Either return to the initial passage or leave a passive scroll in this window only.
    reader.checkFocus { returns }
    try select(text)
    try await pauses.wait(for: 1)
    try #require(reader.isRemembering && reader.rememberedDocument == nil)
    if returns { try select(initial) }
    pauses.signal()
    await saving.value
    try #require(await reader.finishWrites() && reader.filePositionStatus == .saved)
    #expect(try await fixture.savedReading().anchor == initial)
    #expect(try await fixture.savedReading(restoring: true).anchor == (returns ? initial : text))
}

private enum WhileRemembering: CaseIterable {
    case passiveMove, passiveReturn, focusedStyle, backgroundStyle
}

@Test(.hostedScene, arguments: WhileRemembering.allCases, [false, true]) @MainActor
private func rememberKeepsFocusedEditsSeparateFromTheFinalWindowPosition(
    _ change: WhileRemembering, whileSaving: Bool
) async throws {
    let pauses = FileResumePauses()
    let fixture = try await ClosingFixture(now: pauses.now)
    defer {
        pauses.signal()
        fixture.remove()
    }
    let reader = fixture.reader
    let initial = try #require(reader.display.reading)
    let text = try #require(try await reader.session.find("upward arrow")).position
    let other = try #require(try await reader.session.find("station log")).position
    try #require(initial.anchor != text && text != other)
    if whileSaving { pauses.hold(1) }
    let saving = try #require(reader.remember())
    if whileSaving {
        try await pauses.wait(for: 1)
        try #require(reader.isRemembering && reader.rememberedDocument == nil)
    } else {
        await saving.value
        try #require(reader.rememberedDocument != nil)
    }
    var preferred = initial.anchor
    var style = initial.style
    switch change {
    case .passiveMove, .passiveReturn:
        let selected = try reader.display.selectInReader(text, from: #require(reader.display.focus))
        reader.checkFocus { false }
        let last = change == .passiveMove ? other : initial.anchor
        _ = try reader.display.observeReaderViewport(last, from: selected)
        try #require(reader.display.reading?.anchor == last)
        preferred = text
    case .focusedStyle, .backgroundStyle:
        let focused = change == .focusedStyle
        reader.checkFocus { focused }
        var changed = initial.style
        changed.pointSize = 25
        try reader.display.setStyle(changed)
        if focused { style = changed }
        reader.checkFocus { !focused }
    }
    let shown = try #require(reader.display.reading)
    if whileSaving {
        #expect(reader.display.progress.status == .inactive && reader.hasPendingWrites)
        pauses.signal()
    }
    await saving.value
    try #require(await reader.finishWrites() && reader.filePositionStatus == .saved)
    let restored = try await fixture.savedReading(restoring: true)
    let fresh = try await fixture.savedReading()
    #expect(restored.anchor == shown.anchor && restored.style == shown.style)
    #expect(fresh.anchor == preferred && fresh.style == style)
}

@Test(arguments: [false, true]) @MainActor
func rememberingKeepsTheFocusOfAReaderSelectionBeforeRegistrationReturns(focused: Bool) async throws {
    let fixture = try await ClosingFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    let windows = fixture.trackingReader()
    let initial = try #require(reader.display.focus)
    let text = try #require(try await reader.session.find("upward arrow")).position
    try #require(reader.display.reading?.mode == .reader && text != initial.position)
    let registration = try #require(reader.remember())
    // Let registration capture the initial passage and yield for the file bookmark.
    try await Task {
        try #require(reader.isRemembering && reader.rememberedDocument == nil)
        reader.checkFocus { focused }
        _ = try reader.display.selectInReader(text, from: initial)
        reader.checkFocus { !focused }
        windows.close(reader)
    }.value
    #expect(await windows.finishWrites())
    await registration.value
    #expect(try await fixture.savedReading().anchor == (focused ? text : initial.position))
    #expect(try await fixture.savedReading(restoring: true).anchor == text)
}

@Test(arguments: [false, true]) @MainActor
func rememberingDuringOriginalMappingKeepsASelectionMadeBeforeRegistrationReturns(focused: Bool)
    async throws
{
    let fixture = try await ClosingFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    let windows = fixture.trackingReader()
    try await reader.display.go(to: 2, mode: .original)
    let diagram = try #require(reader.display.focus)
    let text = try #require(try await reader.session.find("painted scale")).position
    let registration = try #require(reader.remember())
    // Let registration capture the diagram and yield for the file bookmark.
    try await Task {
        try #require(reader.isRemembering && reader.rememberedDocument == nil)
        reader.checkFocus { focused }
        _ = try reader.display.selectInOriginal(text, from: diagram)
        reader.checkFocus { !focused }
        windows.close(reader)
    }.value
    #expect(await windows.finishWrites())
    await registration.value
    #expect(try await fixture.savedReading().anchor == (focused ? text : diagram.position))
    #expect(try await fixture.savedReading(restoring: true).anchor == text)
}

@Test(arguments: [false, true]) @MainActor
func rememberingDuringOriginalMappingKeepsTheAcceptedInputInOrder(mapped: Bool) async throws {
    let fixture = try await ClosingFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    try await reader.display.go(to: 2, mode: .original)
    let diagram = try #require(reader.display.focus)
    let page = SourcePosition(page: 3, offset: 0)
    let text = try #require(try await reader.session.find("station log")).position
    let selected = mapped ? text : page

    // Load the same snapshot in the peer before suspending all PDF extraction.
    let peer = WindowSession(scope: .ordinary)
    defer { peer.close() }
    let source = try reader.session.perform(.read)
    var copy = OpenPDF(
        data: try reader.session.originalBytes(for: source.revision), document: source.document,
        revision: source.revision, position: diagram.position, mode: .original)
    copy.local = try reader.session.localOpening().file
    try await peer.open(copy)
    let middle = try #require(try await peer.find("painted scale")).position
    do {
        SourcePDF.workQueue.suspend()
        defer { SourcePDF.workQueue.resume() }
        reader.display.observeOriginalPage(page, from: diagram) { Issue.record("Page turn failed") }
        try await fixture.rememberWhileMapping()
        try peer.perform(.move(revision: source.revision, to: middle))
        try await fixture.store.save(peer.captureProgress(.focusedNavigation))
        // A selection of the omitted header must fall back to the earlier turn.
        try reader.display.selectInOriginal(selected, from: diagram) { _ in #expect(mapped) }
    }
    #expect(await reader.finishWrites())
    #expect(try await fixture.savedReading().anchor == (mapped ? text : middle))
    #expect(try await fixture.savedReading(restoring: true).anchor == selected)
}

@Test @MainActor
func readerClosingWaitsForOptInAndTheLastInputWithoutPromotingAnotherWindow() async throws {
    let fixture = try await ClosingFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    let windows = ReaderWindows {
        Issue.record("Unexpected save failure")
        return false
    }
    windows.attach(reader)
    #expect(!windows.hasPendingWrites)
    try await reader.display.go(to: 1)
    reader.remember()
    #expect(windows.hasPendingWrites)
    windows.close(reader)
    #expect(windows.hasPendingWrites)
    #expect(await windows.finishWrites())
    #expect(!windows.hasPendingWrites && reader.session.isClosed)
    #expect(try await fixture.savedPage() == 1)
}

@Test @MainActor
func readerClosingWaitsForAnImmediatePageTurnEvenIfQuitFollowsClose() async throws {
    let fixture = try await ClosingFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    let windows = ReaderWindows {
        Issue.record("Unexpected save failure")
        return false
    }
    windows.attach(reader)
    await reader.remember()?.value
    try await reader.display.go(to: 2)
    windows.close(reader)
    windows.close(reader)
    #expect(await windows.finishWrites())
    #expect(try await fixture.savedPage() == 2)
    #expect(reader.session.isClosed && !windows.hasPendingWrites)
}

@Test @MainActor
func readerClosingCanCancelQuitThenRetryAnUnacknowledgedEdit() async throws {
    let fixture = try await ClosingFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    let windows = ReaderWindows {
        Issue.record("No window was closed")
        return false
    }
    windows.attach(reader)
    await reader.remember()?.value
    try fixture.blockStorage()
    try await reader.display.go(to: 1)
    #expect(windows.hasPendingWrites)
    #expect(await !windows.finishWrites())
    #expect(!reader.session.isClosed && reader.display.progress.status == .failed)
    try fixture.restoreStorage()
    reader.display.progress.retry()
    #expect(await windows.finishWrites())
    #expect(try await fixture.savedPage() == 1)
    #expect(!windows.hasPendingWrites)
    #expect(!reader.session.isClosed)
}

@Test @MainActor
func readerClosingReportsFailureOnCloseAndRetriesOnlyOnRequest() async throws {
    let fixture = try await ClosingFixture()
    defer { fixture.remove() }
    var requests = 0
    let windows = ReaderWindows {
        requests += 1
        guard requests == 1 else { return false }
        do { try fixture.restoreStorage() } catch {
            Issue.record("Could not resume storage")
            return false
        }
        return true
    }
    let reader = fixture.reader
    windows.attach(reader)
    await reader.remember()?.value
    try fixture.blockStorage()
    try await reader.display.go(to: 1)
    windows.close(reader)
    #expect(await windows.finishWrites())
    #expect(requests == 1)
    #expect(try await fixture.savedPage() == 1)
    #expect(reader.session.isClosed && !windows.hasPendingWrites)
}

@Test @MainActor
func readerClosingRevokesPrivateWorkSynchronously() async throws {
    let fixture = try await ClosingFixture(scope: .protected)
    defer { fixture.remove() }
    let reader = fixture.reader
    let windows = ReaderWindows {
        Issue.record("Protected close must not prompt")
        return false
    }
    windows.attach(reader)
    await reader.remember()?.value
    let grant = try reader.session.permit()
    try await reader.display.go(to: 1)
    #expect(windows.hasPendingWrites)
    windows.close(reader)
    #expect(reader.session.isClosed && reader.session.isLocked)
    #expect(reader.display.reading == nil && reader.localItems.isEmpty)
    #expect(throws: ReadingError.closed) { try reader.session.validate(grant) }
    #expect(!windows.hasPendingWrites)
}

@Test(arguments: [false, true]) @MainActor
func readerClosingWaitsForSealedWarningsOnlyWhenQuitting(blocked: Bool) async throws {
    let fixture = try await ClosingFixture(scope: .protected)
    defer { fixture.remove() }
    let store = fixture.store
    let reader = fixture.reader
    let windows = ReaderWindows {
        Issue.record("A private lock cannot wait on confirmation.")
        return false
    }
    await reader.remember()?.value
    try #require(reader.display.progress.status == .saved)
    try #require(!windows.needsTerminationWait(including: store))
    if blocked { try fixture.blockStorage() }
    try await reader.display.go(to: 1)
    reader.session.lock()
    #expect(reader.display.reading == nil && reader.session.isLocked)
    #expect(!windows.hasPendingWrites && windows.needsTerminationWait(including: store))
    if blocked {
        #expect(await !windows.finishForTermination(including: store))
        #expect(windows.needsTerminationWait(including: store))
        try fixture.restoreStorage()
    }
    #expect(await windows.finishForTermination(including: store))
    #expect(!windows.needsTerminationWait(including: store))
    let fresh = LibraryStore(root: fixture.root, scope: .protected)
    let session = WindowSession(scope: .protected, authenticator: fixture.credentials)
    defer { session.close() }
    try await session.unlock()
    #expect(try await session.interruptions(in: fresh) != nil)
}

@Test(arguments: [false, true]) @MainActor
func readerClosingKeepsTheFailedBookmarkUntilCloseOrQuitRetries(closing: Bool) async throws {
    let fixture = try await ClosingFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    var prompts = 0
    let windows = ReaderWindows {
        prompts += 1
        guard closing && prompts == 1 else { return false }
        do { try fixture.restoreStorage() } catch {
            Issue.record("Could not resume storage")
            return false
        }
        return true
    }
    windows.attach(reader)
    await reader.remember()?.value
    let original = try #require(reader.display.reading)
    try fixture.blockStorage()
    let saving = try #require(reader.addBookmark())
    #expect(windows.hasPendingWrites)
    if closing {
        windows.close(reader)
        #expect(!reader.session.isClosed)
    } else {
        #expect(await !windows.finishWrites())
        #expect(reader.bookmarks.state == .failed(.save) && !reader.session.isClosed)
        try fixture.restoreStorage()
        try await reader.display.go(to: 1)
        reader.retryWrite()
    }
    #expect(await windows.finishWrites())
    await saving.value
    #expect(prompts == (closing ? 1 : 0))
    #expect(reader.session.isClosed == closing && !windows.hasPendingWrites)
    let fresh = WindowSession(scope: .ordinary)
    defer { fresh.close() }
    try await fresh.reopenLocal(original.document, from: fixture.store, using: LocalFiles())
    let rows = try await fresh.bookmarks(in: fixture.store)
    #expect(rows.count == 1 && rows.first?.position == original.anchor)
}

@Test @MainActor
func readerClosingRevokesAnUnsealedBookmarkBeforeItsWorkerStarts() async throws {
    let fixture = try await ClosingFixture(scope: .protected)
    defer { fixture.remove() }
    let reader = fixture.reader
    let windows = ReaderWindows {
        Issue.record("Private close must be immediate")
        return false
    }
    windows.attach(reader)
    await reader.remember()?.value
    let document = try #require(reader.rememberedDocument)
    let save = try #require(reader.addBookmark())
    #expect(windows.hasPendingWrites)
    windows.close(reader)
    #expect(reader.session.isClosed && reader.session.isLocked)
    #expect(!reader.bookmarks.hasPendingWrites && !windows.hasPendingWrites)
    await save.value
    #expect(await windows.finishForTermination(including: fixture.store))
    let fresh = WindowSession(scope: .protected, authenticator: fixture.credentials)
    defer { fresh.close() }
    try await fresh.unlock()
    #expect(try await fresh.interruptions(in: fixture.store) != nil)
    try await fresh.reopenLocal(document, from: fixture.store, using: LocalFiles())
    #expect(try await fresh.bookmarks(in: fixture.store).isEmpty)
}

@Test(arguments: [false, true]) @MainActor
func readerClosingKeepsTheConsentedPositionAcrossFailedRegistration(discard: Bool) async throws {
    let fixture = try await ClosingFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    let windows = ReaderWindows {
        Issue.record("Quit must allow cancellation")
        return false
    }
    windows.attach(reader)
    await reader.checkLibrary()
    let original = try #require(reader.display.reading)
    await reader.addBookmark()?.value
    let token = try #require(reader.bookmarks.id)
    try fixture.blockStorage()
    let saving = try #require(reader.rememberAndBookmark(from: token))
    #expect(await !windows.finishWrites())
    await saving.value
    #expect(windows.hasPendingWrites && reader.bookmarks.state == .failed(.remember))
    #expect(!reader.bookmarks.dismiss(token))
    try fixture.restoreStorage()
    try await reader.display.go(to: 1)
    if discard {
        #expect(reader.bookmarks.dismiss(token, discardFailedEdit: true))
        #expect(!windows.hasPendingWrites && reader.rememberedDocument == nil)
    } else {
        reader.retryWrite()
        #expect(await windows.finishWrites())
        #expect(reader.rememberedDocument == original.document)
        let rows = try await reader.session.bookmarks(in: fixture.store)
        #expect(rows.count == 1 && rows.first?.position == original.anchor)
    }
}

@Test @MainActor
func readerClosingWarnsWhenPrivateLockPrecedesBookmarkRegistration() async throws {
    let fixture = try await ClosingFixture(scope: .protected)
    defer { fixture.remove() }
    let reader = fixture.reader
    await reader.checkLibrary()
    await reader.addBookmark()?.value
    let token = try #require(reader.bookmarks.id)
    let saving = try #require(reader.rememberAndBookmark(from: token))
    reader.session.lock()
    #expect(reader.session.isLocked && reader.bookmarks.id == nil && !reader.hasPendingWrites)
    await saving.value
    #expect(await fixture.store.finishWarnings())
    try await reader.session.unlock()
    #expect(try await reader.session.interruptions(in: fixture.store) != nil)
    #expect(try await fixture.store.localItems(permit: reader.session.permit()).isEmpty)
}

private enum RegistrationAtQuit: CaseIterable {
    case rollback, noEdit, selection, style, failedAppend
}

@Test(.hostedScene, arguments: RegistrationAtQuit.allCases, [false, true]) @MainActor
private func readerClosingTracksTheRegistrationOutcomeBeforeItsReceiptArrives(
    _ timing: RegistrationAtQuit, closing: Bool
) async throws {
    let pauses = FileResumePauses()
    pauses.hold(1)
    let stop: StorageCheckpoint =
        timing == .rollback ? .willCommitFileRegistration : .willConfirmFileRegistration
    let fixture = try await ClosingFixture(
        scope: .protected,
        checkpoint: { step in
            if step == stop { _ = pauses.now() }
        })
    defer {
        pauses.signal()
        fixture.remove()
    }
    let store = fixture.store
    let reader = fixture.reader
    let windows = fixture.trackingReader()
    let grant = try reader.session.permit()
    try #require(try await store.localItems(permit: grant).isEmpty)
    let initial = try #require(reader.display.reading)
    let focus = try #require(reader.display.focus)
    let point = try #require(try await reader.session.find("Before you begin")).position
    try #require(point != initial.anchor && point.page == initial.anchor.page)
    let work = try #require(reader.remember())
    try await pauses.wait(for: 1)
    try #require(reader.isRemembering && reader.rememberedDocument == nil)
    switch timing {
    case .noEdit: break
    case .style:
        var style = initial.style
        style.pointSize = 29
        try reader.setStyle(style)
        try #require(reader.display.reading?.style == style)
    default:
        _ = try reader.display.selectInReader(point, from: focus)
        try #require(reader.display.reading?.anchor == point)
    }
    if closing { windows.close(reader) } else { reader.session.lock() }
    #expect(reader.session.isLocked && reader.session.isClosed == closing)
    #expect(reader.display.reading == nil && reader.display.focus == nil && !windows.hasPendingWrites)
    #expect((try? grant.check()) == nil)
    #expect(windows.needsTerminationWait(including: store) == (timing != .noEdit))
    if timing == .failedAppend { try fixture.blockStorage() }
    pauses.signal()
    if timing == .failedAppend {
        #expect(await !windows.finishForTermination(including: store))
        #expect(windows.needsTerminationWait(including: store))
        try fixture.restoreStorage()
    }
    #expect(await windows.finishForTermination(including: store))
    await work.value
    #expect(!windows.needsTerminationWait(including: store))

    let fresh = LibraryStore(root: fixture.root, scope: .protected)
    let session = WindowSession(scope: .protected, authenticator: fixture.credentials)
    defer { session.close() }
    try await session.unlock()
    let permit = try session.permit()
    let items = try await fresh.localItems(permit: permit)
    let owesNotice = timing != .rollback && timing != .noEdit
    #expect(try await fresh.recover(permit: permit).interrupted == (owesNotice ? 1 : 0))
    if owesNotice {
        let notice = try #require(try await session.interruptions(in: fresh))
        try await session.acknowledge(notice)
    }
    #expect(try await session.interruptions(in: fresh) == nil)
    if timing == .rollback {
        #expect(items.isEmpty)
    } else {
        let item = try #require(items.first)
        let saved = try await session.reopenLocal(item.id, from: fresh, using: LocalFiles())
        #expect(saved.anchor == initial.anchor && saved.style == initial.style)
    }
}
