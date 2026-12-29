import Foundation
import SQLite3
import Testing
import UnboundFixtures

@testable import UnboundCore

extension LibraryStore {
    /// SQLite returns SQLITE_FULL when AUTOINCREMENT runs out of row IDs.
    /// Use the real VFS and normal catalog connection without filling the volume.
    func setCatalogPressure(_ enabled: Bool) throws {
        let parent = try #require(realpath(files.directory.path, nil))
        defer { free(parent) }
        let path = String(cString: parent) + "/catalog.sqlite"
        var raw: OpaquePointer?
        let status = sqlite3_open_v2(path, &raw, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW, nil)
        defer { if let raw { sqlite3_close(raw) } }
        try #require(status == SQLITE_OK)
        let sql =
            enabled
            ? """
            CREATE TABLE pressure (id INTEGER PRIMARY KEY AUTOINCREMENT, value INTEGER);
            INSERT INTO pressure(id) VALUES(9223372036854775807);
            CREATE TRIGGER reject_document BEFORE INSERT ON objects
            WHEN NEW.kind = \(CatalogKind.document.rawValue)
            BEGIN
                INSERT INTO pressure(value) VALUES(1);
            END;
            """ : "DROP TRIGGER reject_document; DROP TABLE pressure;"
        try #require(sqlite3_exec(raw, sql, nil, nil, nil) == SQLITE_OK)
    }
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func fullCatalogRejectsAPublisherCommitAndKeepsTheLastGoodPinnedVersion(scope: Protection) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    _ = try await p.store.pin(p.first.id, enabled: true, permit: p.permit)
    let server = try await LocalPublisher.start([.manual(.inserted), .manual(.inserted), .manual(.inserted)])
    defer { server.stop() }
    let client = LinkedLibrary(store: p.store, route: server.route)
    let attempt = try await p.store.prepareRefresh(p.first.id, permit: p.permit)
    #expect(try await p.store.item(p.first.id, permit: p.permit).lastFailure == nil)
    try await p.store.setCatalogPressure(true)
    await #expect(throws: StorageFailure.outOfSpace) {
        try await client.check(attempt, automatic: false, progress: { _ in })
    }
    let failed = try await p.store.item(p.first.id, permit: p.permit)
    #expect(!failed.isCheckingPublisher && failed.lastFailure == .interrupted)
    withExtendedLifetime(attempt) {}
    let other = try PublisherURL("https://another.example.com/manual")
    await #expect(throws: StorageFailure.outOfSpace) { try await p.reader.openLink(other, using: client) }
    #expect(try await p.store.linkedDocument(for: other, permit: p.permit) == nil)
    let current = try p.reader.perform(.inspect)
    #expect(current.revision == p.first.revision && current.anchor == SourcePosition(page: 1, offset: 334))
    let cold = LibraryStore(root: p.space.root, scope: scope, now: { [dates = p.dates] in dates.now })
    let recovery = try await cold.recover(permit: p.permit)
    #expect(recovery.orphans == 0 && recovery.stages == 0 && recovery.missing == 0)
    #expect(p.space.files.filter { $0.pathExtension == "body" }.count == 1)
    let pinned = try await cold.item(p.first.id, permit: p.permit)
    #expect(pinned.isPinned && pinned.publisher == p.first.revision && pinned.reuse == .offline)
    let reopened = try await p.manager.openSaved(p.first.id, from: cold)
    #expect(reopened.anchor == current.anchor && reopened.revision == current.revision)
    #expect(server.requests.count == 2)
    try await p.store.setCatalogPressure(false)
    let result = try await client.check(p.first.id, permit: p.permit)
    guard case .candidate = result else {
        Issue.record("Retry did not offer the new version")
        return
    }
    #expect(server.requests.count == 3)
    #expect(try p.reader.perform(.inspect).revision == current.revision)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func fullCatalogKeepsAnInterruptedProgressWarningUntilTheSameEditCanBeRetried(scope: Protection) async throws
{
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    try await p.reader.showPage(2, at: SourcePosition(page: 2, offset: 0))
    let edit = try p.reader.captureProgress(.focusedNavigation)
    try await p.store.setCatalogPressure(true)
    await #expect(throws: StorageFailure.outOfSpace) { try await p.store.save(edit) }
    let report = try await p.store.recover(permit: p.permit)
    #expect(report.interrupted == 1 && report.missing == 0)
    let previous = try await p.store.reopen(p.first.id, permit: p.permit)
    #expect(previous.position == SourcePosition(page: 1, offset: 334))
    try await p.store.setCatalogPressure(false)
    try await p.store.save(edit)
    #expect(try await p.store.recover(permit: p.permit).interrupted == 0)
    let updated = try await p.manager.openSaved(p.first.id, from: p.store)
    #expect(updated.anchor == SourcePosition(page: 2, offset: 0))
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], [true, false]) @MainActor
func fullCatalogCannotReviveAWithdrawnResponseOrItsSavedText(scope: Protection, matching304: Bool)
    async throws
{
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let id = p.first.id
    let a = p.first.revision
    _ = try await p.store.pin(id, enabled: true, permit: p.permit)
    let prepared = try await p.store.reopen(id, permit: p.permit)
    let prior = try await p.store.storedLink(id, permit: p.permit)
    try #require(prior.history?.focused[a]?.passage.quote != nil)
    let attempt = try await p.store.prepareRefresh(id, permit: p.permit)
    p.dates.advance(60)
    try await p.store.setCatalogPressure(true)
    await #expect(throws: StorageFailure.outOfSpace) {
        if matching304 {
            return try await p.store.validateFixture(
                attempt, dates: p.dates, headers: ["Cache-Control": "no-store"])
        }
        return try await p.store.finishOnlineCheck(
            attempt, response: p.dates.response("no-store"),
            bytes: ReferenceManual.pdf(.original))
    }
    #expect(try p.reader.perform(.read).revision == a)
    await #expect(throws: ReadingError.restricted) { try await p.manager.open(prepared) }
    let cold = LibraryStore(root: p.space.root, scope: scope, now: { [dates = p.dates] in dates.now })
    let withdrawn = try await cold.item(id, permit: p.permit)
    #expect(withdrawn.reuse == .onlineOnly && !withdrawn.isPinned && withdrawn.title == nil)
    #expect(!p.space.files.contains { $0.pathExtension == "body" })
    await #expect(throws: ReadingError.restricted) { try await p.manager.openSaved(id, from: cold) }
    try await p.store.setCatalogPressure(false)
    _ = try await cold.recover(permit: p.permit)
    let after = try await cold.storedLink(id, permit: p.permit)
    #expect(after.revisions[a]?.body == nil && after.revisions[a]?.detached == nil)
    #expect(
        after.history?.focused[a]?.passage.quote == nil
            && after.history?.windows[p.reader.id]?.passage.quote == nil)
    #expect(after.history?.focused[a]?.passage.position == SourcePosition(page: 1, offset: 334))
    let snapshots = try p.space.files.map { try Data(contentsOf: $0) }
    #expect(snapshots.allSatisfy { $0.range(of: Data("Compare the two readings".utf8)) == nil })
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], [true, false]) @MainActor
func fullCatalogCannotRestoreOfflineRightsAfterRevalidationBecomesMandatory(
    scope: Protection, matching304: Bool
) async throws {
    for directive in ["no-cache", "max-age=0, must-revalidate"] {
        let p = try await HistoryLibrary(scope)
        defer { p.close() }
        let id = p.first.id
        let a = p.first.revision
        _ = try await p.store.pin(id, enabled: true, permit: p.permit)
        let prepared = try await p.store.reopen(id, permit: p.permit)
        let attempt = try await p.store.prepareRefresh(id, permit: p.permit)
        p.dates.advance(60)
        try await p.store.setCatalogPressure(true)
        await #expect(throws: StorageFailure.outOfSpace) {
            if matching304 {
                return try await p.store.validateFixture(
                    attempt, dates: p.dates, headers: ["Cache-Control": directive])
            }
            let transfer = try await p.store.startResponse(attempt, response: p.dates.response(directive))
            try await p.store.append(ReferenceManual.pdf(.original), to: transfer.ticket)
            return try await p.store.finishResponse(transfer)
        }
        #expect(try p.reader.perform(.read).revision == a)
        await #expect(throws: ReadingError.restricted) { try await p.manager.open(prepared) }
        let cold = LibraryStore(root: p.space.root, scope: scope, now: { [dates = p.dates] in dates.now })
        let limited = try await cold.item(id, permit: p.permit)
        #expect(limited.reuse == .connectionRequired && !limited.isPinned && limited.title == nil)
        #expect(limited.pinRequested && limited.byteCount > 0 && limited.verifiedAt == p.first.verifiedAt)
        await #expect(throws: ReadingError.restricted) { try await p.manager.openSaved(id, from: cold) }
        try await p.store.setCatalogPressure(false)
        _ = try await cold.recover(permit: p.permit)
        let after = try await cold.storedLink(id, permit: p.permit)
        #expect(after.revisions[a]?.body != nil && after.revisions[a]?.detached == nil)
        #expect(
            after.history?.focused[a]?.passage.quote == nil
                && after.history?.windows[p.reader.id]?.passage.quote == nil)
        #expect(after.history?.focused[a]?.passage.position == SourcePosition(page: 1, offset: 334))
        let retry = try await cold.prepareRefresh(id, permit: p.permit)
        #expect(retry.conditions(for: retry.response.effective).isEmpty)
        try await cold.failed(retry, problem: .offline)
        #expect(try await cold.item(id, permit: p.permit).reuse == .connectionRequired)
    }
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func rejectedRefreshReservationIsCollectedOnTheNextAuthorizedRead(scope: Protection) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let id = p.first.id
    let files = ManagedFiles(root: p.space.root, scope: scope)
    let current = try await p.store.prepareRefresh(id, permit: p.permit)
    try await p.store.prepareForReading(permit: p.permit)
    try await p.store.setCatalogPressure(true)
    await #expect(throws: StorageFailure.outOfSpace) {
        try await p.store.prepareRefresh(id, permit: p.permit)
    }
    try await p.store.setCatalogPressure(false)
    try await p.store.prepareForReading(permit: p.permit)
    #expect(try files.inventory().policies == [current.id])
    #expect(try await p.store.validateFixture(current, dates: p.dates) == .unchanged)
    #expect(try files.inventory().policies.isEmpty)
    #expect(try await p.store.item(id, permit: p.permit).reuse == .offline)
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func revalidationRecoveryKeepsTheEffectiveURLForLaterWithdrawal(scope: Protection) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let id = p.first.id
    let a = p.first.revision
    let b = try await p.publish(.inserted, accept: false)
    let effective = try p.dates.response("public").effective
    let earlier = try await p.store.storedLink(id, permit: p.permit)
    try #require(earlier.source != effective && earlier.publisher == b && earlier.defaultRevision == a)
    let attempt = try await p.store.prepareRefresh(id, permit: p.permit)
    p.dates.advance(30)
    let transfer = try await p.store.startResponse(attempt, response: p.dates.response("no-cache"))
    try await p.store.append(ReferenceManual.pdf(.original), to: transfer.ticket)
    try await p.store.setCatalogPressure(true)
    await #expect(throws: StorageFailure.outOfSpace) { try await p.store.finishResponse(transfer) }
    try await p.store.setCatalogPressure(false)
    let cold = LibraryStore(root: p.space.root, scope: scope, now: { [dates = p.dates] in dates.now })
    _ = try await cold.recover(permit: p.permit)
    let repaired = try await cold.storedLink(id, permit: p.permit)
    #expect(repaired.publisher == b && repaired.defaultRevision == a)
    #expect(repaired.revisions[a]?.response.effective == effective)
    #expect(try repaired.revision(a).response.conditions(for: effective).isEmpty)
    #expect(try await cold.item(id, permit: p.permit).reuse == .connectionRequired)
    let next = try await cold.prepareRefresh(id, permit: p.permit)
    p.dates.advance(30)
    #expect(
        try await cold.finishOnlineCheck(
            next, response: p.dates.response("no-store"),
            bytes: ReferenceManual.pdf(.original)) == .onlineOnly)
    let after = try await cold.storedLink(id, permit: p.permit)
    #expect(after.revisions[a]?.body == nil && after.revisions[a]?.detached == nil)
    #expect(after.revisions[b]?.body != nil)
    #expect(try await cold.item(id, permit: p.permit).reuse == .onlineOnly)
    #expect(p.space.files.filter { $0.pathExtension == "body" }.count == 1)
    #expect(try p.reader.perform(.read).revision == a)
}
