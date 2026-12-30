import Darwin
import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func policyJournalReservesOneAttemptAndNeverReturnsToChecking(scope: Protection) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let files = ManagedFiles(root: space.root, scope: scope)
    let session = WindowSession(scope: scope, authenticator: StorageOwner())
    defer { session.close() }
    if scope == .protected { try await session.unlock() }
    let permit = try session.permit()
    let id = UUID()
    let marker = UUID()
    let journal = PolicyJournal(files: files, permit: permit)
    let event = PolicyJournal.Entry.withdrawn([marker], verified: TestDates().now)
    try files.prepare()
    #expect(throws: StorageFailure.corrupt) { try journal.read(id) }
    try journal.reserve(id)
    #expect(try journal.read(id) == .checking)
    #expect(throws: StorageFailure.conflict) { try journal.reserve(id) }
    try journal.record(event, for: id)
    let fresh = PolicyJournal(files: files, permit: permit)
    #expect(try fresh.read(id) == event)
    #expect(throws: StorageFailure.conflict) { try fresh.record(.checking, for: id) }
    #expect(throws: StorageFailure.conflict) { try fresh.record(event, for: id) }
    #expect(try fresh.read(id) == event)
    if scope == .protected {
        #expect(try !MarkerCheck(marker).detectsFiles(in: space.root))
        let peer = WindowSession(scope: .protected, authenticator: StorageOwner())
        defer { peer.close() }
        try await peer.unlock()
        let wrong = PolicyJournal(files: files, permit: try peer.permit())
        #expect(throws: StorageFailure.corrupt) { try wrong.read(id) }
        let other = UUID()
        try journal.reserve(other)
        let destination = files.policyPath(other)
        try Data(contentsOf: files.policyPath(id)).write(to: destination)
        #expect(throws: StorageFailure.corrupt) { try journal.read(other) }
        session.lock()
        #expect(throws: ReadingError.stale) { try journal.read(id) }
    }
}

@Test(.libraryFixture) @MainActor
func policyJournalRejectsIncompleteFilesLinksAndARevokedWriter() throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let files = ManagedFiles(root: space.root, scope: .ordinary)
    try files.prepare()
    let session = WindowSession(scope: .ordinary)
    defer { session.close() }
    let journal = PolicyJournal(files: files, permit: try session.permit())
    let id = UUID()
    let change = PolicyJournal.Entry.withdrawn([UUID()], verified: TestDates().now)
    try journal.reserve(id)
    let copy = space.root.appending(component: "independent")
    let target = files.policyPath(id)
    let manager = FileManager.default
    let original = try Data(contentsOf: target)
    try manager.linkItem(at: target, to: copy)
    #expect(throws: StorageFailure.corrupt) { try journal.record(change, for: id) }
    try manager.removeItem(at: target)
    try manager.createSymbolicLink(at: target, withDestinationURL: copy)
    #expect(throws: StorageFailure.corrupt) { try journal.record(change, for: id) }
    #expect(try Data(contentsOf: copy) == original)
    try manager.removeItem(at: target)
    try Data().write(to: target)
    #expect(throws: StorageFailure.corrupt) { try journal.read(id) }
    try original.write(to: target)
    session.close()
    #expect(throws: ReadingError.stale) { try journal.record(change, for: id) }
    #expect(try Data(contentsOf: target) == original)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func inFlightPolicyReservationsSurviveRecoveryAndRetireWithTheirOwnAttempt(scope: Protection) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let id = p.first.id
    let first = try await p.store.prepareRefresh(id, permit: p.permit)
    let cold = LibraryStore(root: p.space.root, scope: scope, now: { [dates = p.dates] in dates.now })
    let files = ManagedFiles(root: p.space.root, scope: scope)
    let orphan = UUID()
    try PolicyJournal(files: files, permit: p.permit).reserve(orphan)
    _ = try await cold.recover(permit: p.permit)
    #expect(try files.inventory().policies == [first.id])
    #expect(try await p.manager.openSaved(id, from: cold).revision == p.first.revision)
    let second = try await cold.prepareRefresh(id, permit: p.permit)
    #expect(try files.inventory().policies == [second.id])
    await #expect(throws: ReadingError.stale) { try await p.store.failed(first, problem: .offline) }
    #expect(try files.inventory().policies == [second.id])
    try await cold.failed(second, problem: .offline)
    #expect(try files.inventory().policies.isEmpty)
    #expect(try await p.store.item(id, permit: p.permit).lastFailure == .offline)
}

