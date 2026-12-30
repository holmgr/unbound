import AppKit
import PDFKit
import SwiftUI
import Testing
import UnboundCore
import UnboundFixtures

@testable import UnboundRendering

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
}

@Test(.hostedScene, arguments: [ReadingMode.reader, .original]) @MainActor
func privateCanvasRefusesToMountAnExpiredPageWithoutChangingTheLockState(mode: ReadingMode) async throws {
    let book = try await PrivateCanvas(mode)
    defer { book.session.close() }
    book.clock.advance(.seconds(299), deliver: false)
    let first = ShieldedHost(dark: false) { book.canvas }
    defer { first.window.close() }
    try await first.settle {
        switch mode {
        case .reader: first.child(NativeReader.self)?.text.string.isEmpty == false
        case .original: first.child(PDFView.self)?.document != nil
        }
    }
    book.clock.advance(.seconds(1), deliver: false)
    let late = ShieldedHost(dark: true) { book.canvas }
    defer { late.window.close() }
    late.view.layoutSubtreeIfNeeded()
    late.view.displayIfNeeded()
    #expect(late.child(NativeReader.self) == nil && late.child(OriginalReader.self) == nil)
    #expect(book.protection.state == .unlocked)
    book.protection.lock()
    try await book.reopen()
    try await late.settle {
        switch mode {
        case .reader: late.child(NativeReader.self)?.text.string.isEmpty == false
        case .original: late.child(PDFView.self)?.document != nil
        }
    }
}
