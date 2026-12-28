import CryptoKit
import Foundation
import Testing
import os

@testable import UnboundCore

private actor KeyAttempt: OwnerChallenge {
    func confirmRemoval() async throws { throw ReadingError.restricted }
    func deleteKey() throws { throw ReadingError.restricted }
    enum Event: Sendable { case confirm, read, add, invalidate }
    private(set) var events: [Event] = []
    private(set) var key: SymmetricKey?
    private let fail: Event?
    private let interruption: @MainActor @Sendable () async -> Void
    init(
        key: SymmetricKey? = nil, fail: Event? = nil,
        interruption: @escaping @MainActor @Sendable () async -> Void = {}
    ) {
        self.key = key
        self.fail = fail
        self.interruption = interruption
    }

    func confirmOwner() async throws {
        events.append(.confirm)
        if fail == .confirm { throw CancellationError() }
        await interruption()
    }

    func readKey() throws -> SymmetricKey? {
        events.append(.read)
        if fail == .read { throw ReadingError.authenticationFailed }
        return key
    }

    func addKey() throws {
        events.append(.add)
        if fail == .add { throw ReadingError.authenticationFailed }
        key = SymmetricKey(size: .bits256)
    }

    func invalidate() {
        if events.last != .invalidate { events.append(.invalidate) }
    }
}

@Test(.libraryFixture) @MainActor
func enrollmentIsExplicitRereadsTheStoredKeyAndRequiresANewPromptEveryTime() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    var prompts: [KeyAttempt] = []
    var currentKey: SymmetricKey?
    let device = DeviceAuthenticator(
        store: store, visible: { true },
        make: {
            let prompt = KeyAttempt(key: currentKey)
            prompts.append(prompt)
            return prompt
        })
    let owner = WindowSession(scope: .protected, authenticator: device)
    await #expect(throws: ReadingError.authenticationFailed) { try await owner.unlock() }
    #expect(owner.isLocked)
    #expect(space.files.isEmpty)
    let initial = try #require(prompts.first)
    #expect(await initial.events == [.confirm, .read, .invalidate])
    try await owner.setUpPrivateLibrary()
    #expect(prompts.count == 2)
    let setup = try #require(prompts.last)
    #expect(await setup.events == [.confirm, .read, .add, .read, .invalidate])
    currentKey = await setup.key
    let grant = try owner.permit()
    #expect(try await store.documentIDs(permit: grant).isEmpty)
    await #expect(throws: ReadingError.restricted) { try await owner.setUpPrivateLibrary() }
    owner.lock()
    try await owner.unlock()
    #expect(throws: ReadingError.stale) { try grant.check() }
    #expect(prompts.count == 3)
    let last = try #require(prompts.last)
    #expect(await last.events == [.confirm, .read, .invalidate])
    owner.close()
    await #expect(throws: ReadingError.closed) { try await owner.setUpPrivateLibrary() }
}

@Test(.libraryFixture) @MainActor
func cancellationKeychainFailureAndWrongCredentialsLeaveTheLibraryLocked() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let aborted = KeyAttempt(fail: .confirm)
    let error = KeyAttempt(fail: .read)
    let refused = KeyAttempt(fail: .add)
    let missing = KeyAttempt()
    let wrong = KeyAttempt(key: SymmetricKey(size: .bits256))
    let lost = KeyAttempt()
    var prompts = [aborted, error, refused, missing, wrong, lost]
    let device = DeviceAuthenticator(store: store, visible: { true }, make: { prompts.removeFirst() })
    let owner = WindowSession(scope: .protected, authenticator: device)
    await #expect(throws: ReadingError.cancelled) { try await owner.setUpPrivateLibrary() }
    #expect(await aborted.events == [.confirm, .invalidate])
    await #expect(throws: ReadingError.authenticationFailed) { try await owner.setUpPrivateLibrary() }
    #expect(await error.events == [.confirm, .read, .invalidate])
    await #expect(throws: ReadingError.authenticationFailed) { try await owner.setUpPrivateLibrary() }
    #expect(await refused.events == [.confirm, .read, .add, .invalidate])
    await #expect(throws: ReadingError.authenticationFailed) { try await owner.unlock() }
    #expect(await missing.events == [.confirm, .read, .invalidate])
    let actual = SymmetricKey(size: .bits256)
    try await store.validateKey(actual)
    await #expect(throws: ReadingError.authenticationFailed) { try await owner.unlock() }
    await #expect(throws: ReadingError.authenticationFailed) { try await owner.setUpPrivateLibrary() }
    #expect(await lost.events == [.confirm, .read, .invalidate])
    try await store.validateKey(actual)
    #expect(owner.isLocked)
    #expect(throws: ReadingError.locked) { try owner.permit() }
}