private enum PolicyDamage: CaseIterable, Sendable {
    case tornReservation, missingReservation, unreadableReservation, tornRestriction, unknownRevision
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], PolicyDamage.allCases) @MainActor
private func damagedPolicyRecordSuspendsOnlyItsOwnLink(scope: Protection, damage: PolicyDamage) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let id = p.first.id
    let healthy = try await p.store.saveTestManual(
        .inserted, response: p.dates.response("public"), permit: p.permit
    ).item
    let prepared = try await p.store.reopen(id, permit: p.permit)
    let pending = try await p.store.prepareRefresh(id, permit: p.permit)
    let files = ManagedFiles(root: p.space.root, scope: scope)
    try PolicyJournal(files: files, permit: p.permit).reserve(UUID())
    switch damage {
    case .tornReservation: try Data().write(to: files.policyPath(pending.id))
    case .missingReservation: try FileManager.default.removeItem(at: files.policyPath(pending.id))
    case .unreadableReservation:
        try #require(chmod(files.policyPath(pending.id).path, 0) == 0)
    case .tornRestriction: try Data([1]).write(to: files.restrictionPath(pending.id))
    case .unknownRevision:
        try PolicyJournal(files: files, permit: p.permit).record(
            .requiresValidation([UUID()]), for: pending.id)
    }
    let bodies = try files.inventory().bodies

    await #expect(throws: ReadingError.restricted) { try await p.manager.open(prepared) }
    await #expect(throws: ReadingError.restricted) { try await p.manager.openSaved(id, from: p.store) }
    let cold = LibraryStore(root: p.space.root, scope: scope, now: { [dates = p.dates] in dates.now })
    #expect(try await cold.item(id, permit: p.permit).reuse == .connectionRequired)
    #expect(try await cold.item(healthy.id, permit: p.permit).reuse == .offline)
    #expect(try await Set(cold.linkedItems(permit: p.permit).map(\.id)) == [id, healthy.id])
    _ = try await cold.dueDocuments(permit: p.permit)

    _ = try await cold.recover(permit: p.permit)
    #expect(try files.inventory().policies.isEmpty)
    #expect(try files.inventory().bodies == bodies)
    #expect(try await cold.item(id, permit: p.permit).reuse == .connectionRequired)
    let server = try await LocalPublisher.start([.manual(.original)])
    defer { server.stop() }
    let client = LinkedLibrary(store: cold, route: server.route)
    #expect(try await client.check(id, permit: p.permit) == .unchanged)
    #expect(server.requests.last?.fields["if-none-match"] == nil)
    #expect(try await p.manager.openSaved(id, from: cold).revision == p.first.revision)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func damagedPolicyRecordCanBeRemovedWithItsLink(scope: Protection) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let pending = try await p.store.prepareRefresh(p.first.id, permit: p.permit)
    let files = ManagedFiles(root: p.space.root, scope: scope)
    try Data().write(to: files.policyPath(pending.id))
    p.reader.close()
    let row = try #require(try await p.store.linkedItems(permit: p.permit).first)
    let removal = try await p.manager.reviewRemoval(.link, of: row, in: p.store)
    try await p.manager.confirmRemoval(removal)
    #expect(try await p.store.linkedItems(permit: p.permit).isEmpty)
    #expect(try files.inventory().policies.isEmpty)
}

@Test(.libraryFixture) @MainActor
func recordingARestrictionNeverRewritesTheCheckingRecord() throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let files = ManagedFiles(root: space.root, scope: .ordinary)
    try files.prepare()
    let session = WindowSession(scope: .ordinary)
    defer { session.close() }
    let journal = PolicyJournal(files: files, permit: try session.permit())
    let id = UUID()
    let withdrawal = PolicyJournal.Entry.withdrawn([UUID()], verified: TestDates().now)
    try journal.reserve(id)
    let checking = try Data(contentsOf: files.policyPath(id))
    #expect(journal.restrict(withdrawal, for: id))
    #expect(try Data(contentsOf: files.policyPath(id)) == checking)
    #expect(try journal.read(id) == withdrawal)
}

