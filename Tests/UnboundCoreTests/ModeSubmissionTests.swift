import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

private enum PendingRange: CaseIterable {
    case omittedHeader, focusedText, backgroundText
}

@MainActor private struct RememberedOriginal {
    let owner = WindowSession(scope: .ordinary)
    let display: ReadingPresentation
    let files = LocalFiles()
    let store: LibraryStore
    let initial: ReadingSnapshot
    let text: SourcePosition

    init(in space: ScratchSpace) async throws {
        let file = space.root.appending(component: "Gauge.pdf")
        try ReferenceManual.pdf(.original).write(to: file)
        store = LibraryStore(root: space.root.appending(component: "library"), scope: .ordinary)
        display = ReadingPresentation(session: owner)
        try await owner.openFile(file, using: files)
        try await display.presentCurrent()
        try await display.go(to: 2, mode: .original)
        initial = try owner.perform(.read)
        text = try #require(try await owner.find("station log")).position
        try #require(text.page == 3 && text.offset > 0)
        try await owner.rememberLocal(in: store, using: files)
        try display.progress.begin(in: store)
    }

    func select(_ range: PendingRange) throws {
        // The running header and the text are on the same adjacent page.
        // Only the text has a matching Reader range.
        let header = SourcePosition(page: 3, offset: 0)
        display.isFocused = { range == .focusedText }
        try display.selectInOriginal(range == .omittedHeader ? header : text, from: #require(display.focus)) {
            selected in
            #expect(range != .omittedHeader && selected.position == text)
        }
        try #require(display.hasPendingOriginalPosition)
    }

    func reopen(restoring: Bool) async throws -> ReadingSnapshot {
        let session = WindowSession(scope: .ordinary, id: restoring ? owner.id : UUID())
        defer { session.close() }
        let cold = LibraryStore(root: store.root, scope: .ordinary)
        return try await session.reopenLocal(initial.document, from: cold, using: files, restoring: restoring)
    }
}

@Test(.libraryFixture, arguments: PendingRange.allCases, [false, true]) @MainActor
private func returningToReaderKeepsTheSelectionAndModeSwitchFocusIndependent(
    _ range: PendingRange, switchFocused: Bool
) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let file = try await RememberedOriginal(in: space)
    defer { file.owner.close() }
    let display = file.display
    let initial = file.initial
    let before = try await file.store.localFile(initial.document, permit: file.owner.permit())
    let preferred = try #require(before.history.focused[initial.revision])

    try file.select(range)
    display.isFocused = { switchFocused }
    SourcePDF.workQueue.suspend()
    let transfer = Task {
        defer { SourcePDF.workQueue.resume() }
        try #require(display.hasPendingOriginalPosition && display.reading?.mode == .original)
        display.isFocused = { !switchFocused }
    }
    try await display.setMode(.reader)
    try await transfer.value
    let destination = range == .omittedHeader ? initial.anchor : file.text
    try #require(display.reading?.mode == .reader && display.reading?.anchor == destination)
    try #require(await display.progress.flush() == .saved)

    let restored = try await file.reopen(restoring: true)
    let fresh = try await file.reopen(restoring: false)
    #expect(restored.anchor == destination && restored.mode == .reader)
    #expect(fresh.anchor == (range == .focusedText ? file.text : initial.anchor))
    let changesPreference = switchFocused && range != .backgroundText
    #expect(fresh.mode == (changesPreference ? .reader : .original))
    if range != .focusedText {
        let saved = try await file.store.localFile(initial.document, permit: file.owner.permit())
        #expect(saved.history.focused[initial.revision]?.order == preferred.order)
    }
}

@Test(.libraryFixture, arguments: PendingRange.allCases, [false, true]) @MainActor
private func aDelayedReaderSwitchYieldsToANewerPeerPreferenceAtItsDestination(
    _ range: PendingRange, savePeerFirst: Bool
) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let file = try await RememberedOriginal(in: space)
    defer { file.owner.close() }
    let display = file.display
    let initial = file.initial
    let peer = WindowSession(scope: .ordinary)
    defer { peer.close() }
    try await peer.reopenLocal(initial.document, from: file.store, using: file.files)
    if range != .omittedHeader {
        try await peer.showPage(file.text.page, at: file.text)
        try await file.store.save(peer.captureProgress(.focusedNavigation))
    }
    let destination = range == .omittedHeader ? initial.anchor : file.text
    try #require(try peer.perform(.read).anchor == destination)
    var style = initial.style
    style.pointSize = 25

    try file.select(range)
    display.isFocused = { true }
    SourcePDF.workQueue.suspend()
    let transfer = Task { () throws -> ProgressEdit? in
        defer { SourcePDF.workQueue.resume() }
        try #require(display.hasPendingOriginalPosition && display.reading?.mode == .original)
        display.isFocused = { false }
        defer { display.isFocused = { true } }
        try peer.perform(.style(style))
        let edit = try peer.captureProgress(.focusedPreferences)
        if !savePeerFirst { return edit }
        try await file.store.save(edit)
        return nil
    }
    try await display.setMode(.reader)
    let pending = try await transfer.value
    try #require(await display.progress.flush() == .saved)
    if let pending { try await file.store.save(pending) }

    let restored = try await file.reopen(restoring: true)
    let fresh = try await file.reopen(restoring: false)
    #expect(restored.anchor == destination && restored.mode == .reader && restored.style == initial.style)
    #expect(fresh.anchor == destination && fresh.mode == .original && fresh.style == style)
}
