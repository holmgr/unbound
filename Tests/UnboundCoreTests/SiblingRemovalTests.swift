import CryptoKit
import Foundation
import Testing

@testable import UnboundCore

/// Rehearse the proposed sibling layout with existing cleanup and injected keys.
/// This cannot verify production Keychain queries or a new store format.
@Test(.libraryFixture, arguments: [false, true]) @MainActor
func siblingRemovalLeavesTheOtherBuildAndOrdinaryDataIntact(removeNew: Bool) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let old = space.root.appending(component: "Unbound")
    let fresh = space.root.appending(component: "UnboundLibrary.noindex")
    let target = removeNew ? fresh : old
    let sibling = removeNew ? old : fresh
    let otherSecret = SymmetricKey(size: .bits256)
    let otherKey = RemovalKey(key: otherSecret)
    let missing = RemovalKey(failDeletion: true)
    let sentinel = Data(UUID().uuidString.utf8)
    for root in [old, fresh] {
        let ordinary = root.appending(component: "Ordinary.noindex")
        try FileManager.default.createDirectory(at: ordinary, withIntermediateDirectories: true)
        try sentinel.write(to: ordinary.appending(component: "fixture"))
    }
    let other = LibraryStore(root: sibling, scope: .protected)
    try await other.validateKey(otherSecret)
    let catalog = sibling.appending(path: "Protected.noindex/catalog.sqlite")
    let before = try Data(contentsOf: catalog)
    #expect(!before.isEmpty)
    let store = LibraryStore(root: target, scope: .protected)
    try await store.validateKey(SymmetricKey(size: .bits256))
    let reader = WindowSession.privateWindow(store: store, visible: { true }, make: { missing })
    defer { reader.close() }
    await #expect(throws: PrivateRemovalFailure.incomplete) {
        try await reader.removePrivateLibrary(confirmed: true)
    }
    #expect(await missing.events == [.confirm, .delete])
    await missing.permitDeletion()
    for _ in 0..<2 {
        let reopened = LibraryStore(root: target, scope: .protected)
        try await reopened.resumePrivateRemoval(using: missing)
        #expect(try await reopened.privateRemovalFinished())
        let peer = LibraryStore(root: sibling, scope: .protected)
        try await peer.resumePrivateRemoval(using: otherKey)
        #expect(try Data(contentsOf: catalog) == before)
        try await peer.validateKey(otherSecret)
        #expect(await otherKey.events.isEmpty)
        for root in [old, fresh] {
            #expect(try Data(contentsOf: root.appending(path: "Ordinary.noindex/fixture")) == sentinel)
        }
    }
    #expect(await missing.events == [.confirm, .delete, .delete])
}

/// Replay a backup of an interrupted retirement after re-enrollment. The filesystem
/// has rolled back, but the injected Keychain has not. No live catalog survives.
@Test(.libraryFixture) @MainActor
func restoredRetirementCannotDeleteAReplacementEnrollment() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let root = space.root.appending(component: "UnboundLibrary.noindex")
    let marker = root.appending(component: "RemovingProtected.noindex")
    let backup = space.root.appending(component: "Backup")
    let original = SymmetricKey(size: .bits256)
    let retired = RemovalKey(key: original, failDeletion: true)
    let store = LibraryStore(root: root, scope: .protected)
    try await store.validateKey(original)
    let enrollment = UUID()
    try Data(enrollment.uuidString.utf8).write(
        to: root.appending(path: "Protected.noindex/setup"))
    let reader = WindowSession.privateWindow(store: store, visible: { true }, make: { retired })
    defer { reader.close() }
    await #expect(throws: PrivateRemovalFailure.incomplete) {
        try await reader.removePrivateLibrary(confirmed: true)
    }
    try FileManager.default.copyItem(at: marker, to: backup)
    await retired.permitDeletion()
    try await resumeFixture(root: root, authority: .retiring(enrollment), key: retired)
    #expect(await retired.key == nil)

    let replacement = SymmetricKey(size: .bits256)
    let current = RemovalKey(key: replacement)
    let next = UUID()
    try FileManager.default.moveItem(at: backup, to: marker)
    let receipt = marker.appending(component: "setup")
    for _ in 0..<2 {
        await #expect(throws: PrivateRemovalFailure.incomplete) {
            try await resumeFixture(root: root, authority: .retiring(next), key: current)
        }
        #expect(try Data(contentsOf: receipt) == Data(enrollment.uuidString.utf8))
        #expect(await current.events.isEmpty)
        #expect(await current.key == replacement)
    }
    try FileManager.default.removeItem(at: receipt)
    await #expect(throws: PrivateRemovalFailure.incomplete) {
        try await resumeFixture(root: root, authority: .retiring(next), key: current)
    }
    #expect(await current.events.isEmpty)
    #expect(await current.key == replacement)
}

private enum FixtureAuthority {
    case active(UUID)
    case retiring(UUID)
}

/// Model a generation selected independently of the restored directory. This is a
/// single-writer fixture. Real cleanup must check under the removal lease and use
/// an exact generation-specific Keychain query even after matching the receipt.
private func resumeFixture(root: URL, authority: FixtureAuthority, key: RemovalKey) async throws {
    let store = LibraryStore(root: root, scope: .protected)
    guard try await store.hasRetiredPrivateLibrary() else { return }
    let receipt = root.appending(path: "RemovingProtected.noindex/setup")
    guard case .retiring(let enrollment) = authority,
        (try? Data(contentsOf: receipt)) == Data(enrollment.uuidString.utf8)
    else {
        throw PrivateRemovalFailure.incomplete
    }
    try await store.resumePrivateRemoval(using: key)
}

@Test(.libraryFixture)
func interruptedKeyOnlyRetirementRequiresAnIndependentDecision() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let marker = space.root.appending(component: "RemovingProtected.noindex")
    let enrollment = UUID()
    let secret = SymmetricKey(size: .bits256)
    let key = RemovalKey(key: secret, failDeletion: true)
    try FileManager.default.createDirectory(at: marker, withIntermediateDirectories: false)
    try Data(enrollment.uuidString.utf8).write(to: marker.appending(component: "setup"))
    // Restoring a prepared directory alone must not trigger a deletion attempt.
    await #expect(throws: PrivateRemovalFailure.incomplete) {
        try await resumeFixture(root: space.root, authority: .active(enrollment), key: key)
    }
    #expect(await key.events.isEmpty)
    #expect(await key.key == secret)
    // Interrupt after the independent decision, before successful key deletion.
    await #expect(throws: PrivateRemovalFailure.incomplete) {
        try await resumeFixture(root: space.root, authority: .retiring(enrollment), key: key)
    }
    await key.permitDeletion()
    for _ in 0..<2 {
        try await resumeFixture(root: space.root, authority: .retiring(enrollment), key: key)
    }
    #expect(await key.events == [.delete, .delete])
    #expect(await key.key == nil)
    #expect(!FileManager.default.fileExists(atPath: marker.path))
}
