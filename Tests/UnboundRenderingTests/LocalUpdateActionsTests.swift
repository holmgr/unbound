import CryptoKit
import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore
@testable import UnboundRendering

@MainActor private final class UpdateOwner: SessionAuthenticating {
    let key = SymmetricKey(size: .bits256)
    func authenticate() async throws -> SymmetricKey { key }
    func cancel() {}
}

private enum NextReview: CaseIterable { case newOffer, sameCoordinates, sameOffer }

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], NextReview.allCases)
@MainActor private func retainedLocalUpdateAnswersCannotCommitAnotherReview(
    scope: Protection, next: NextReview
) async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appending(component: "Gauge.pdf")
    let store = LibraryStore(root: root.appending(component: "Library"), scope: scope)
    let session = WindowSession(scope: scope, authenticator: UpdateOwner())
    if scope == .protected { try await session.unlock() }
    let reader = ReaderWindow(session: session, store: store)
    defer { reader.close() }
    reader.checkFocus { true }
    try ReferenceManual.pdf(.original).write(to: file)
    await reader.openFile(file).value
    try await reader.display.go(to: 1)
    try await #require(reader.remember()).value
    try #require(await reader.finishWrites())
    let initial = try #require(reader.display.reading)
    let access = try #require(session.installedFileGeneration)
    try ReferenceManual.pdf(.duplicated).write(to: file)
    try await #require(reader.changes.check()).value
    let offered = reader.localUpdateActions
    try #require(offered.accept(.beginning) == nil)
    try await #require(offered.accept()).value
    offered.later()
    let first = try #require(reader.changes.offer?.id)
    let second = SourcePosition(page: 2, offset: initial.anchor.offset)
    let question = LocalReview.Notice.choose(.ambiguous([initial.anchor, second]))
    try #require(reader.changes.notice == question)
    let resolution: RevisionResolution = next == .newOffer ? .beginning : .match(second)
    let actions = reader.localUpdateActions
    try #require(actions.accept() == nil)
    try #require(actions.accept(.match(SourcePosition(page: 0, offset: 0))) == nil)
    let answer = { actions.accept(resolution) }

    if next != .sameOffer {
        let revision: ReferenceManual = next == .newOffer ? .inserted : .duplicated
        try ReferenceManual.pdf(revision, sentinel: UUID()).write(to: file)
        try await #require(reader.changes.check()).value
        try #require(reader.changes.notice == .available && reader.changes.offer?.id != first)
    }
    if next != .newOffer {
        try await #require(reader.acceptChange()).value
        try #require(reader.changes.notice == question)
    }
    let latest = try #require(reader.changes.offer?.id)
    try #require((first == latest) == (next == .sameOffer))
    let late = answer()
    #expect(late == nil)
    await late?.value
    try #require(await reader.finishWrites())
    let fresh = LibraryStore(root: store.root, scope: scope)
    let saved = try await fresh.localFile(initial.document, permit: session.permit())
    #expect(saved.current == initial.revision && saved.access == access)
    #expect(saved.history.windows[session.id]?.revision == initial.revision)
    #expect(saved.history.windows[session.id]?.passage.position == initial.anchor)
    #expect(reader.display.reading?.revision == initial.revision && reader.problem == nil)
    try #require(reader.changes.offer?.id == latest)

    // Rechecking identical bytes must leave a current choice usable.
    let current: RevisionResolution = next == .newOffer ? .automatic : .match(second)
    let latestActions = reader.localUpdateActions
    try await #require(reader.changes.check()).value
    try await #require(latestActions.accept(current)).value
    #expect(reader.display.reading?.revision == latest && reader.display.reading?.anchor.page == 2)
}

@Test(.readerFixture) @MainActor
func retainedLocalUpdateActionsCannotCrossPrivateUnlock() async throws {
    let file = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString + ".pdf")
    defer { try? FileManager.default.removeItem(at: file) }
    let session = WindowSession(scope: .protected, authenticator: UpdateOwner())
    let clock = FixtureWindowClock()
    let controller = WindowProtection(session: session, clock: clock, visible: { true }, cover: {})
    let protection = try #require(controller)
    let reader = ReaderWindow(session: session)
    defer { reader.close() }
    func present() async throws {
        await protection.unlock()?.value
        try ReferenceManual.pdf(.original).write(to: file)
        await reader.openFile(file).value
        try await reader.display.go(to: 1)
        try ReferenceManual.pdf(.duplicated).write(to: file)
        try await #require(reader.changes.check()).value
        try #require(reader.changes.notice == .available)
    }
    try await present()
    let offered = reader.localUpdateActions
    let view = { offered.accept() }
    try await #require(view()).value
    let question = reader.changes.notice
    guard case .choose(.ambiguous(let points)) = question, let target = points.last else {
        throw ReadingError.invalidPosition
    }
    let actions = reader.localUpdateActions
    let choose = { actions.accept(.match(target)) }
    let later = actions.later
    clock.advance(.seconds(300), deliver: false)
    let expired = reader.localUpdateActions
    #expect(reader.changes.notice == .none)
    #expect(!session.isLocked && protection.state == .unlocked)
    #expect(choose() == nil)
    later()
    protection.lock()
    try #require(view() == nil && choose() == nil)
    try await present()
    let original = try #require(reader.display.reading?.revision)
    #expect(expired.accept() == nil)
    let lateView = view()
    #expect(lateView == nil)
    await lateView?.value
    try await #require(reader.acceptChange()).value
    try #require(reader.changes.notice == question)
    later()
    try #require(reader.changes.notice == question)
    let lateMatch = choose()
    #expect(lateMatch == nil)
    await lateMatch?.value
    try #require(reader.changes.notice == question && reader.display.reading?.revision == original)
    let current = reader.localUpdateActions
    let pending = try #require(current.accept(.match(target)))
    reader.cancelOpen()
    await pending.value
    #expect(current.accept(.match(target)) == nil)
    try #require(reader.changes.notice == question && !reader.isOpening)
    try await #require(reader.localUpdateActions.accept(.match(target))).value
    #expect(reader.display.reading?.anchor == target && reader.display.reading?.revision != original)
}