@Test(.libraryFixture) @MainActor
func fallbackPolicyWriteRequiresACurrentAuthenticatedCheckingRecord() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let files = ManagedFiles(root: space.root, scope: .protected)
    try files.prepare()
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    let other = WindowSession(scope: .protected, authenticator: StorageOwner())
    defer {
        owner.close()
        other.close()
    }
    try await owner.unlock()
    try await other.unlock()
    let journal = PolicyJournal(files: files, permit: try owner.permit())
    let stranger = PolicyJournal(files: files, permit: try other.permit())
    let id = UUID()
    let withdrawal = PolicyJournal.Entry.withdrawn([UUID()], verified: TestDates().now)
    try journal.reserve(id)
    #expect(!stranger.restrict(withdrawal, for: id))
    #expect(!FileManager.default.fileExists(atPath: files.restrictionPath(id).path))
    #expect(try journal.read(id) == .checking)
    #expect(journal.restrict(withdrawal, for: id))
    #expect(!journal.restrict(.requiresValidation([UUID()]), for: id))
    #expect(try journal.read(id) == withdrawal)
    let pending = UUID()
    try journal.reserve(pending)
    let before = try Data(contentsOf: files.policyPath(pending))
    owner.lock()
    #expect(!journal.restrict(withdrawal, for: pending))
    #expect(try Data(contentsOf: files.policyPath(pending)) == before)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], [false, true]) @MainActor
func cancellationAfterPolicyAuthorizationLeavesARecoverableRestriction(
    scope: Protection, sharedReader: Bool
) async throws {
    for directive in ["no-cache", "no-store"] {
        let p = try await HistoryLibrary(scope)
        defer { p.close() }
        let grant = try p.reader.permit()
        let store = LibraryStore(
            root: p.space.root, scope: scope, now: { [dates = p.dates] in dates.now },
            checkpoint: { boundary in
                guard boundary == .authorizedRestriction else { return }
                if scope == .protected {
                    grant.revoke()
                } else {
                    withUnsafeCurrentTask { $0?.cancel() }
                }
            })
        let id = p.first.id
        let attempt = try await store.prepareRefresh(id, permit: grant)
        let files = ManagedFiles(root: p.space.root, scope: scope)
        let handle = try FileHandle(forReadingFrom: files.policyPath(attempt.id))
        defer { try? handle.close() }
        if sharedReader {
            try #require(flock(handle.fileDescriptor, LOCK_SH | LOCK_NB) == 0)
        }
        let destination = attempt.response.effective
        let sent = attempt.conditions(for: destination)
        let now = p.dates.now
        let operation = Task {
            try await store.notModified(
                attempt, at: destination, sent: sent, headers: ["Cache-Control": directive],
                requested: now, received: now)
        }
        if scope == .protected {
            await #expect(throws: ReadingError.stale) { try await operation.value }
            p.reader.lock()
            try await p.reader.unlock()
        } else {
            await #expect(throws: CancellationError.self) { try await operation.value }
        }
        try handle.close()
        let live = try p.reader.permit()
        let cold = LibraryStore(root: p.space.root, scope: scope, now: { [dates = p.dates] in dates.now })
        let expected: Reuse = directive == "no-cache" ? .connectionRequired : .onlineOnly
        #expect(try files.inventory().policies == [attempt.id])
        guard let held = try? await cold.item(id, permit: live) else {
            Issue.record("A cancelled restriction left the catalog unreadable")
            continue
        }
        #expect(held.reuse == expected)
        _ = try await cold.recover(permit: live)
        #expect(try await cold.item(id, permit: live).reuse == expected)
        #expect(try await cold.linkedItems(permit: live).map(\.id) == [id])
        #expect(try files.inventory().policies.isEmpty)
        #expect(try files.inventory().bodies.count == (directive == "no-cache" ? 1 : 0))
        await #expect(throws: ReadingError.restricted) { try await p.manager.openSaved(id, from: cold) }
    }
}

