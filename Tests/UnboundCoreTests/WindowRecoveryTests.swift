import Foundation
import Testing

@testable import UnboundCore

@Test(.libraryFixture) @MainActor
func windowRecoveryRechecksAfterAcknowledgementAndInvalidatesTheActionOnLock() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let session = WindowSession(scope: .protected, authenticator: StorageOwner())
    let warnings = WindowRecovery(session: session, store: store)
    let dates = TestDates()
    await warnings.check()
    #expect(warnings.state == .clear && space.files.isEmpty)
    try await session.unlock()
    let item = try await store.saveTestManual(
        .original, response: dates.response("private"),
        permit: session.permit())
    try await session.openSaved(item.item.id, from: store)
    try await store.markPending(session.captureProgress(.focusedNavigation))
    let files = await store.files
    let abandoned = files.path(UUID(), staged: true)
    try Data([1]).write(to: abandoned)
    await warnings.check()
    #expect(!FileManager.default.fileExists(atPath: abandoned.path))
    guard case .interrupted(let first) = warnings.state else {
        Issue.record("Missing first recovery notice")
        return
    }
    session.lock()
    #expect(warnings.state == .clear)
    await warnings.acknowledge(first)
    try await session.unlock()
    await warnings.check()
    guard case .interrupted(let second) = warnings.state else {
        Issue.record("Missing notice after unlock")
        return
    }
    await warnings.acknowledge(first)
    #expect(warnings.state == .interrupted(second))
    try await session.openSaved(item.item.id, from: store)
    try await store.markPending(session.captureProgress(.focusedNavigation))
    await warnings.acknowledge(second)
    guard case .interrupted(let third) = warnings.state else {
        Issue.record("Missing newer recovery notice")
        return
    }
    #expect(first != second && second != third)
    await warnings.acknowledge(third)
    #expect(warnings.state == .clear)
    #expect(try await store.recover(permit: session.permit()).interrupted == 0)
}

@Test(.libraryFixture) @MainActor
func windowRecoveryDefersCleanupForActiveWritersAndRetriesAnUnavailableStore() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let owner = WindowSession(scope: .ordinary)
    let warnings = WindowRecovery(session: owner, store: store)
    let permit = try owner.permit()
    let files = await store.files
    let abandoned = files.path(UUID(), staged: true)
    let active = try await store.begin(permit: permit)
    try Data([1]).write(to: abandoned)
    await warnings.check()
    #expect(warnings.state == .clear && FileManager.default.fileExists(atPath: abandoned.path))
    try await store.append(Data([1, 2, 3]), to: active)
    await store.cancel(active)
    await warnings.check()
    #expect(!FileManager.default.fileExists(atPath: abandoned.path))
    let moved = space.root.appending(component: "Moved")
    try FileManager.default.moveItem(at: files.directory, to: moved)
    try Data([1]).write(to: files.directory)
    await warnings.check()
    #expect(warnings.state == .unavailable)
    try FileManager.default.removeItem(at: files.directory)
    try FileManager.default.moveItem(at: moved, to: files.directory)
    await warnings.check()
    #expect(warnings.state == .clear)
    owner.close()
}

@Test(.libraryFixture) @MainActor
func windowRecoveryKeepsItsMarkerOnDiskWhenTheAcknowledgementFails() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let session = WindowSession(scope: .ordinary)
    let warnings = WindowRecovery(session: session, store: store)
    let dates = TestDates()
    let item = try await store.saveTestManual(
        .original, response: dates.response("public"),
        permit: session.permit())
    try await session.openSaved(item.item.id, from: store)
    try await store.markPending(session.captureProgress(.restoreWindow))
    await warnings.check()
    guard case .interrupted(let id) = warnings.state else {
        Issue.record("Expected interruption")
        return
    }
    let files = await store.files
    let moved = space.root.appending(component: "Moved")
    try FileManager.default.moveItem(at: files.directory, to: moved)
    try Data([1]).write(to: files.directory)
    await warnings.acknowledge(id)
    #expect(warnings.state == .unavailable)
    try FileManager.default.removeItem(at: files.directory)
    try FileManager.default.moveItem(at: moved, to: files.directory)
    await warnings.check()
    guard case .interrupted(let retry) = warnings.state else {
        Issue.record("Expected retry")
        return
    }
    #expect(retry != id)
    await warnings.acknowledge(retry)
    #expect(warnings.state == .clear)
}

@Test(.libraryFixture) @MainActor
func windowsShareStartupRecoveryUntilCleanupIsRequestedAgain() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let files = await store.files
    try files.prepare()
    let stage = files.path(UUID(), staged: true)
    let windows = (0..<8).map { _ in
        WindowRecovery(session: WindowSession(scope: .ordinary), store: store)
    }

    func checkTogether() async {
        await withTaskGroup(of: Void.self) { group in
            for window in windows {
                group.addTask { await window.check() }
            }
        }
        #expect(windows.allSatisfy { $0.state == .clear })
    }

    try Data([1]).write(to: stage)
    await checkTogether()
    #expect(!FileManager.default.fileExists(atPath: stage.path))
    try Data([2]).write(to: stage)
    await checkTogether()
    #expect(FileManager.default.fileExists(atPath: stage.path))
    await store.needsCleanup()
    await checkTogether()
    #expect(!FileManager.default.fileExists(atPath: stage.path))
}
