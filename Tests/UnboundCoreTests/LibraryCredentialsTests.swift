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

@Test(.libraryFixture)
func pendingPrivateRemovalRefusesSetupAndCatalogRecreation() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let marker = space.root.appending(component: "RemovingProtected.noindex")
    try FileManager.default.createDirectory(at: marker, withIntermediateDirectories: false)
    let protected = ManagedFiles(root: space.root, scope: .protected)
    let grant = SessionPermit(key: SymmetricKey(size: .bits256))
    await #expect(throws: StorageFailure.conflict) {
        try await store.enrollIfEmpty { Issue.record("Enrollment entered a pending removal") }
    }
    await #expect(throws: StorageFailure.conflict) { try await store.begin(permit: grant) }
    #expect(throws: StorageFailure.conflict) {
        try CatalogDatabase.transaction(protected, .read, permit: grant) { _ in }
    }
    #expect(throws: StorageFailure.conflict) {
        try RevisionLease(protected, revision: UUID(), exclusive: false)
    }
    #expect(!FileManager.default.fileExists(atPath: protected.directory.path))
}

@Test(.libraryFixture)
func privateRemovalGateExcludesEveryProtectedWorkerButLeavesOrdinaryUsable() throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let protected = ManagedFiles(root: space.root, scope: .protected)
    let ordinary = ManagedFiles(root: space.root, scope: .ordinary)
    let grant = SessionPermit(key: SymmetricKey(size: .bits256))
    try CatalogDatabase.transaction(protected, .read, permit: grant) { _ -> Void in
        #expect(throws: StorageFailure.conflict) { try PrivateLibraryLease(protected, exclusive: true) }
    }
    do {
        let view = try RevisionLease(protected, revision: UUID(), exclusive: false)
        defer { withExtendedLifetime(view) {} }
        #expect(throws: StorageFailure.conflict) { try PrivateLibraryLease(protected, exclusive: true) }
    }
    let gate = try PrivateLibraryLease(protected, exclusive: true)
    defer { withExtendedLifetime(gate) {} }
    #expect(throws: StorageFailure.conflict) { try DirectoryLease(protected, exclusive: false) }
    #expect(throws: StorageFailure.conflict) {
        try CatalogDatabase.transaction(protected, .read, permit: grant) { _ in }
    }
    try CatalogDatabase.transaction(ordinary, .read, permit: SessionPermit()) { _ in }
}
