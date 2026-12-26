import CryptoKit
import Foundation
import Testing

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
