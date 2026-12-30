import AppKit
import PDFKit
import SwiftUI
import Testing
import UnboundCore
import UnboundFixtures

@testable import UnboundRendering

@MainActor @Observable private final class CanvasLayout {
    var covered = false
    var width: CGFloat = 480
}

private struct ResizableCanvas: View {
    let canvas: ReaderCanvas
    let layout: CanvasLayout

    var body: some View {
        canvas.disabled(layout.covered).frame(width: layout.width, height: 420)
    }
}

@MainActor private final class PrivateCanvas {
    let clock = FixtureWindowClock()
    let session = WindowSession(scope: .protected, authenticator: SceneOwner())
    let protection: WindowProtection
    let display: ReadingPresentation
    let request: OpenPDF

    init(_ mode: ReadingMode) async throws {
        let candidate = WindowProtection(session: session, clock: clock, visible: { true }, cover: {})
        protection = try #require(candidate)
        display = ReadingPresentation(session: session)
        request = OpenPDF(data: ReferenceManual.pdf(.original, sentinel: UUID()), mode: mode)
        try await reopen()
    }

    func reopen() async throws {
        await protection.unlock()?.value
        try await session.open(request)
        try await display.presentCurrent()
    }

    var canvas: ReaderCanvas {
        ReaderCanvas(
            display: display, dimOriginal: false, wantsFocus: false,
            onOriginal: { _ in Issue.record("Unexpected warning action") },
            onFailure: { Issue.record("Unexpected render failure") })
    }

    func mount(in host: ShieldedHost) async throws -> NSView {
        switch request.mode {
        case .reader:
            try await host.settle { host.child(NativeReader.self)?.text.string.isEmpty == false }
            return try #require(host.child(NativeReader.self))
        case .original:
            try await host.settle { host.child(PDFView.self)?.document != nil }
            return try #require(host.child(OriginalReader.self))
        case nil: throw ReadingError.empty
        }
    }
}

@Test(.hostedScene, arguments: [ReadingMode.reader, .original]) @MainActor
func privateCanvasRefusesToMountAnExpiredPageWithoutChangingTheLockState(mode: ReadingMode) async throws {
    let book = try await PrivateCanvas(mode)
    defer { book.session.close() }
    book.clock.advance(.seconds(299), deliver: false)
    let first = ShieldedHost(dark: false) { book.canvas }
    defer { first.window.close() }
    _ = try await book.mount(in: first)
    book.clock.advance(.seconds(1), deliver: false)
    let late = ShieldedHost(dark: true) { book.canvas }
    defer { late.window.close() }
    late.view.layoutSubtreeIfNeeded()
    late.view.displayIfNeeded()
    #expect(late.child(NativeReader.self) == nil && late.child(OriginalReader.self) == nil)
    #expect(book.protection.state == .unlocked)
    book.protection.lock()
    try await book.reopen()
    _ = try await book.mount(in: late)
}

@Test(.hostedScene, arguments: [ReadingMode.reader, .original]) @MainActor
func privateCanvasClearsAnExpiredNativeViewBeforeUncoveringIt(mode: ReadingMode) async throws {
    let book = try await PrivateCanvas(mode)
    let layout = CanvasLayout()
    let host = ShieldedHost(dark: false) { ResizableCanvas(canvas: book.canvas, layout: layout) }
    defer {
        book.session.close()
        host.window.close()
    }
    let view = try await book.mount(in: host)
    func hasContent() -> Bool {
        if let text = view as? NativeReader { return !text.text.string.isEmpty }
        return (view as? OriginalReader)?.pdf.document != nil
    }
    layout.covered = true
    try await host.settle { view.isHidden }
    book.clock.advance(.seconds(299), deliver: false)
    layout.covered = false
    try await host.settle { !view.isHidden && hasContent() }
    layout.covered = true
    try await host.settle { view.isHidden }
    try #require(hasContent())

    book.clock.advance(.seconds(1), deliver: false)
    layout.covered = false
    try await host.settle { !view.isHidden || !hasContent() }
    #expect(view.isHidden && !hasContent())
    #expect(book.protection.state == .unlocked)
    book.protection.lock()
    try await book.reopen()
    let fresh = try await book.mount(in: host)
    #expect(!fresh.isHiddenOrHasHiddenAncestor)
}

@Test(.hostedScene, arguments: [ReadingMode.reader, .original]) @MainActor
func privateCanvasChecksTheDeadlineAgainWhenADeferredLayoutRuns(mode: ReadingMode) async throws {
    let book = try await PrivateCanvas(mode)
    let layout = CanvasLayout()
    let host = ShieldedHost(dark: true) { ResizableCanvas(canvas: book.canvas, layout: layout) }
    defer {
        book.session.close()
        host.window.close()
    }
    let view = try await book.mount(in: host)
    book.clock.advance(.seconds(299), deliver: false)
    layout.width = 0
    try await host.settle { view.bounds.isEmpty }
    layout.covered = true
    try await host.settle { view.isHidden }
    layout.covered = false
    try await host.settle { !view.isHidden }
    let text = view as? NativeReader
    let original = view as? OriginalReader
    try #require(text?.whenSized != nil || original?.whenSized != nil)
    book.clock.advance(.seconds(1), deliver: false)
    view.setFrameSize(NSSize(width: 480, height: 420))
    view.layoutSubtreeIfNeeded()
    #expect(view.isHidden && book.protection.state == .unlocked)
    if let text {
        #expect(text.text.string.isEmpty && text.text.selectedRange().length == 0)
        #expect(text.whenSized == nil && text.onPosition == nil && text.onSelection == nil)
        #expect(text.onOriginal == nil && text.onViewportChange == nil)
    }
    if let original {
        #expect(original.pdf.isHidden && original.pdf.document == nil && original.pdf.currentSelection == nil)
        #expect(original.whenSized == nil && original.onPosition == nil && original.onSelection == nil)
    }
}

@Test(.hostedScene, arguments: [ReadingMode.reader, .original]) @MainActor
func privateCanvasIgnoresNativeCallbacksAfterReopeningTheSameRevision(mode: ReadingMode) async throws {
    let book = try await PrivateCanvas(mode)
    let host = ShieldedHost(dark: false) { book.canvas }
    defer {
        book.session.close()
        host.window.close()
    }
    let old = try await book.mount(in: host)
    let text = old as? NativeReader
    let original = old as? OriginalReader
    let report = try #require(text?.onPosition ?? original?.onPosition)
    let select = try #require(text?.onSelection ?? original?.onSelection)
    let link = text?.onOriginal
    if mode == .reader { try #require(link != nil) }
    let other = try #require(try await book.session.find("the two readings"))

    book.protection.lock()
    try await book.reopen()
    let fresh = try await book.mount(in: host)
    let position = try #require(book.display.reading?.anchor)
    try #require(position != other.position)
    report(other.position)
    select(other.position)
    link?(2)
    await book.display.waitForOriginalPosition()
    #expect(book.display.reading?.anchor == position && !fresh.isHiddenOrHasHiddenAncestor)
    #expect(try book.session.perform(.read).anchor == position)
}
