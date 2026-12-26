import CryptoKit
import Foundation
import Testing
import os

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

actor RemovalKey: OwnerChallenge {
    enum Event { case unlock, confirm, read, enroll, delete }
    var key: SymmetricKey?
    var events = [Event]()
    private var failDeletion: Bool
    var callback: @MainActor @Sendable () async throws -> Void

    init(
        key: SymmetricKey? = nil, failDeletion: Bool = false,
        callback: @escaping @MainActor @Sendable () async throws -> Void = {}
    ) {
        self.key = key
        self.failDeletion = failDeletion
        self.callback = callback
    }

    func confirmOwner() async throws { events.append(.unlock) }
    func confirmRemoval() async throws {
        events.append(.confirm)
        try await callback()
    }
    func readKey() throws -> SymmetricKey? {
        events.append(.read)
        return key
    }
    func addKey() throws {
        events.append(.enroll)
        key = SymmetricKey(size: .bits256)
    }
    func deleteKey() throws {
        events.append(.delete)
        guard !failDeletion else { throw StorageFailure.unavailable }
        key = nil
    }
    func permitDeletion() { failDeletion = false }
    func invalidate() {}
}

@Test(.libraryFixture) @MainActor
func committedPrivateRemovalFinishesBeforeAnyAccessToANewKey() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let marker = space.root.appending(component: "RemovingProtected.noindex")
    try FileManager.default.createDirectory(at: marker, withIntermediateDirectories: false)
    let protected = space.root.appending(component: "Protected.noindex")
    let ordinary = space.root.appending(component: "Ordinary.noindex")
    try FileManager.default.createDirectory(at: ordinary, withIntermediateDirectories: false)
    let original = space.root.appending(component: "Original.pdf")
    let expected = Data([13, 51, 61])
    try expected.write(to: original)
    try expected.write(to: ordinary.appending(component: "catalog.sqlite"))
    try FileManager.default.createSymbolicLink(
        at: marker.appending(component: "external"), withDestinationURL: original)
    for name in [
        "catalog.sqlite", "catalog.sqlite-wal", "catalog.sqlite-shm", ".partial", ".view", ".body", ".policy",
        ".restriction",
    ] {
        try expected.write(to: marker.appending(component: name))
    }
    let store = LibraryStore(root: space.root, scope: .protected)
    let key = RemovalKey(key: SymmetricKey(size: .bits256), failDeletion: true)
    let reader = WindowSession.privateWindow(store: store, visible: { true }, make: { key })
    defer { reader.close() }
    await #expect(throws: PrivateRemovalFailure.incomplete) {
        try await store.resumePrivateRemoval(using: key)
    }
    await #expect(throws: ReadingError.authenticationFailed) { try await reader.setUpPrivateLibrary() }
    #expect(await key.events == [.delete, .delete])
    #expect(!FileManager.default.fileExists(atPath: protected.path))
    #expect(FileManager.default.fileExists(atPath: marker.path))
    #expect(try await store.privateRemovalStatus() == .incomplete)
    await #expect(throws: PrivateRemovalFailure.incomplete) {
        _ = try await store.privateRemovalFinished()
    }
    await key.permitDeletion()
    try await reader.setUpPrivateLibrary()
    #expect(try await store.privateRemovalStatus() == .ready)
    #expect(await key.events == [.delete, .delete, .delete, .unlock, .read, .enroll, .read])
    #expect(!FileManager.default.fileExists(atPath: marker.path))
    let fresh = await key.key
    try await store.resumePrivateRemoval(using: key)
    #expect(await key.key == fresh && fresh != nil)
    #expect(try Data(contentsOf: original) == expected)
    #expect(try Data(contentsOf: ordinary.appending(component: "catalog.sqlite")) == expected)
}

@Test(.libraryFixture, arguments: [false, true])
func privateRecoveryRequiresAnUnambiguousDirectoryBeforeDeletingTheKey(symbolic: Bool) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let marker = space.root.appending(component: "RemovingProtected.noindex")
    let active = space.root.appending(component: "Protected.noindex")
    let other = space.root.appending(component: "other")
    try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
    if symbolic {
        try FileManager.default.createSymbolicLink(at: marker, withDestinationURL: other)
    } else {
        for directory in [active, marker] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        }
    }
    let secret = SymmetricKey(size: .bits256)
    let key = RemovalKey(key: secret)
    let store = LibraryStore(root: space.root, scope: .protected)
    await #expect(throws: PrivateRemovalFailure.incomplete) {
        try await store.resumePrivateRemoval(using: key)
    }
    #expect(await key.events.isEmpty)
    #expect(await key.key == secret)
    #expect(FileManager.default.fileExists(atPath: other.path))
}

@Test(.libraryFixture)
func aMalformedRemovalMarkerNeverAuthorizesDeletingTheKey() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let marker = space.root.appending(component: "RemovingProtected.noindex")
    try Data([1]).write(to: marker)
    let key = RemovalKey(key: SymmetricKey(size: .bits256))
    let store = LibraryStore(root: space.root, scope: .protected)
    await #expect(throws: PrivateRemovalFailure.incomplete) {
        try await store.resumePrivateRemoval(using: key)
    }
    #expect(await key.events.isEmpty)
    #expect(try Data(contentsOf: marker) == Data([1]))
}

@Test(.libraryFixture) @MainActor
func privateRemovalRequiresADurableParentBeforeSetupIncludingRelaunch() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let fail = OSAllocatedUnfairLock(initialState: false)
    func profile() -> LibraryStore {
        LibraryStore(
            root: space.root, scope: .protected, now: { Date() },
            beforePrivateSync: {
                if fail.withLock({ $0 }) { throw StorageFailure.unavailable }
            },
            checkpoint: { checkpoint in
                if case .deletedPrivateKey = checkpoint { fail.withLock { $0 = true } }
            })
    }
    let key = RemovalKey(key: SymmetricKey(size: .bits256))
    let store = profile()
    let owner = WindowSession.privateWindow(store: store, visible: { true }, make: { key })
    defer { owner.close() }
    try await owner.unlock()
    await #expect(throws: PrivateRemovalFailure.incomplete) {
        try await owner.removePrivateLibrary(confirmed: true)
    }
    #expect(await key.key == nil)
    #expect(
        !FileManager.default.fileExists(
            atPath: space.root.appending(component: "RemovingProtected.noindex").path))
    let fresh = profile()
    let other = WindowSession.privateWindow(store: fresh, visible: { true }, make: { key })
    defer { other.close() }
    #expect(try await store.privateRemovalStatus() == .incomplete)
    #expect(try await fresh.privateRemovalStatus() == .incomplete)
    await #expect(throws: PrivateRemovalFailure.incomplete) {
        try await fresh.resumePrivateRemoval(using: key)
    }
    for reader in [owner, other] {
        await #expect(throws: ReadingError.authenticationFailed) { try await reader.setUpPrivateLibrary() }
    }
    #expect(await key.key == nil)
    let ordinary = LibraryStore(root: space.root, scope: .ordinary)
    _ = try await ordinary.recover(permit: SessionPermit())
    fail.withLock { $0 = false }
    #expect(try await fresh.privateRemovalStatus() == .ready)
    #expect(try await fresh.privateRemovalFinished())
    await #expect(throws: ReadingError.restricted) { _ = try await ordinary.privateRemovalFinished() }
    try await other.setUpPrivateLibrary()
    #expect(await key.key != nil)
    #expect(try await !fresh.privateRemovalFinished())
}