@Test(.libraryFixture) @MainActor
func aHiddenOrRelockedWindowCannotFetchAKeyAfterTheSystemPrompt() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    var visible = true
    let hidden = KeyAttempt { visible = false }
    let device = DeviceAuthenticator(store: store, visible: { visible }, make: { hidden })
    let owner = WindowSession(scope: .protected, authenticator: device)
    await #expect(throws: ReadingError.cancelled) { try await owner.setUpPrivateLibrary() }
    #expect(await hidden.events == [.confirm, .invalidate])
    #expect(owner.isLocked)
    await #expect(throws: ReadingError.cancelled) { try await owner.unlock() }
    #expect(await hidden.events == [.confirm, .invalidate])
    weak var target: WindowSession?
    let late = KeyAttempt { target?.lock() }
    let other = WindowSession(
        scope: .protected,
        authenticator:
            DeviceAuthenticator(store: store, visible: { true }, make: { late }))
    target = other
    await #expect(throws: ReadingError.stale) { try await other.setUpPrivateLibrary() }
    #expect(await late.events == [.confirm, .invalidate])
    #expect(other.isLocked)
    #expect(space.files.isEmpty)
}

@Test(.libraryFixture) @MainActor
func cancelledSetupCannotLeavePermissionToEnrollOnTheNextUnlock() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let retry = KeyAttempt()
    let owner = WindowSession(
        scope: .protected,
        authenticator: DeviceAuthenticator(store: store, visible: { true }, make: { retry }))
    let work = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        try await owner.setUpPrivateLibrary()
    }
    await #expect(throws: ReadingError.cancelled) { try await work.value }
    #expect(await retry.events.isEmpty)
    await #expect(throws: ReadingError.authenticationFailed) { try await owner.unlock() }
    #expect(await retry.events == [.confirm, .read, .invalidate])
    #expect(space.files.isEmpty)
}

@Test(.libraryFixture) @MainActor
func lockingADelayedPromptAllowsAnIndependentRetryBeforeTheOldCallback() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let ownerKey = SymmetricKey(size: .bits256)
    var first = true
    let retry = KeyAttempt(key: ownerKey)
    var release: CheckedContinuation<Void, Never>?
    let old = KeyAttempt(
        key: ownerKey,
        interruption: {
            await withCheckedContinuation { wait in
                release = wait
            }
        })
    let device = DeviceAuthenticator(
        store: store, visible: { true },
        make: {
            defer { first = false }
            return first ? old : retry
        })
    let owner = WindowSession(scope: .protected, authenticator: device)
    let pending = Task { try await owner.unlock() }
    let deadline = ContinuousClock.now.advanced(by: .seconds(2))
    while release == nil && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
    try #require(release != nil)
    await #expect(throws: ReadingError.restricted) { try await owner.setUpPrivateLibrary() }
    owner.lock()
    defer { release?.resume() }
    try await owner.unlock()
    let current = try owner.permit()
    release?.resume()
    release = nil
    await #expect(throws: ReadingError.stale) { try await pending.value }
    try owner.validate(current)
    #expect(await old.events == [.confirm, .invalidate])
    #expect(await retry.events == [.confirm, .read, .invalidate])
}

