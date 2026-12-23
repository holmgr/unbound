import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@MainActor private func untilFileEvent(_ ready: () -> Bool) async throws {
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    while !ready() {
        guard ContinuousClock.now < deadline else { throw CocoaError(.fileReadUnknown) }
        try await Task.sleep(for: .milliseconds(15))
    }
}

private func moveCoordinatedFile(_ source: URL, to destination: URL) throws {
    let coordinator = NSFileCoordinator()
    var failure: NSError?
    var result: Result<Void, Error>?
    coordinator.coordinate(
        writingItemAt: source, options: .forMoving, writingItemAt: destination, options: .forReplacing,
        error: &failure
    ) { one, two in
        result = Result {
            // The SwiftPM fixture writer is unsandboxed. It needs no new grant.
            // Notify the actual presenters inside the coordinated write.
            try FileManager.default.moveItem(at: one, to: two)
            coordinator.item(at: one, didMoveTo: two)
        }
    }
    if let failure { throw failure }
    try #require(result).get()
}

private func removeCoordinatedFile(_ file: URL) throws {
    var failure: NSError?
    var result: Result<Void, Error>?
    NSFileCoordinator().coordinate(writingItemAt: file, options: .forDeleting, error: &failure) { url in
        result = Result { try FileManager.default.removeItem(at: url) }
    }
    if let failure { throw failure }
    try #require(result).get()
}

@Test(.libraryFixture) @MainActor
func localMonitorReportsReplacementWhileKeepingTheOldRevisionAndBalancingTheScope() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let url = space.root.appending(component: "Guide.pdf")
    let bytes = ReferenceManual.pdf(.original)
    try bytes.write(to: url)
    let grant = CountingGrant(acquired: true)
    let files = LocalFiles(scopes: grant)
    let reader = WindowSession(scope: .ordinary)
    let opened = try await reader.openFile(url, using: files)
    var events: [LocalFileEvent] = []
    let monitor = try await reader.monitorLocal(using: files) { events.append($0) }
    #expect(monitor.isActive)
    #expect(grant.events == [true, false, true])
    try replaceFile(url, contents: ReferenceManual.pdf(.inserted))
    try await untilFileEvent { events.contains(.changed) }
    #expect(try reader.originalBytes(for: opened.revision) == bytes)
    #expect(try reader.perform(.inspect).revision == opened.revision)
    #expect(try await reader.replacement(using: files) != nil)
    reader.close()
    #expect(!monitor.isActive)
    try await untilFileEvent { grant.events == [true, false, true, true, false, false] }
    #expect(space.files.count == 1)
}

@Test(.libraryFixture) @MainActor
func localMonitorReceivesMovesAndCoordinatedDeletionWithoutEditingTheFile() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let url = space.root.appending(component: "Guide.pdf")
    let moved = space.root.appending(component: "Harbor.pdf")
    let bytes = ReferenceManual.pdf(.original)
    try bytes.write(to: url)
    let files = LocalFiles()
    let reader = WindowSession(scope: .ordinary)
    let opened = try await reader.openFile(url, using: files)
    var events: [LocalFileEvent] = []
    let monitor = try await reader.monitorLocal(using: files) { events.append($0) }
    try moveCoordinatedFile(url, to: moved)
    try await untilFileEvent { events.contains(.moved) }
    #expect(try Data(contentsOf: moved) == bytes)
    try removeCoordinatedFile(moved)
    try await untilFileEvent { events.contains(.removed) }
    #expect(try reader.originalBytes(for: opened.revision) == bytes)
    #expect(space.files.isEmpty)
    monitor.clearReading()
    monitor.clearReading()
    #expect(!monitor.isActive)
    reader.close()
}

@Test(.libraryFixture) @MainActor
func localMonitorSuppressesQueuedPrivateEventsAndStopsWhenItsOpeningIsReplaced() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let url = space.root.appending(component: "Guide.pdf")
    let bytes = ReferenceManual.pdf(.original)
    try bytes.write(to: url)
    let grant = CountingGrant(acquired: false)
    let files = LocalFiles(scopes: grant)
    let reader = WindowSession(scope: .protected, authenticator: StorageOwner())
    await #expect(throws: ReadingError.locked) { _ = try await reader.monitorLocal(using: files) { _ in } }
    try await reader.unlock()
    try await reader.openFile(url, using: files)
    var received = 0
    let monitor = try await reader.monitorLocal(using: files) { _ in received += 1 }
    try replaceFile(url, contents: bytes)
    reader.lock()
    #expect(!monitor.isActive)
    try await reader.unlock()
    try await reader.openFile(url, using: files)
    let other = try await reader.monitorLocal(using: files) { _ in received += 1 }
    #expect(other.isActive)
    try await reader.open(OpenPDF(data: bytes))
    #expect(!other.isActive)
    try replaceFile(url, contents: ReferenceManual.pdf(.inserted))
    #expect(received == 0)
    #expect(grant.events == [true, true, true, true])
    reader.close()
}

@Test(.libraryFixture) @MainActor
func localMonitorDisposalEndsAnAcquiredGrantWithoutClosingTheReader() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let url = space.root.appending(component: "Retained.pdf")
    try ReferenceManual.pdf(.original).write(to: url)
    let grant = CountingGrant(acquired: true)
    let files = LocalFiles(scopes: grant)
    let reader = WindowSession(scope: .ordinary)
    let initial = try await reader.openFile(url, using: files)
    var monitor: LocalMonitor? = try await reader.monitorLocal(using: files) { _ in
        Issue.record("Disposed monitor delivered an event")
    }
    weak let released = monitor
    monitor = nil
    try await untilFileEvent { released == nil && grant.events == [true, false, true, false] }
    try replaceFile(url, contents: ReferenceManual.pdf(.inserted))
    #expect(try reader.perform(.read).revision == initial.revision)
    #expect(!reader.isClosed)
    reader.close()
}

@Test(.libraryFixture) @MainActor
func localMonitorDetectsAReplacementBetweenReadingAndPresenterRegistration() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let url = space.root.appending(component: "Opening.pdf")
    let bytes = ReferenceManual.pdf(.original)
    try bytes.write(to: url)
    let files = LocalFiles()
    let owner = WindowSession(scope: .ordinary)
    let opened = try await owner.openFile(url, using: files)
    try replaceFile(url, contents: ReferenceManual.pdf(.inserted))
    var events: [LocalFileEvent] = []
    let monitor = try await owner.monitorLocal(using: files) { events.append($0) }
    defer { monitor.clearReading() }
    try await untilFileEvent { events.contains(.changed) }
    #expect(try await owner.replacement(using: files) != nil)
    #expect(try owner.originalBytes(for: opened.revision) == bytes)
}
