import Darwin
import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture, arguments: [true, false])
@MainActor
func noStoreRevokesPreparedViewsAndQuotesEvenWhenBodyRemovalFails(matching304: Bool) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let grant = try reader.permit()
    let marker = UUID()
    let response = Representation(
        effective: try PublisherURL("https://cdn.example.com/" + marker.uuidString),
        headers: ["ETag": "\"v1\""], requested: dates.now, received: dates.now)
    let id = try await store.saveTestManual(.original, response: response, permit: grant).item.id
    try await reader.openSaved(id, from: store)
    try await reader.showPage(1, at: SourcePosition(page: 1, offset: 334))
    try await store.save(reader.captureProgress(.focusedNavigation))
    _ = try await store.pin(id, enabled: true, permit: grant)
    let pending = try await store.reopen(id, permit: grant)
    let attempt = try await store.prepareRefresh(id, permit: grant)
    let body = try #require(space.files.first { $0.pathExtension == "body" })
    let manager = FileManager.default
    let displaced = space.root.appending(component: "displaced")
    try manager.moveItem(at: body, to: displaced)
    try manager.createDirectory(at: body, withIntermediateDirectories: false)
    dates.advance(10)
    await #expect(throws: StorageFailure.unavailable) {
        if matching304 {
            return try await store.validateFixture(
                attempt, dates: dates, headers: ["Cache-Control": "no-store"])
        }
        return try await store.finishOnlineCheck(
            attempt, response: dates.response("no-store"), bytes: ReferenceManual.pdf(.original))
    }
    await #expect(throws: ReadingError.restricted) { try await reader.open(pending) }
    try manager.removeItem(at: body)
    try manager.moveItem(at: displaced, to: body)
    let cold = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let status = try await cold.item(id, permit: grant)
    #expect(status.reuse == .onlineOnly && !status.isPinned && status.title == nil && status.byteCount == 0)
    #expect(try await cold.recover(permit: grant).orphans == 1)
    #expect(try !MarkerCheck(marker).detectsFiles(in: space.root))
    let snapshots = try space.files.map { try Data(contentsOf: $0) }
    #expect(snapshots.allSatisfy { $0.range(of: Data("Compare the two readings".utf8)) == nil })
    await #expect(throws: ReadingError.restricted) { try await reader.openSaved(id, from: cold) }
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func onlineWithdrawalOfAnOlderRevisionKeepsTheNewDefaultAndItsPin(scope: Protection) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let id = p.first.id
    let original = p.first.revision
    let newer = try await p.publish(.inserted)
    _ = try await p.store.pin(id, enabled: true, permit: p.permit)
    let attempt = try await p.store.prepareRefresh(id, permit: p.permit)
    p.dates.advance(30)
    let response = try p.dates.response("no-store")
    #expect(
        try await p.store.finishOnlineCheck(
            attempt, response: response, bytes: ReferenceManual.pdf(.original)) == .onlineOnly)
    let record = try await p.store.storedLink(id, permit: p.permit)
    #expect(record.defaultRevision == newer && record.publisher == original && record.pinned)
    #expect(record.onlineChange == response.policy.verifiedAt && record.onlineGeneration == attempt.id)
    #expect(record.refreshID == nil && record.lastFailure == nil && record.deferred == nil)
    #expect(record.history?.focused[original]?.passage.quote == nil)
    #expect(record.revisions[original]?.body == nil && record.revisions[original]?.detached == nil)
    #expect(record.revisions[newer]?.body != nil)
    let pinned = try await p.store.item(id, permit: p.permit)
    #expect(pinned.isPinned && pinned.reuse == .offline && pinned.hasOnlineUpdate)
    #expect(try await p.manager.openSaved(id, from: p.store).revision == newer)
}