@Test(.libraryFixture) @MainActor
func privateRemovalNeedsConfirmationAndAFreshOwnerEvenWhenAlreadyUnlocked() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let secret = SymmetricKey(size: .bits256)
    let unlock = RemovalKey(key: secret)
    let denied = RemovalKey(key: secret) { throw ReadingError.authenticationFailed }
    let cancelled = RemovalKey(key: secret) { throw CancellationError() }
    weak var owner: WindowSession?
    let late = RemovalKey(key: secret) { owner?.lock() }
    var challenges = [unlock, denied, cancelled, late]
    let session = WindowSession.privateWindow(
        store: store, visible: { true }, make: { challenges.removeFirst() })
    owner = session
    defer { session.close() }
    try await session.unlock()
    let catalog = space.root.appending(path: "Protected.noindex/catalog.sqlite")
    let before = try Data(contentsOf: catalog)
    await #expect(throws: ReadingError.cancelled) { try await session.removePrivateLibrary(confirmed: false) }
    #expect(challenges.count == 3 && !session.isLocked)
    await #expect(throws: ReadingError.authenticationFailed) {
        try await session.removePrivateLibrary(confirmed: true)
    }
    await #expect(throws: ReadingError.cancelled) { try await session.removePrivateLibrary(confirmed: true) }
    #expect(!session.isLocked)
    await #expect(throws: ReadingError.cancelled) { try await session.removePrivateLibrary(confirmed: true) }
    #expect(session.isLocked && challenges.isEmpty)
    for challenge in [denied, cancelled, late] {
        #expect(await challenge.events == [.confirm])
        #expect(await challenge.key == secret)
    }
    #expect(try Data(contentsOf: catalog) == before)
    #expect(
        !FileManager.default.fileExists(
            atPath: space.root.appending(component: "RemovingProtected.noindex").path))
}

@Test(.libraryFixture, arguments: [false, true]) @MainActor
func privateRemovalLocksTwoWindowsAndDrainsActiveTransfersEvenWithALostKey(lost: Bool) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let second = LibraryStore(root: space.root, scope: .protected)
    let secret = SymmetricKey(size: .bits256)
    let owner = RemovalKey(key: secret)
    let key = RemovalKey(key: lost ? nil : secret)
    let one = WindowSession.privateWindow(store: store, visible: { true }, make: { owner })
    let two = WindowSession.privateWindow(store: second, visible: { true }, make: { owner })
    let recovery = WindowSession.privateWindow(store: store, visible: { true }, make: { key })
    defer {
        one.close()
        two.close()
        recovery.close()
    }
    try await one.unlock()
    try await two.unlock()
    let grant = try two.permit()
    let ticket = try await second.begin(permit: grant)
    try await second.append(Data([1, 2, 3]), to: ticket)
    try await recovery.removePrivateLibrary(confirmed: true)
    #expect(one.isLocked && two.isLocked && recovery.isLocked)
    #expect(await key.key == nil)
    #expect(await key.events == [.confirm, .delete])
    await #expect(throws: ReadingError.stale) { try await second.append(Data([4]), to: ticket) }
    await #expect(throws: ReadingError.stale) { try await second.begin(permit: grant) }
    for name in ["Protected.noindex", "RemovingProtected.noindex"] {
        #expect(!FileManager.default.fileExists(atPath: space.root.appending(component: name).path))
    }
    try await recovery.setUpPrivateLibrary()
    #expect(await key.key != secret)
    #expect(!recovery.isLocked)
}

