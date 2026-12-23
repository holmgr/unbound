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

@Test(arguments: [Protection.ordinary, .protected]) @MainActor
func fullCatalogRejectsAPublisherCommitAndKeepsTheLastGoodPinnedVersion(scope: Protection) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    _ = try await p.store.pin(p.first.id, enabled: true, permit: p.permit)
    let server = try await LocalPublisher.start([.manual(.inserted), .manual(.inserted), .manual(.inserted)])
    defer { server.stop() }
    let client = LinkedLibrary(store: p.store, route: server.route)
    let attempt = try await p.store.prepareRefresh(p.first.id, permit: p.permit)
    try await p.store.setCatalogPressure(true)
    await #expect(throws: StorageFailure.outOfSpace) {
        try await client.check(attempt, automatic: false, progress: { _ in })
    }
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

@Test(arguments: [Protection.ordinary, .protected]) @MainActor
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
