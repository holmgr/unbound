import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func stylesAtTheReturningPassageSurviveEverySaveOrder(scope: Protection) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let id = p.first.id
    let revision = p.first.revision
    let initial = try await p.manager.openSaved(id, from: p.store)
    let target = initial.anchor
    let original = try await p.store.storedLink(id, permit: p.permit)
    let base = try #require(original.history)
    try #require(base.focused[revision]?.passage.position == target)

    try await p.reader.showPage(2)
    let away = try p.reader.captureProgress(.focusedNavigation)
    try await p.reader.showPage(target.page, at: target)
    let back = try p.reader.captureProgress(.focusedNavigation)
    var selected = initial.style
    selected.pointSize = 23
    try p.manager.perform(.style(selected))
    try p.manager.perform(.mode(.original))
    let changed = try p.manager.captureProgress(.focusedPreferences)
    try await p.manager.showPage(3)
    let viewport = try p.manager.captureProgress(.restoreWindow)
    let edits = [away, back, changed]
    for order in [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]] {
        var history = base
        for index in order {
            history.record(edits[index], allowText: false)
            if index == 2 { history.record(viewport, allowText: false) }
            history = try JSONDecoder().decode(ReadingHistory.self, from: JSONEncoder().encode(history))
        }
        let shared = try #require(history.focused[revision])
        #expect(shared.passage.position == target && shared.order == back.record.order)
        #expect(shared.style == selected && shared.mode == .original)
        #expect(history.windows[p.reader.id]?.style == initial.style)
        #expect(history.windows[p.manager.id]?.passage.position == viewport.record.passage.position)
        history.record(changed, allowText: false)
        #expect(history.focused[revision]?.style == selected)
        #expect(history.windows[p.manager.id]?.passage.position == viewport.record.passage.position)
    }
}

@Test(.libraryFixture, arguments: [Protection.ordinary, .protected], [false, true]) @MainActor
func deferredPreferencesExpireAtNavigationOrWithdrawal(scope: Protection, withdraw: Bool) async throws {
    let p = try await HistoryLibrary(scope)
    defer { p.close() }
    let id = p.first.id
    let revision = p.first.revision
    let initial = try await p.manager.openSaved(id, from: p.store)
    let target = SourcePosition(page: initial.anchor.page, offset: initial.anchor.offset + 1)
    let jump = InputOrder(.focusedNavigation, revision: revision)
    let unrelated = InputOrder(.focusedNavigation, revision: UUID())
    defer { withExtendedLifetime(unrelated) {} }
    try await p.manager.showPage(target.page, at: target)
    var selected = initial.style
    selected.pointSize = 23
    try p.manager.perform(.style(selected))
    try await p.store.save(p.manager.captureProgress(.focusedPreferences))
    selected.pointSize = 24
    try p.manager.perform(.style(selected))
    try await p.store.save(p.manager.captureProgress(.focusedPreferences))
    let peer = LibraryStore(root: p.space.root, scope: scope, now: { [dates = p.dates] in dates.now })
    let before = try await peer.storedLink(id, permit: p.permit)
    try #require(before.history?.pendingPreferences?[revision]?.count == 1)
    #expect(before.history?.focused[revision]?.passage.position == initial.anchor)
    #expect(before.history?.focused[revision]?.style == initial.style)

    if withdraw {
        let attempt = try await p.store.prepareRefresh(id, permit: p.permit)
        defer { attempt.activity.finish() }
        _ = try await p.store.validateFixture(attempt, dates: p.dates, headers: ["Cache-Control": "no-store"])
    } else {
        try await p.reader.showPage(target.page, at: target)
        let late = try p.reader.captureProgress(.focusedNavigation, order: jump)
        try await peer.save(late)
        try await peer.save(late)
    }
    let after = try await p.store.storedLink(id, permit: p.permit)
    if withdraw {
        #expect(after.history?.pendingPreferences == nil)
        #expect(after.revisions[revision]?.body == nil)
    } else {
        #expect(after.history?.pendingPreferences == nil)
        #expect(after.history?.focused[revision]?.order.focusedOrder == jump.focusedOrder)
        #expect(
            before.history?.pendingPreferences?[revision]?[target]?.throughNavigation == jump.focusedOrder)
    }
    #expect(after.history?.focused[revision]?.style == (withdraw ? initial.style : selected))
    #expect(after.history?.focused[revision]?.passage.position == (withdraw ? initial.anchor : target))
    #expect(after.history?.windows[p.reader.id]?.style == initial.style)
    #expect(after.history?.windows[p.manager.id]?.style == selected)
}
