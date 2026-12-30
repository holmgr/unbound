import AppKit
import SwiftUI
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@testable import UnboundViews

private enum LinkedButtonChange: CaseIterable {
    case selection, passage, cancel, renewAccess, later, keep

    var button: String {
        switch self {
        case .passage: "change.beginning"
        case .later: "link.update.later"
        case .keep: "link.update.keep"
        default: "change.match.1"
        }
    }
}

@Test(.hostedScene, arguments: [Protection.ordinary, .protected], LinkedButtonChange.allCases)
@MainActor private func retainedLinkUpdateButtonsCannotAnswerAnotherQuestion(
    scope: Protection, change: LinkedButtonChange
) async throws {
    let server = try await LocalPublisher.start([
        .init(200, headers: ["ETag": "\"a\""], body: ReferenceManual.pdf(.original)),
        .init(200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(.duplicated)),
    ])
    defer { server.stop() }
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = LibraryStore(root: root, scope: scope)
    let session = WindowSession(scope: scope, authenticator: SceneOwner())
    if scope == .protected { try await session.unlock() }
    let reader = ReaderWindow(session: session, client: LinkedLibrary(store: store, route: server.route))
    let host = ShieldedHost(dark: scope == .protected, width: 900) { LinkUpdateBar(reader: reader) }
    defer {
        reader.close()
        host.window.close()
    }
    let draft = try #require(reader.enterLink("https://manuals.example.com/current"))
    try draft.choose(.manualOnly)
    try await #require(reader.submitLink(draft)).value
    try await reader.display.go(to: 1)
    try #require(await reader.finishWrites())
    try await host.settle { reader.link.status == .ready }
    try await #require(reader.link.check()).value
    let original = try #require(reader.display.reading)
    let focus = try #require(reader.display.focus)
    let target = SourcePosition(page: 2, offset: original.anchor.offset)
    let question = PassageMatch.ambiguous([original.anchor, target])
    let offer = try #require(reader.versions.update)
    if change == .keep { try await #require(reader.versions.later(offer)).value }
    func ask() async throws {
        let current = try #require(reader.versions.update)
        try await #require(reader.acceptUpdate(current)).value
    }
    try await ask()
    try await host.settle { host.windowButton(change.button)?.isAccessibilityEnabled?() == true }
    try #require(reader.versions.match == question && !host.window.isVisible)
    let retained = try #require(host.windowButton(change.button))
    switch change {
    case .cancel:
        // SwiftUI can coalesce the submission and cancellation into one redraw.
        let pending = try #require(reader.acceptUpdate(offer, resolution: .match(target)))
        reader.cancelOpen()
        await pending.value
    case .renewAccess:
        if scope == .protected {
            session.lock()
            _ = retained.accessibilityPerformPress?()
            try #require(session.isLocked && !reader.isOpening)
            try await session.unlock()
            try await #require(reader.restoreWindow(session.id)).value
            try await #require(reader.link.inspect()).value
            try await ask()
        } else {
            try await #require(reader.link.inspect()).value
        }
    case .passage:
        try await reader.display.follow(SourcePosition(page: 0, offset: 0), from: focus)
        try await ask()
    case .selection, .later, .keep:
        _ = try reader.display.selectInReader(original.anchor, from: focus)
        try #require(reader.versions.match == nil)
        try await ask()
    }
    let expected: PassageMatch = change == .passage ? .missing(section: nil) : question
    try await host.settle { host.windowButton(change.button)?.isAccessibilityEnabled?() == true }
    try #require(reader.versions.match == expected && reader.versions.update?.id == offer.id)
    _ = retained.accessibilityPerformPress?()
    let started = reader.isOpening || reader.versions.isDeferring
    try await host.settle { !reader.isOpening && !reader.versions.isDeferring }
    try #require(
        !started && reader.versions.match == expected && reader.display.reading?.revision == original.revision
    )

    try #require(host.press(change.button))
    if change == .later || change == .keep {
        try await host.settle { !reader.versions.isDeferring }
        #expect(reader.versions.match == nil && reader.versions.update?.isDeferred == true)
        #expect(reader.display.reading?.revision == original.revision)
    } else {
        try await host.settle { !reader.isOpening && reader.display.reading?.revision == offer.id }
        #expect(reader.display.reading?.anchor.page == (change == .passage ? 0 : 2))
    }
    #expect(server.activity.received == 2 && !host.window.isVisible)
}
