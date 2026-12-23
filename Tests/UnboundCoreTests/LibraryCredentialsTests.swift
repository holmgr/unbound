import CryptoKit
import Foundation
import Testing

@testable import UnboundCore

@Test(.libraryFixture)
func aLostKeyCannotBeReplacedWhenTheDirectoryContainsAnyState() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let protected = ManagedFiles(root: space.root, scope: .protected)
    try protected.prepare()
    try await store.enrollIfEmpty {
        #expect(throws: StorageFailure.conflict) { try DirectoryLease(protected, exclusive: false) }
    }
    for name in ["catalog.sqlite-wal", UUID().uuidString + ".partial", ".unrecognized"] {
        let path = protected.directory.appending(component: name)
        try Data().write(to: path)
        await #expect(throws: ReadingError.authenticationFailed) {
            try await store.enrollIfEmpty { Issue.record("Replaced a lost key") }
        }
        try FileManager.default.removeItem(at: path)
    }
    let key = SymmetricKey(size: .bits256)
    try await store.validateKey(key)
    await #expect(throws: ReadingError.authenticationFailed) {
        try await store.enrollIfEmpty { Issue.record("Replaced a lost key") }
    }
    let relaunched = LibraryStore(root: space.root, scope: .protected)
    await #expect(throws: StorageFailure.corrupt) {
        try await relaunched.validateKey(SymmetricKey(size: .bits256))
    }
    try await relaunched.validateKey(key)
}

@Test(.libraryFixture)
func keySetupRequiresAnExclusiveEmptyProtectedDirectoryAndAFullKey() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let ordinary = LibraryStore(root: space.root, scope: .ordinary)
    let store = LibraryStore(root: space.root, scope: .protected)
    await #expect(throws: ReadingError.restricted) {
        try await ordinary.enrollIfEmpty { Issue.record("Unexpected enrollment") }
    }
    await #expect(throws: ReadingError.restricted) {
        try await ordinary.validateKey(SymmetricKey(size: .bits256))
    }
    await #expect(throws: ReadingError.authenticationFailed) {
        try await store.validateKey(SymmetricKey(size: .bits128))
    }
    let writer = try DirectoryLease(ManagedFiles(root: space.root, scope: .protected), exclusive: false)
    defer { withExtendedLifetime(writer) {} }
    await #expect(throws: StorageFailure.conflict) {
        try await store.enrollIfEmpty { Issue.record("Unexpected enrollment") }
    }
    #expect(space.files.isEmpty)
}
