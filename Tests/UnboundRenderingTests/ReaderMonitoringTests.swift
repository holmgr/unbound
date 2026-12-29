import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore
@testable import UnboundRendering

private enum Interruption: CaseIterable, Sendable { case none, page, original, failedOpen }

/// Interrupts the first page's neighbor preparation, which follows a committed open.
@MainActor
private func interruptPreparation(
    of reader: ReaderWindow, with action: Interruption, start: () throws -> Task<Void, Never>
) async throws {
    let gate = ExtractionGate()
    defer { gate.release() }
    let display = reader.display
    gate.closeOnNextSlice(of: display)
    let opening = try start()
    let end = ContinuousClock.now.advanced(by: .seconds(10))
    while display.slice == nil {
        try #require(ContinuousClock.now < end)
        try await Task.sleep(for: .milliseconds(1))
    }
    try #require(display.isExpanding && !reader.isOpening)
    var navigation: Task<Void, any Error>?
    switch action {
    case .none: break
    case .page: navigation = Task { try await display.go(to: 5) }
    case .original: navigation = Task { try await display.setMode(.original) }
    case .failedOpen:
        let missing = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString + ".pdf")
        navigation = Task { await reader.openFile(missing).value }
    }
    for _ in 0..<20 { await Task.yield() }
    gate.release()
    await opening.value
    try await navigation?.value
    #expect((reader.problem != nil) == (action == .failedOpen))
    #expect(display.reading?.anchor.page == (action == .page ? 5 : 0))
}

@Test(.readerFixture, arguments: Interruption.allCases) @MainActor
private func openedFileIsMonitoredWhenPreparationIsInterrupted(action: Interruption) async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appending(component: "Guide.pdf")
    try ScaleManual.text().write(to: file)
    let reader = ReaderWindow(session: WindowSession(scope: .ordinary))
    defer { reader.close() }
    try await interruptPreparation(of: reader, with: action) { reader.openFile(file) }
    #expect(reader.changes.isMonitoring)
}

@Test(.readerFixture, arguments: Interruption.allCases) @MainActor
private func openedLinkIsInspectedWhenPreparationIsInterrupted(action: Interruption) async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let server = try await ReaderFixture.publisher([
        .init(200, headers: ["ETag": "\"a\""], body: ScaleManual.text())
    ])
    defer { server.stop() }
    let store = LibraryStore(root: root, scope: .ordinary)
    let reader = ReaderWindow(
        session: WindowSession(scope: .ordinary), client: LinkedLibrary(store: store, route: server.route))
    defer { reader.close() }
    try await interruptPreparation(of: reader, with: action) {
        let draft = try #require(reader.enterLink("https://manuals.example.com/current"))
        try draft.choose(.manualOnly)
        return try #require(reader.submitLink(draft))
    }
    #expect(reader.link.status != .inactive)
    await reader.link.inspect()?.value
    #expect(reader.link.status == .ready && reader.link.canCheck)
    #expect(await reader.finishWrites())
}