@Test(.libraryFixture, arguments: [false, true]) @MainActor
func privateRemovalNeverCommitsAfterLockOrDrainTimeout(lock: Bool) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let key = RemovalKey(key: SymmetricKey(size: .bits256))
    let owner = WindowSession.privateWindow(store: store, visible: { true }, make: { key })
    let other = WindowSession.privateWindow(store: store, visible: { true }, make: { key })
    defer {
        owner.close()
        other.close()
    }
    try await owner.unlock()
    let files = ManagedFiles(root: space.root, scope: .protected)
    var lease: PrivateLibraryLease? = try PrivateLibraryLease(files, exclusive: false)
    #expect(lease != nil)
    let work = Task {
        try await owner.removePrivateLibrary(confirmed: true, drainTimeout: .milliseconds(400))
    }
    let bound = ContinuousClock.now.advanced(by: .seconds(2))
    while !owner.isLocked {
        guard ContinuousClock.now < bound else { throw StorageFailure.conflict }
        await Task.yield()
    }
    await #expect(throws: ReadingError.authenticationFailed) { try await other.unlock() }
    await #expect(throws: ReadingError.authenticationFailed) { try await other.setUpPrivateLibrary() }
    if lock {
        owner.lock()
        lease = nil
        await #expect(throws: ReadingError.cancelled) { try await work.value }
    } else {
        await #expect(throws: PrivateRemovalFailure.busy) { try await work.value }
        lease = nil
    }
    #expect(await key.events == [.unlock, .read, .confirm])
    #expect(FileManager.default.fileExists(atPath: files.directory.path))
    try await owner.unlock()
}

@Test(.libraryFixture) @MainActor
func privateRemovalNeverFollowsALinkAtTheLibraryPath() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let key = RemovalKey()
    let reader = WindowSession.privateWindow(store: store, visible: { true }, make: { key })
    defer { reader.close() }
    let other = space.root.appending(component: "Ordinary.noindex")
    try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
    let original = other.appending(component: "catalog.sqlite")
    try Data([114]).write(to: original)
    try FileManager.default.createSymbolicLink(
        at: space.root.appending(component: "Protected.noindex"), withDestinationURL: other)
    await #expect(throws: PrivateRemovalFailure.busy) {
        try await reader.removePrivateLibrary(confirmed: true)
    }
    #expect(try Data(contentsOf: original) == Data([114]))
    #expect(await key.events.isEmpty)
}

@Test(.libraryFixture, arguments: ["Protected.noindex", "RemovingProtected.noindex", "absent"]) @MainActor
func privateRemovalRejectsAReplacementLibraryCreatedDuringTheOwnerPrompt(initial: String) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let folder = space.root.appending(component: initial)
    let active = space.root.appending(component: "Protected.noindex")
    if initial != "absent" {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    }
    let catalog = active.appending(component: "catalog.sqlite")
    let replacement = Data([12, 34, 56])
    let key = RemovalKey(key: SymmetricKey(size: .bits256)) {
        // Model another process completing its removal and setup mid-prompt.
        if initial != "absent" { try FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: active, withIntermediateDirectories: false)
        try replacement.write(to: catalog)
    }
    let owner = WindowSession.privateWindow(store: store, visible: { true }, make: { key })
    defer { owner.close() }
    await #expect(throws: ReadingError.stale) { try await owner.removePrivateLibrary(confirmed: true) }
    #expect(await key.events == [.confirm])
    #expect(try Data(contentsOf: catalog) == replacement)
}

extension LibraryStore {
    fileprivate func stallPrivateRemoval(
        _ blocked: OSAllocatedUnfairLock<Bool>, release: DispatchSemaphore
    ) {
        blocked.withLock { $0 = true }
        _ = release.wait(timeout: .now() + 1.5)
        blocked.withLock { $0 = false }
    }
}

