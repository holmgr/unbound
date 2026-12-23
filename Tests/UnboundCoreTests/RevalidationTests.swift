import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

extension LibraryStore {
    func validateFixture(
        _ attempt: RefreshAttempt, dates: TestDates, headers: [String: String] = [:],
        sent: [String: String]? = nil
    ) throws -> RefreshResult {
        let target = attempt.response.effective
        return try notModified(
            attempt, at: target, sent: sent ?? attempt.conditions(for: target), headers: headers,
            requested: dates.now, received: dates.now)
    }
}

@Test(.libraryFixture) @MainActor
func revalidationOfPublisherBLeavesDefaultAAndTheOriginalBodyAlone() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    let permit = try reader.permit()
    let first = try await store.saveTestManual(.original, response: dates.response("public"), permit: permit)
        .item
    dates.advance(60)
    _ = try await store.refreshManual(
        first.id, .inserted, response: dates.response("public", etag: "\"b\""), permit: permit)
    let attempt = try await store.prepareRefresh(first.id, permit: permit)
    let bodies = Set(space.files.filter { $0.pathExtension == "body" })
    dates.advance(60)
    #expect(try await store.validateFixture(attempt, dates: dates, sent: [:]) == .retryUnconditionally)
    #expect(
        try await store.validateFixture(attempt, dates: dates, headers: ["ETag": "\"c\""])
            == .retryUnconditionally)
    #expect(try await store.item(first.id, permit: permit).publisherVerifiedAt != dates.now)
    #expect(
        try await store.validateFixture(attempt, dates: dates, headers: ["Cache-Control": "max-age=300"])
            == .unchanged)
    let item = try await store.item(first.id, permit: permit)
    #expect(item.publisherVerifiedAt == dates.now)
    #expect(item.verifiedAt == first.verifiedAt)
    #expect(item.revision == first.revision && item.publisher == attempt.publisher)
    #expect(Set(space.files.filter { $0.pathExtension == "body" }) == bodies)
    await #expect(throws: ReadingError.stale) { try await store.validateFixture(attempt, dates: dates) }
    reader.close()
}

@Test(.libraryFixture) @MainActor
func validationCannotRefreshADeletedOrCorruptBody() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    let permit = try reader.permit()
    let first = try await store.saveTestManual(.original, response: dates.response("public"), permit: permit)
        .item
    let body = try #require(space.files.first { $0.pathExtension == "body" })
    let attempt = try await store.prepareRefresh(first.id, permit: permit)
    dates.advance(300)
    try Data([2]).write(to: body)
    #expect(try await store.validateFixture(attempt, dates: dates) == .retryUnconditionally)
    try FileManager.default.removeItem(at: body)
    #expect(try await store.validateFixture(attempt, dates: dates) == .retryUnconditionally)
    #expect(try await store.item(first.id, permit: permit).verifiedAt == first.verifiedAt)
    reader.close()
}

@Test(.libraryFixture) @MainActor
func restrictive304ImmediatelyPurgesPinnedBytesAndQuotesWhilePreservingCurrentView() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let store = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    let reader = WindowSession(scope: .ordinary)
    let permit = try reader.permit()
    let first = try await store.saveTestManual(.original, response: dates.response("public"), permit: permit)
        .item
    let id = first.id
    _ = try await store.pin(id, enabled: true, permit: permit)
    try await reader.openSaved(id, from: store)
    let position = SourcePosition(page: 1, offset: 334)
    try await reader.showPage(1, at: position)
    try await store.save(reader.captureProgress(.focusedNavigation))
    let pending = try await store.reopen(id, permit: permit)
    let attempt = try await store.prepareRefresh(id, permit: permit)
    dates.advance(5)
    let result = try await store.validateFixture(
        attempt, dates: dates, headers: ["Cache-Control": "no-store"])
    #expect(result == .onlineOnly)
    #expect(try reader.perform(.read).anchor == position)
    let current = try await store.item(id, permit: permit)
    #expect(!current.isPinned && current.title == nil && current.reuse == .onlineOnly)
    #expect(current.byteCount == 0)
    #expect(!space.files.contains { $0.pathExtension == "body" })
    let snapshots = try space.files.map { try Data(contentsOf: $0) }
    #expect(snapshots.allSatisfy { $0.range(of: Data("Compare the two readings".utf8)) == nil })
    await #expect(throws: ReadingError.restricted) { try await reader.open(pending) }
    await #expect(throws: ReadingError.restricted) {
        try await store.save(reader.captureProgress(.focusedNavigation))
    }
    let cold = LibraryStore(root: space.root, scope: .ordinary, now: { dates.now })
    await #expect(throws: ReadingError.restricted) { try await reader.openSaved(id, from: cold) }
    await #expect(throws: ReadingError.restricted) { try await cold.pin(id, enabled: true, permit: permit) }
    #expect(
        try await cold.prepareRefresh(id, permit: permit).conditions(for: attempt.response.effective).isEmpty)
    reader.close()
}
