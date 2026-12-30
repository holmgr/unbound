import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

private enum ComparisonChange: CaseIterable, Sendable {
    case close, replace, differentStore, lock, expired, secondReader, stillActive
}

@Test(.libraryFixture, arguments: ComparisonChange.allCases) @MainActor
private func aConditionalWithdrawalRechecksEachMatchingWindow(_ change: ComparisonChange) async throws {
    let scope: Protection = .protected
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let time = FixtureWindowClock()
    let shown = WindowSession(scope: scope, authenticator: p.owner)
    let policy = WindowProtection(session: shown, clock: time, visible: { true }, cover: {})
    let protection = try #require(policy)
    defer { shown.close() }
    await protection.unlock()?.value
    let id = p.first.id
    let original = p.first.revision
    let other = LibraryStore(root: p.space.root, scope: scope, now: { [dates = p.dates] in dates.now })
    try await shown.openSaved(id, from: change == .differentStore ? other : p.store)
    let second = WindowSession(scope: scope, authenticator: p.owner)
    defer { second.close() }
    if change == .secondReader {
        try await second.unlock()
        try await second.openSaved(id, from: p.store)
    }
    let first = try await p.store.prepareRefresh(id, permit: p.permit)
    defer { first.activity.finish() }
    _ = try await p.store.validateFixture(first, dates: p.dates, headers: ["Cache-Control": "no-store"])
    let renewed = try await p.publish(.original)
    try #require(renewed != original)
    let check = try await p.store.prepareRefresh(id, permit: p.permit)
    defer { check.activity.finish() }
    switch change {
    case .close: shown.close()
    case .replace: _ = try await shown.open(OpenPDF(data: ReferenceManual.pdf(.inserted)))
    case .lock, .secondReader: shown.lock()
    case .expired: time.advance(.seconds(300), deliver: false)
    case .stillActive: time.advance(.seconds(299), deliver: false)
    case .differentStore: break
    }

    p.dates.advance(60)
    let result = try await p.store.validateFixture(
        check, dates: p.dates, headers: ["Cache-Control": "no-store"])
    #expect(result == .onlineOnly)
    let record = try await other.storedLink(id, permit: p.permit)
    let matched = change == .secondReader || change == .stillActive
    #expect(record.onlineMatches == (matched ? [renewed, original] : [renewed]))
    #expect(record.hasOnlineUpdate(for: original) == !matched)
    #expect(record.publisher == renewed && !record.hasOnlineUpdate(for: renewed))
    #expect(
        record.revisions.values.allSatisfy {
            $0.body == nil && $0.detached == nil && !$0.response.policy.allowsStorage
        })
    #expect(!p.space.files.contains { $0.pathExtension == "body" })
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func aFreshResponseCannotInheritTheConditionalDisplayComparison(scope: Protection) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let id = p.first.id
    try await p.manager.openSaved(id, from: p.store)
    let first = try await p.store.prepareRefresh(id, permit: p.permit)
    defer { first.activity.finish() }
    _ = try await p.store.validateFixture(first, dates: p.dates, headers: ["Cache-Control": "no-store"])
    let renewed = try await p.publish(.original)
    let check = try await p.store.prepareRefresh(id, permit: p.permit)
    defer { check.activity.finish() }
    let prior = try #require(check.conditionalDisplay)
    try #require(prior.matches.compactMap(\.currentRevision) == [p.first.revision])
    p.dates.advance(60)
    _ = try await p.store.finishOnlineCheck(
        check, response: p.dates.response("no-store"), bytes: ReferenceManual.pdf(.inserted))
    let changed = try await p.store.storedLink(id, permit: p.permit)
    #expect(changed.onlineMatches == nil)
    #expect(changed.hasOnlineUpdate(for: p.first.revision) && changed.hasOnlineUpdate(for: renewed))
    #expect(changed.revisions[renewed]?.body?.id == prior.body)
    #expect(changed.revisions[p.first.revision]?.body == nil)
}