@Test(.libraryFixture) @MainActor
func privateRemovalTimesOutEvenWhenTheStorageExecutorIsSuspended() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let key = RemovalKey(key: SymmetricKey(size: .bits256))
    let owner = WindowSession.privateWindow(store: store, visible: { true }, make: { key })
    defer { owner.close() }
    try await owner.unlock()
    let blocked = OSAllocatedUnfairLock(initialState: false)
    let release = DispatchSemaphore(value: 0)
    defer { release.signal() }
    let stalled = Task { await store.stallPrivateRemoval(blocked, release: release) }
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    while !blocked.withLock({ $0 }) {
        guard ContinuousClock.now < deadline else { throw StorageFailure.conflict }
        await Task.yield()
    }
    await #expect(throws: PrivateRemovalFailure.busy) {
        try await owner.removePrivateLibrary(confirmed: true, drainTimeout: .milliseconds(50))
    }
    #expect(blocked.withLock { $0 })
    release.signal()
    await stalled.value
    try await owner.unlock()
    let ticket = try await store.begin(permit: owner.permit())
    try await store.append(Data([1, 2, 3]), to: ticket)
    await store.cancel(ticket)
    #expect(await key.events == [.unlock, .read, .confirm, .unlock, .read])
}

private actor PausingDeletion: OwnerChallenge {
    nonisolated let entered = OSAllocatedUnfairLock(initialState: false)
    nonisolated let release = DispatchSemaphore(value: 0)

    func confirmOwner() async throws { throw ReadingError.restricted }
    func confirmRemoval() async throws {}
    func readKey() throws -> SymmetricKey? { throw ReadingError.restricted }
    func addKey() throws { throw ReadingError.restricted }
    func deleteKey() throws {
        entered.withLock { $0 = true }
        guard release.wait(timeout: .now() + 2) == .success else { throw StorageFailure.conflict }
    }
    func invalidate() {}
}

// This test must reach key deletion before the short drain deadline. Another
// fixture can intentionally suspend the shared storage executor during setup.
@Test(.isolatedLibraryFixture, arguments: [false, true]) @MainActor
func privateRemovalFinishesCommittedCleanupWhenLockedDuringKeyDeletion(retry: Bool) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let retired = space.root.appending(component: "RemovingProtected.noindex")
    if retry {
        try FileManager.default.createDirectory(at: retired, withIntermediateDirectories: false)
    }
    let key = PausingDeletion()
    let owner = WindowSession.privateWindow(store: store, visible: { true }, make: { key })
    defer {
        owner.close()
        key.release.signal()
    }
    let work = Task {
        try await owner.removePrivateLibrary(confirmed: true, drainTimeout: .milliseconds(150))
    }
    let deadline = ContinuousClock.now.advanced(by: .seconds(2))
    while !key.entered.withLock({ $0 }) {
        guard ContinuousClock.now < deadline else { throw StorageFailure.conflict }
        await Task.yield()
    }
    owner.lock()
    try await Task.sleep(for: .milliseconds(175))
    key.release.signal()
    try await work.value
    #expect(!FileManager.default.fileExists(atPath: retired.path))
}

@Test(.libraryFixture, arguments: [false, true]) @MainActor
func privateRemovalExcludesCompetingEnrollmentThroughoutThePrompt(existingDirectory: Bool) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let other = LibraryStore(root: space.root, scope: .protected)
    let active = space.root.appending(component: "Protected.noindex")
    if existingDirectory {
        try FileManager.default.createDirectory(at: active, withIntermediateDirectories: false)
    }
    let enrolled = RemovalKey()
    let owner = RemovalKey {
        // Use the store boundary directly, bypassing process-local window registration.
        await #expect(throws: StorageFailure.conflict) {
            try await other.enrollIfEmpty { try await enrolled.addKey() }
        }
        throw CancellationError()
    }
    let session = WindowSession.privateWindow(store: store, visible: { true }, make: { owner })
    defer { session.close() }
    await #expect(throws: ReadingError.cancelled) { try await session.removePrivateLibrary(confirmed: true) }
    #expect(await enrolled.key == nil)
    #expect(FileManager.default.fileExists(atPath: active.path) == existingDirectory)
    try await other.enrollIfEmpty { try await enrolled.addKey() }
    #expect(await enrolled.events == [.enroll])
}
