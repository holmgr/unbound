import AppKit
import SwiftUI
import Testing
import UnboundCore
import UnboundFixtures

@testable import UnboundRendering
@testable import UnboundViews

private enum FileUpdateButton: String, CaseIterable {
    case view = "change.view"
    case later = "change.later"
    case deferred = "change.deferred"
    case beginning = "change.beginning"
    case match = "change.match.1"

    @MainActor func present(in reader: ReaderWindow, file: URL, marker: UUID?) async throws {
        let revision: ReferenceManual = self == .beginning || self == .match ? .duplicated : .inserted
        try ReferenceManual.pdf(revision, sentinel: marker).write(to: file)
        try await #require(reader.changes.check()).value
        try #require(reader.changes.notice == .available)
        switch self {
        case .view, .later: break
        case .deferred: reader.changes.later()
        case .beginning, .match:
            try await #require(reader.acceptChange()).value
            guard case .choose(.ambiguous(let points)) = reader.changes.notice, points.count == 2 else {
                throw ReadingError.invalidPosition
            }
        }
    }
}

private enum FileUpdateTransition: CaseIterable {
    case replacement, privateReplacement, privateUnlock, cancellation
}

@Test(.hostedScene, arguments: FileUpdateTransition.allCases, FileUpdateButton.allCases)
@MainActor private func retainedFileUpdateButtonsCannotAnswerAnotherDecision(
    transition: FileUpdateTransition, button: FileUpdateButton
) async throws {
    let file = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString + ".pdf")
    defer { try? FileManager.default.removeItem(at: file) }
    let scope: Protection =
        transition == .privateReplacement || transition == .privateUnlock ? .protected : .ordinary
    let session = WindowSession(scope: scope, authenticator: SceneOwner())
    let reader = ReaderWindow(session: session)
    let host = ShieldedHost(dark: scope == .protected, width: 750) { FileUpdateBar(reader: reader) }
    defer {
        reader.close()
        host.window.close()
    }
    func openOriginal() async throws {
        if scope == .protected { try await session.unlock() }
        try ReferenceManual.pdf(.original).write(to: file)
        await reader.openFile(file).value
        try await reader.display.go(to: 1)
    }
    try await openOriginal()
    try await button.present(in: reader, file: file, marker: nil)
    let prior = try #require(reader.changes.offer?.id)
    let question = reader.changes.notice
    try await host.settle { host.element(button.rawValue) != nil }
    let retained = try #require(host.element(button.rawValue))
    try #require(retained.accessibilityRole?() == .button)

    switch transition {
    case .replacement, .privateReplacement:
        // Change just the first page, preserving both match coordinates.
        try await button.present(in: reader, file: file, marker: UUID())
    case .privateUnlock:
        session.lock()
        _ = retained.accessibilityPerformPress?()
        try #require(session.isLocked && reader.changes.notice == .none && !reader.isOpening)
        try await openOriginal()
        try await button.present(in: reader, file: file, marker: nil)
    case .cancellation:
        // SwiftUI can coalesce the entire opening and cancellation into
        // one update. The new buttons still belong to a fresh decision.
        let pending = try #require(reader.acceptChange())
        reader.cancelOpen()
        await pending.value
    }
    let initial = try #require(reader.display.reading?.revision)
    let latest = try #require(reader.changes.offer?.id)
    try #require((latest == prior) == (transition == .cancellation))
    try #require(reader.changes.notice == question)
    // Let SwiftUI update the accessibility tree before delivery.
    try await host.settle { host.element(button.rawValue) != nil }
    _ = retained.accessibilityPerformPress?()
    let started = reader.isOpening
    try await host.settle { !reader.isOpening }
    try #require(!started && reader.changes.notice == question)
    try #require(reader.display.reading?.revision == initial && reader.problem == nil)

    try #require(host.press(button.rawValue))
    try await host.settle { !reader.isOpening }
    if button == .later {
        #expect(reader.changes.notice == .later && reader.display.reading?.revision == initial)
    } else {
        #expect(reader.display.reading?.revision == latest)
        #expect(reader.display.reading?.anchor.page == (button == .beginning ? 0 : 2))
    }
}
