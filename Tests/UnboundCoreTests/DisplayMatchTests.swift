import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], [true, false]) @MainActor
func withdrawnMatchesRequireALiveWindowAtThePolicyWrite(scope: Protection, anotherView: Bool) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let id = p.first.id
    let original = p.first.revision
    let copy = try await p.store.storedLink(id, permit: p.permit).revision(original)
    let receipt = try #require(copy.body)
    let bytes = try p.reader.originalBytes(for: original)
    let other = WindowSession(scope: scope, authenticator: p.owner)
    defer { other.close() }
    if anotherView {
        if scope == .protected { try await other.unlock() }
        try await other.openSaved(id, from: p.store)
    }

    let first = try await p.store.prepareRefresh(id, permit: p.permit)
    defer { first.activity.finish() }
    _ = try await p.store.finishOnlineCheck(first, response: p.dates.response("no-store"), bytes: bytes)
    let next = try await p.store.prepareRefresh(id, permit: p.permit)
    defer { next.activity.finish() }
    let matches = try await p.store.changes.displayedMatches(next, comparing: .response(bytes), in: p.store)
    try #require(
        matches.compactMap(\.currentRevision) == Array(repeating: original, count: anotherView ? 2 : 1))
    // Comparison and the writer run on different executors. The first
    // window can go away while another comparison or the writer is queued.
    if scope == .protected { p.reader.lock() } else { p.reader.close() }
    _ = try await p.store.finishRestricted(
        next, verified: p.dates.now, match: .bytes(copy.response.effective, receipt.digest, bytes.count),
        displayed: matches)
    let after = try await p.store.storedLink(id, permit: p.permit)
    #expect(after.onlineMatches == (anotherView ? [original] : nil))
    #expect(after.hasOnlineUpdate(for: original) == !anotherView)
    #expect(after.revisions[original]?.body == nil && after.revisions[original]?.detached == nil)
}