@Test(.libraryFixture, arguments: [true, false], [true, false]) @MainActor
func withdrawnCopiesArePurgedAfterLateLockAndFailedUnlinksAreRetried(lock: Bool, obstruct: Bool) async throws
{
    let owner = StorageOwner()
    let reader = WindowSession(scope: .protected, authenticator: owner)
    let peer = WindowSession(scope: .protected, authenticator: owner)
    let space = try ScratchSpace()
    defer {
        reader.close()
        peer.close()
        try? space.remove()
    }
    try await reader.unlock()
    try await peer.unlock()
    let permit = try reader.permit()
    let grant = try peer.permit()
    let dates = TestDates()
    let store = LibraryStore(
        root: space.root, scope: .protected, now: { dates.now },
        checkpoint: { point in
            if lock && point == .recordedOnlinePolicy { permit.revoke() }
        })
    let original = try await store.saveTestManual(
        .original, response: dates.response("public"), permit: permit
    ).item
    let extra = try await store.saveTestManual(.original, response: dates.response("public"), permit: permit)
        .item
    let files = await store.files
    try CatalogDatabase.transaction(files, .write, permit: permit) { db in
        var record = try db.document(original.id)
        record.revisions[extra.revision] = try db.document(extra.id).revision(extra.revision)
        try db.remove(extra.id)
        try db.save(record)
    }
    try await store.prepareForReading(permit: permit)
    let attempt = try await store.prepareRefresh(original.id, permit: permit)
    let bodies = space.files.filter { $0.pathExtension == "body" }
    try #require(bodies.count == 2)
    do {
        if obstruct {
            try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: bodies[0].path)
        }
        defer {
            if obstruct {
                try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: bodies[0].path)
            }
        }
        do {
            _ = try await store.validateFixture(attempt, dates: dates, headers: ["Cache-Control": "no-store"])
            #expect(!lock && !obstruct)
        } catch ReadingError.stale { #expect(lock) } catch StorageFailure.unavailable {
            #expect(!lock && obstruct)
        }
        #expect(!FileManager.default.fileExists(atPath: bodies[1].path))
        #expect(FileManager.default.fileExists(atPath: bodies[0].path) == obstruct)
    }
    try await store.prepareForReading(permit: grant)
    #expect(!space.files.contains { $0.pathExtension == "body" })
    #expect(try await store.item(original.id, permit: grant).reuse == .onlineOnly)
}

private enum PolicyObstacle: CaseIterable, Sendable {
    case sharedReader, readOnly, immutable, sharedAndFull
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], PolicyObstacle.allCases) @MainActor
private func aBusyPolicyRecordCannotDiscardARestrictionWhenFinishingACheck(
    scope: Protection, obstacle: PolicyObstacle
) async throws {
    for directive in ["no-cache", "no-store"] {
        let p = try await HistoryLibrary(scope)
        defer { p.close() }
        let id = p.first.id
        _ = try await p.store.pin(id, enabled: true, permit: p.permit)
        let prepared = try await p.store.reopen(id, permit: p.permit)
        let pending = try await p.store.prepareRefresh(id, permit: p.permit)
        let files = ManagedFiles(root: p.space.root, scope: scope)
        let path = files.policyPath(pending.id).path
        let fd = Darwin.open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        try #require(fd >= 0)
        defer { Darwin.close(fd) }
        switch obstacle {
        case .sharedReader, .sharedAndFull: try #require(flock(fd, LOCK_SH | LOCK_NB) == 0)
        case .readOnly: try #require(fchmod(fd, 0o400) == 0)
        case .immutable: try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: path)
        }
        defer {
            if obstacle == .immutable {
                try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: path)
            }
        }
        let server = try await LocalPublisher.start([
            .init(302, headers: ["Location": "https://cdn.example.com/guide.pdf"]),
            .init(304, headers: ["Cache-Control": directive]),
        ])
        defer { server.stop() }
        var arrivals = PublisherRequests(server)
        let client = LinkedLibrary(store: p.store, route: server.route)
        if obstacle == .sharedAndFull {
            try await p.store.setCatalogPressure(true)
            await #expect(throws: StorageFailure.outOfSpace) {
                try await client.check(pending, automatic: false, progress: { _ in })
            }
        } else {
            let result = try? await client.check(pending, automatic: false, progress: { _ in })
            #expect(result == (directive == "no-store" ? .onlineOnly : .unchanged))
        }
        arrivals.expectAtLeast(2)
        // This listener serves only the initial GET and its redirect, in order.
        switch server.activity.received {
        case 0: Issue.record("Missing initial policy check GET")
        case 1: Issue.record("Missing redirected policy check GET")
        default: break
        }
        #expect(server.requests.count == 2 && server.requests.last?.fields["if-none-match"] == "\"v1\"")
        #expect(try p.reader.perform(.read).revision == p.first.revision)
        await #expect(throws: ReadingError.restricted) { try await p.manager.open(prepared) }
        let cold = LibraryStore(root: p.space.root, scope: scope, now: { [dates = p.dates] in dates.now })
        let current = try await cold.item(id, permit: p.permit)
        #expect(current.reuse == (directive == "no-store" ? .onlineOnly : .connectionRequired))
        #expect(!current.isPinned && current.title == nil)
        #expect(try files.inventory().bodies.count == (directive == "no-store" ? 0 : 1))
        if obstacle == .sharedAndFull { try await p.store.setCatalogPressure(false) }
        if obstacle == .immutable {
            try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: path)
        }
        _ = try await cold.recover(permit: p.permit)
        let record = try await cold.storedLink(id, permit: p.permit)
        #expect(record.history?.focused[p.first.revision]?.passage.quote == nil)
        #expect(try files.inventory().policies.isEmpty)
    }
}
