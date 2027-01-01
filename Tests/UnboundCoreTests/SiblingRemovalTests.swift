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