private enum EarlierPolicyDecision: Codable, Equatable {
    case withdrawn([UUID], verified: Date)
}

@Test func withdrawalJournalKeepsItsEarlierTargetsAndVerificationDate() throws {
    let a = UUID()
    let b = UUID()
    let now = TestDates().now
    let previous = EarlierPolicyDecision.withdrawn([a], verified: now)
    let current = PolicyJournal.Entry.withdrawn([a], verified: now, displayed: [b])
    let decoder = JSONDecoder()
    let encoder = JSONEncoder()
    let old = try decoder.decode(PolicyJournal.Entry.self, from: encoder.encode(previous))
    #expect(old == .withdrawn([a], verified: now))
    #expect(try decoder.decode(EarlierPolicyDecision.self, from: encoder.encode(current)) == previous)
    #expect(try decoder.decode(PolicyJournal.Entry.self, from: encoder.encode(current)) == current)
}

@Test(.libraryFixture) @MainActor
func supplementalMatchesCannotWithdrawOrVerifyOtherRevisions() async throws {
    let p = try await HistoryLibrary()
    defer { p.close() }
    let older = p.first.revision
    let retained = try await p.publish(.inserted)
    let receipt = try await p.store.storedLink(p.first.id, permit: p.permit)
    var record = receipt
    let old = try record.revision(older)
    let target = UUID()
    record.revisions[target] = StoredRevision(
        id: target, title: nil, response: old.response, body: old.body, detached: nil)
    _ = try record.withdraw([older], verified: p.dates.now, generation: UUID(), scope: .ordinary)
    let prior = p.dates.now
    p.dates.advance(60)
    record.pinned = true
    let entry = PolicyJournal.Entry.withdrawn(
        [target], verified: p.dates.now, displayed: [UUID(), target, older, retained, older])
    let applied = try record.applying(entry, from: UUID(), scope: .ordinary)
    #expect(applied.onlineMatches == [target, older])
    #expect(applied.publisher == target && applied.defaultRevision == retained)
    #expect(applied.revisions[target]?.body == nil)
    #expect(applied.revisions[target]?.response.policy.verifiedAt == p.dates.now)
    #expect(applied.revisions[older]?.response.policy.verifiedAt == prior)
    #expect(applied.pinned && applied.revisions[retained]?.body?.id == receipt.revisions[retained]?.body?.id)
    #expect(applied.revisions[retained]?.response == receipt.revisions[retained]?.response)
}

@Test(.libraryFixture) @MainActor
func invalidOrOversizeMatchesCannotDisplaceAValidWithdrawal() async throws {
    let p = try await HistoryLibrary()
    defer { p.close() }
    let files = ManagedFiles(root: p.space.root, scope: .ordinary)
    let journal = PolicyJournal(files: files, permit: p.permit)
    let id = p.first.revision
    let prior = PolicyJournal.Entry.withdrawn([id], verified: p.dates.now)
    let malformed = UUID()
    try journal.reserve(malformed)
    let entry = try JSONSerialization.data(withJSONObject: [
        "withdrawn": [
            "_0": [id.uuidString], "verified": p.dates.now.timeIntervalSinceReferenceDate,
            "displayed": ["invalid"],
        ]
    ])
    try entry.write(to: files.restrictionPath(malformed))
    #expect((try? journal.read(malformed)) == prior)

    let corrupt = UUID()
    try journal.reserve(corrupt)
    let invalidTarget = try JSONSerialization.data(withJSONObject: [
        "withdrawn": [
            "_0": ["invalid"], "verified": p.dates.now.timeIntervalSinceReferenceDate,
            "displayed": [id.uuidString],
        ]
    ])
    try invalidTarget.write(to: files.restrictionPath(corrupt))
    #expect(throws: StorageFailure.corrupt) { try journal.read(corrupt) }

    let large = UUID()
    try journal.reserve(large)
    let extras = Array(repeating: UUID(), count: 110_000)
    #expect(journal.restrict(.withdrawn([id], verified: p.dates.now, displayed: extras), for: large))
    #expect(try journal.read(large) == prior)
}
