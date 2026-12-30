import AppKit
import SwiftUI
import Testing
import UnboundCore
import UnboundFixtures

@testable import UnboundRendering
@testable import UnboundViews

// Host the real toolbar without the alert presenter. A press here can ask
// the reader a question without ever presenting a system sheet.
private struct RememberToolbar: View {
    let reader: ReaderWindow

    var body: some View {
        Color.clear.frame(minWidth: 480, minHeight: 420)
            .toolbar {
                if let current = reader.display.reading {
                    ReaderToolbar(
                        reader: reader, reading: current, compact: false,
                        showingAppearance: .constant(false), jump: { _ in })
                }
            }
    }
}

@Test(.hostedScene, arguments: [Protection.ordinary, .protected], [false, true]) @MainActor
private func retainedRememberMustNotAskAboutAnotherOpening(scope: Protection, sameFile: Bool) async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = LibraryStore(root: root.appending(component: "Library"), scope: scope)
    let session = WindowSession(scope: scope, authenticator: SceneOwner())
    if scope == .protected { try await session.unlock() }
    let reader = ReaderWindow(session: session, store: store)
    defer { reader.close() }
    let first = root.appending(component: "First.pdf")
    let next = root.appending(component: "Second.pdf")
    try ReferenceManual.pdf(.original).write(to: first)
    try ReferenceManual.pdf(.inserted).write(to: next)
    await reader.openFile(first).value
    let opening = try #require(session.installedOpening)
    let host = ShieldedHost(dark: scope == .protected, width: 1200, height: 640) {
        RememberToolbar(reader: reader)
    }
    defer { host.window.close() }
    try await host.settle { host.windowButton("file.remember") != nil && reader.canRemember }
    let old = try #require(host.windowButton("file.remember"))
    await reader.openFile(sameFile ? first : next).value
    try await host.settle { reader.canRemember && session.installedOpening != opening }
    let current = try #require(host.windowButton("file.remember"))
    _ = old.accessibilityPerformPress?()
    #expect(reader.rememberPrompt == nil)
    #expect(current !== old)
    _ = current.accessibilityPerformPress?()
    let prompt = try #require(reader.rememberPrompt)
    reader.dismissRemember(prompt)
    #expect(reader.rememberPrompt == nil && !reader.isRemembering && reader.rememberedDocument == nil)
}
