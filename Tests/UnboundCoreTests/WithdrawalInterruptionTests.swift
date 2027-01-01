import Foundation
import Testing
import UnboundFixtures
import os

@testable import UnboundCore

/// Stop at whichever comes first, an off-main display comparison or the policy checkpoint.
/// The two windows do not share a grant. Only the withdrawn view uses this clock.
private final class WithdrawalGate: Sendable {
    enum Stop: Sendable { case comparison, restriction }
    private let armed = OSAllocatedUnfairLock(initialState: false)
    let event = AsyncStream<Stop>.makeStream()
    let resume = DispatchSemaphore(value: 0)

    func arm() { armed.withLock { $0 = true } }

    func pause(_ stop: Stop) {
        let first = armed.withLock { value in
            defer { value = false }
            return value
        }
        guard first else { return }
        event.continuation.yield(stop)
        #expect(resume.wait(timeout: .now() + 10) == .success)
    }
}

private struct WithdrawalClock: WindowClock {
    let gate: WithdrawalGate

    var source: WindowTimeSource {
        if !Thread.isMainThread { gate.pause(.comparison) }
        return .continuous
    }

    func sleep(until deadline: ContinuousClock.Instant) async throws {
        try await ContinuousClock().sleep(until: deadline)
    }
}

private enum Interruption: CaseIterable, Sendable {
    case lockBeforeContact, lockAfterAuthorization, cancelAfterAuthorization, cancelAfterJournal
}

@Test(.libraryFixture, arguments: Interruption.allCases, [false, true]) @MainActor
private func withdrawnViewsCannotDelayDenialOfAnotherDownload(
    _ interruption: Interruption, unconditional: Bool
) async throws {
    let gate = WithdrawalGate()
    let boundary: StorageCheckpoint =
        interruption == .cancelAfterJournal ? .journaledWithdrawal : .authorizedRestriction
    let p = try await HistoryLibrary(.protected) { point in
        if point == boundary { gate.pause(.restriction) }
    }
    defer { p.close() }
    let id = p.first.id
    let original = p.first.revision
    let session = WindowSession(scope: .protected, authenticator: p.owner)
    defer { session.close() }
    let policy = WindowProtection(
        session: session, clock: WithdrawalClock(gate: gate), visible: { true }, cover: {})
    let view = try #require(policy)
    await view.unlock()?.value
    try await session.openSaved(id, from: p.store)
    let first = try await p.store.prepareRefresh(id, permit: p.permit)
    defer { first.activity.finish() }
    _ = try await p.store.validateFixture(first, dates: p.dates, headers: ["Cache-Control": "no-store"])
    let renewed = try await p.publish(.original)
    try #require(renewed != original)
    if unconditional {
        let changed = try await p.store.prepareRefresh(id, permit: p.permit)
        defer { changed.activity.finish() }
        _ = try await p.store.finishOnlineCheck(
            changed, response: p.dates.response("no-store"), bytes: ReferenceManual.pdf(.deleted))
    }
    let observer = try p.reader.permit()
    _ = try await p.store.pin(id, enabled: true, permit: observer)
    let prepared = try await p.store.reopen(id, permit: observer)
    let lifetime = p.store.changes.readingLifetime(for: id, revision: renewed)
    try #require(lifetime.isCurrent)

    let server = try await LocalPublisher.start([
        .init(302, headers: ["Location": "https://cdn.example.com/guide.pdf"]),
        .manual(.original, policy: "no-store"),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: p.store, route: server.route)
    let beforeContact = interruption == .lockBeforeContact
    if beforeContact { gate.arm() }
    var events = gate.event.stream.makeAsyncIterator()
    let work = Task {
        defer { gate.event.continuation.finish() }
        return try await client.check(id, permit: p.permit) { progress in
            if !beforeContact && progress == .connecting { gate.arm() }
        }
    }
    let stage = try #require(await events.next())
    #expect(stage == (beforeContact ? .comparison : .restriction))
    #expect(lifetime.isCurrent == beforeContact)
    #expect(server.requests.count == (beforeContact ? 0 : 2))
    switch interruption {
    case .lockBeforeContact, .lockAfterAuthorization:
        p.manager.lock()
        gate.resume.signal()
        await #expect(throws: ReadingError.stale) { try await work.value }
    case .cancelAfterAuthorization, .cancelAfterJournal:
        work.cancel()
        gate.resume.signal()
        await #expect(throws: CancellationError.self) { try await work.value }
    }

    let cold = LibraryStore(root: p.space.root, scope: .protected, now: { [dates = p.dates] in dates.now })
    _ = try await cold.recover(permit: observer)
    let after = try await cold.item(id, permit: observer)
    if beforeContact {
        #expect(after.reuse == .offline && after.isPinned && lifetime.isCurrent)
        #expect(server.requests.isEmpty)
        return
    }
    #expect(!lifetime.isCurrent)
    #expect(server.requests.last?.fields["if-none-match"] == (unconditional ? nil : "\"v1\""))
    #expect(after.reuse == .onlineOnly && !after.isPinned)
    let record = try await cold.storedLink(id, permit: observer)
    #expect(record.onlineMatches == [renewed, original])
    #expect(!p.space.files.contains { $0.pathExtension == "body" })
    await #expect(throws: ReadingError.restricted) { try await p.reader.open(prepared) }
    let reopened = WindowSession(scope: .protected, authenticator: p.owner)
    defer { reopened.close() }
    try await reopened.unlock()
    await #expect(throws: ReadingError.restricted) { try await reopened.openSaved(id, from: cold) }
}
