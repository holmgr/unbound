import CryptoKit
import Foundation
import Testing
import UnboundFixtures
import UnboundRendering

@testable import UnboundCore

@MainActor private final class SavedOwner: SessionAuthenticating {
    let key = SymmetricKey(size: .bits256)
    func authenticate() async throws -> SymmetricKey { key }
    func cancel() {}
}

@MainActor private final class SavedReviewFixture {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let file: URL
    let store: LibraryStore
    let document: UUID
    let reader: ReaderWindow
    let revision: UUID

    init(_ scope: Protection = .ordinary) async throws {
        file = directory.appending(component: "Gauge.pdf")
        store = LibraryStore(root: directory.appending(component: "Library"), scope: scope)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        try ReferenceManual.pdf(.original).write(to: file)
        let owner = SavedOwner()
        let writer = ReaderWindow(session: WindowSession(scope: scope, authenticator: owner), store: store)
        if scope == .protected { try await writer.session.unlock() }
        await writer.openFile(file).value
        try await writer.display.go(to: 1)
        await writer.remember()?.value
        let saved = writer.display.progress.document
        document = try #require(saved)
        let first = writer.display.reading?.revision
        revision = try #require(first)
        let session = WindowSession(scope: scope, id: writer.session.id, authenticator: owner)
        writer.close()
        if scope == .protected { try await session.unlock() }
        reader = ReaderWindow(session: session, store: store)
    }

    func finish() {
        reader.close()
        try? FileManager.default.removeItem(at: directory)
    }
}

@Test @MainActor
func readerSavedChangeAsksAgainIfTheOfferChangesAndResumesOnlyAfterConsent() async throws {
    let f = try await SavedReviewFixture()
    defer { f.finish() }
    let reader = f.reader
    try ReferenceManual.pdf(.inserted).write(to: f.file)
    await reader.restoreWindow(reader.session.id)?.value
    #expect(reader.savedChange == .available && reader.problem == .changed)
    #expect(reader.relinkTarget == f.document && reader.display.reading == nil)
    try ReferenceManual.pdf(.duplicated).write(to: f.file)
    await reader.acceptSavedChange()?.value
    #expect(reader.savedChange == .superseded && reader.display.reading == nil)
    await reader.acceptSavedChange()?.value
    guard case .choose(.ambiguous(let points)) = reader.savedChange, let last = points.last else {
        Issue.record("Missing passage choices on a restored reader")
        return
    }
    #expect(reader.display.reading == nil && reader.canRetry && !reader.isOpening)
    await reader.acceptSavedChange(.match(last))?.value
    #expect(reader.savedChange == nil && reader.problem == nil && !reader.canRetry)
    #expect(reader.display.reading?.anchor == last && reader.display.reading?.revision != f.revision)
    #expect(reader.display.progress.document == f.document && reader.display.progress.status == .saved)
    #expect(reader.changes.isMonitoring && reader.acceptSavedChange() == nil)
    let fresh = ReaderWindow(session: WindowSession(scope: .ordinary), store: f.store)
    defer { fresh.close() }
    await fresh.reopenLocal(f.document).value
    #expect(fresh.display.reading?.anchor == last)
}

@Test @MainActor
func readerSavedChangeDirectSelectionDistinguishesAChangedFileFromAnUnrelatedRelink() async throws {
    let f = try await SavedReviewFixture()
    defer { f.finish() }
    let reader = f.reader
    let other = f.directory.appending(component: "Other.pdf")
    let replacement = ReferenceManual.pdf(.inserted)
    try replacement.write(to: other)
    await reader.openFile(other).value
    let original = try #require(reader.display.reading?.revision)
    try replacement.write(to: f.file, options: .atomic)
    await reader.openFile(f.file).value
    #expect(reader.savedChange == .available && reader.relinkTarget == f.document)
    #expect(reader.display.reading?.revision == original)
    await reader.relink(f.document, to: other)?.value
    #expect(reader.savedChange == nil && reader.problem == .differentFile)
    await reader.relink(f.document, to: f.file)?.value
    #expect(reader.savedChange == .available)
    reader.dismissProblem()
    #expect(reader.acceptSavedChange() == nil && reader.relinkTarget == nil)
    await reader.openFile(f.file).value
    await reader.acceptSavedChange()?.value
    #expect(reader.problem == nil && reader.display.progress.document == f.document)
    #expect(reader.display.reading?.anchor.page == 2 && reader.changes.isMonitoring)
}

@Test @MainActor
func readerSavedChangeDropsTheOfferAndAllChoicesOnPrivateLock() async throws {
    let f = try await SavedReviewFixture(.protected)
    defer { f.finish() }
    let reader = f.reader
    try ReferenceManual.pdf(.deleted).write(to: f.file)
    await reader.reopenLocal(f.document).value
    let ready = reader.savedChange == .available
    #expect(ready)
    await reader.acceptSavedChange()?.value
    guard case .choose(.missing) = reader.savedChange else {
        Issue.record("Missing decision for an absent passage")
        return
    }
    reader.session.lock()
    let cleared =
        reader.savedChange == nil && reader.relinkTarget == nil && !reader.canRetry
        && reader.acceptSavedChange() == nil
    #expect(cleared)
    try await reader.session.unlock()
    let denied = reader.acceptSavedChange() == nil && reader.display.reading == nil
    #expect(denied)
}

@Test @MainActor
func turningAPageAfterAcceptingASavedChangeShowsNoError() async throws {
    let f = try await SavedReviewFixture()
    defer { f.finish() }
    let reader = f.reader
    try ReferenceManual.pdf(.inserted).write(to: f.file)
    await reader.restoreWindow(reader.session.id)?.value
    try #require(reader.savedChange == .available)
    let gate = ExtractionGate()
    defer { gate.release() }
    gate.closeOnNextSlice(of: reader.display)
    let accepting = try #require(reader.acceptSavedChange())
    let end = ContinuousClock.now.advanced(by: .seconds(10))
    while reader.display.slice == nil {
        try #require(ContinuousClock.now < end)
        try await Task.sleep(for: .milliseconds(1))
    }
    try #require(reader.display.isExpanding && !reader.isOpening)
    let turn = Task { try await reader.display.go(to: 0) }
    for _ in 0..<20 { await Task.yield() }
    gate.release()
    await accepting.value
    try await turn.value
    #expect(reader.problem == nil && reader.changes.isMonitoring)
    #expect(reader.display.reading?.anchor.page == 0)
}

@Test(.readerFixture) @MainActor
func savedReviewRejectsAnExpiredRollbackBeforeOpeningOrReconnecting() async throws {
    let fixture = try await SavedReader(
        [
            .init(
                200, headers: ["Cache-Control": "max-age=30, must-revalidate", "ETag": "\"b\""],
                body: ReferenceManual.pdf(.inserted))
        ],
        policy: "max-age=120, must-revalidate")
    defer { fixture.close() }
    _ = try await fixture.expireDefault(online: false)
    let reader = try await fixture.cold()
    defer { reader.close() }
    await reader.restoreWindow(fixture.window)?.value
    let offer = try #require(reader.savedUpdate)
    fixture.clock.withLock { $0?.addTimeInterval(60) }
    #expect(reader.savedUpdate == nil && reader.savedChange == nil)
    await reader.acceptSavedUpdate(offer)?.value
    #expect(reader.display.reading == nil && reader.savedChange == nil && reader.savedUpdate == nil)
    #expect(reader.problem == .previousVersion && reader.canRetry)
    #expect(reader.acceptSavedUpdate(offer) == nil && fixture.server.requests.count == 2)
    await reader.retry()?.value
    #expect(reader.problem == .publisher(.restricted) && reader.savedUpdate == nil)
    #expect(fixture.server.requests.count == 2)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [true, false]) @MainActor
func offlineReviewResumesOnlyThisWindowsDepartureWithoutConnecting(
    scope: Protection, choosing: Bool
) async throws {
    let fixture = try await SavedReader(
        [
            .init(
                200, headers: ["Cache-Control": "max-age=30, must-revalidate", "ETag": "\"b\""],
                body: ReferenceManual.pdf(.inserted))
        ],
        scope: scope, policy: "public")
    defer { fixture.close() }
    let first = try await fixture.expireDefault(online: false)
    let reader = try await fixture.cold()
    defer { reader.close() }
    await reader.restoreWindow(fixture.window)?.value
    let original = try #require(reader.savedUpdate)
    try #require(original.isPreviousVersion && original.hasPreviousPosition)
    let peer = try await fixture.cold(UUID())
    defer { peer.close() }
    await peer.reopenLinked(first.document)?.value
    let other = try #require(peer.savedUpdate)
    #expect(other.id == original.id && !other.hasPreviousPosition)
    #expect(peer.acceptSavedUpdate(other, resolution: .previousPosition) == nil)
    #expect(peer.acceptSavedUpdate(original, resolution: .previousPosition) == nil)
    if scope == .protected {
        reader.session.lock()
        try await reader.session.unlock()
    } else {
        reader.cancelSavedUpdate(original)
    }
    await reader.restoreWindow(fixture.window)?.value
    #expect(reader.acceptSavedUpdate(original, resolution: .previousPosition) == nil)
    let current = try #require(reader.savedUpdate)
    if choosing {
        await reader.acceptSavedUpdate(current)?.value
        guard case .choose = reader.savedChange else {
            Issue.record("Missing passage choice for the previous version")
            return
        }
    }
    let resume = try #require(reader.acceptSavedUpdate(current, resolution: .previousPosition))
    await resume.value
    let reading = try #require(reader.display.reading)
    #expect(reading.revision == first.revision && reading.anchor == SourcePosition(page: 1, offset: 334))
    #expect(reader.acceptSavedUpdate(current, resolution: .previousPosition) == nil)
    #expect(fixture.server.requests.count == 2)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [true, false]) @MainActor
func offlineReviewFindsTheNextEligibleCopyWhenTheOfferedVersionExpires(
    scope: Protection, publisherUpdate: Bool
) async throws {
    func reply(_ revision: ReferenceManual, age: Int, tag: String) -> LocalPublisher.Reply {
        .init(
            200, headers: ["Cache-Control": "max-age=\(age), must-revalidate", "ETag": "\"\(tag)\""],
            body: ReferenceManual.pdf(revision))
    }
    let fixture = try await SavedReader(
        [
            reply(.inserted, age: publisherUpdate ? 30 : 120, tag: "b"),
            reply(.deleted, age: publisherUpdate ? 120 : 30, tag: "c"),
        ],
        scope: scope, policy: "public")
    defer { fixture.close() }
    fixture.clock.withLock { $0 = Date() }
    let first = try await fixture.save()
    let second: RevisionChoice
    let third: RevisionChoice
    do {
        let writer = try await fixture.cold()
        defer { writer.close() }
        await writer.restoreWindow(fixture.window)?.value
        await writer.link.inspect()?.value
        await writer.link.check()?.value
        second = try #require(writer.versions.update)
        await writer.acceptUpdate(second)?.value
        try #require(writer.display.reading?.revision == second.id && writer.versions.update == nil)
        try #require(await writer.finishWrites())
        await writer.link.inspect()?.value
        await writer.link.check()?.value
        third = try #require(writer.versions.update)
        if !publisherUpdate {
            await writer.acceptUpdate(third)?.value
            if writer.versions.match != nil {
                await writer.acceptUpdate(third, resolution: .beginning)?.value
            }
            try #require(writer.display.reading?.revision == third.id)
            try #require(await writer.finishWrites())
        }
    }
    fixture.clock.withLock { $0?.addTimeInterval(60) }
    let reader = try await fixture.cold()
    defer { reader.close() }
    await reader.restoreWindow(fixture.window)?.value
    let expiring = try #require(reader.savedUpdate)
    try #require(expiring.id == (publisherUpdate ? third.id : second.id))
    await reader.monitorSavedAvailability { [clock = fixture.clock] remaining in
        try #require(remaining == 60)
        clock.withLock { $0?.addTimeInterval(remaining) }
    }
    let refreshed = try #require(reader.savedUpdate)
    if publisherUpdate {
        #expect(refreshed.id == third.id && refreshed.reuse == .connectionRequired)
    }
    let previous = try #require(publisherUpdate ? refreshed.previousVersion : refreshed)
    #expect(previous.id == first.revision && previous.isPreviousVersion)
    #expect(reader.display.reading == nil && reader.acceptSavedUpdate(expiring) == nil)
    await reader.acceptSavedUpdate(previous, resolution: .previousPosition)?.value
    #expect(reader.display.reading?.revision == first.revision)
    #expect(fixture.server.requests.count == 3)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [true, false]) @MainActor
func offlineReviewStopsPromisingAccessAtTheDeadlineOrBeforeVerification(
    scope: Protection, backwards: Bool
) async throws {
    let fixture = try await SavedReader(
        [
            .init(
                200, headers: ["Cache-Control": "max-age=30, must-revalidate", "ETag": "\"b\""],
                body: ReferenceManual.pdf(.inserted))
        ],
        scope: scope, policy: "max-age=120, must-revalidate")
    defer { fixture.close() }
    _ = try await fixture.expireDefault(online: false)
    let reader = try await fixture.cold()
    defer { reader.close() }
    await reader.restoreWindow(fixture.window)?.value
    let offer = try #require(reader.savedUpdate)
    await reader.monitorSavedAvailability { _ in throw CancellationError() }
    #expect(reader.savedUpdate?.id == offer.id)
    await reader.monitorSavedAvailability { [clock = fixture.clock] remaining in
        try #require(remaining == 60)
        clock.withLock { $0?.addTimeInterval(backwards ? -61 : remaining) }
        await MainActor.run {
            #expect(reader.savedUpdate == nil && reader.savedChange == nil)
            #expect(reader.problem == nil && reader.reconnectHost == nil && !reader.canRetry)
            #expect(reader.reconnectInstead(of: offer) == nil)
        }
    }
    #expect(reader.savedUpdate == nil && reader.savedChange == nil)
    #expect(reader.problem == .publisher(.restricted) && reader.canRetry)
    #expect(reader.acceptSavedUpdate(offer) == nil && reader.reconnectInstead(of: offer) == nil)
    #expect(reader.display.reading == nil && fixture.server.requests.count == 2)
}

@Test(.readerFixture, arguments: [true, false]) @MainActor
func savedRecoveryWithdrawsPrivateOffersBeforeTheIdleAlarm(online: Bool) async throws {
    var replies: [LocalPublisher.Reply] = [
        .init(
            200, headers: ["Cache-Control": "max-age=30, must-revalidate", "ETag": "\"b\""],
            body: ReferenceManual.pdf(.inserted))
    ]
    if online {
        replies.append(
            .init(200, headers: ["Cache-Control": "no-store"], body: ReferenceManual.pdf(.deleted)))
    }
    let fixture = try await SavedReader(replies, scope: .protected, policy: "public")
    defer { fixture.close() }
    _ = try await fixture.expireDefault(online: online)
    let reader = try await fixture.cold()
    defer { reader.close() }
    reader.session.lock()
    let clock = FixtureWindowClock()
    let controller = WindowProtection(session: reader.session, clock: clock, visible: { true }, cover: {})
    let protection = try #require(controller)
    await protection.unlock()?.value
    await reader.restoreWindow(fixture.window)?.value
    let offer = try #require(reader.savedUpdate)
    clock.advance(.seconds(299), deliver: false)
    let presented = reader.reconnectHost != nil && reader.savedChange != nil && reader.savedUpdate != nil
    try #require(presented && reader.problem != nil && reader.canRetry == !online)
    try #require((reader.savedOnline != nil) == online)

    // Read every cached field before a command or the alarm can trigger lock cleanup.
    clock.advance(.seconds(1), deliver: false)
    let showsHost = reader.reconnectHost != nil
    let showsOffer = reader.savedUpdate != nil
    let showsOnline = reader.savedOnline != nil
    let showsNotice = reader.savedChange != nil
    let showsRetry = reader.canRetry
    let showsProblem = reader.problem != nil
    #expect(protection.state == .unlocked)
    #expect(!showsHost)
    #expect(!showsOffer)
    #expect(!showsOnline)
    #expect(!showsNotice)
    #expect(!showsRetry)
    #expect(!showsProblem)
    #expect(reader.acceptSavedUpdate(offer) == nil)
    #expect(reader.reconnectInstead(of: offer) == nil)
    protection.lock()
    await protection.unlock()?.value
    #expect(reader.reconnectHost == nil && reader.savedUpdate == nil)
    await reader.restoreWindow(fixture.window)?.value
    #expect(reader.savedUpdate?.id == offer.id && reader.acceptSavedUpdate(offer) == nil)
    #expect(fixture.server.requests.count == (online ? 3 : 2))
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [true, false]) @MainActor
func readerSavedControlsBelongToOneQuestion(scope: Protection, beginning: Bool) async throws {
    let f = try await SavedReviewFixture(scope)
    defer { f.finish() }
    let reader = f.reader
    let window = reader.session.id
    try ReferenceManual.pdf(.duplicated).write(to: f.file)
    try await #require(reader.restoreWindow(window)).value
    try #require(reader.savedChange == .available)
    let original = reader.recoveryActions
    try #require(original.current == nil && original.acceptSavedChange(.beginning) == nil)
    let openOffer = { original.acceptSavedChange() }
    try await #require(openOffer()).value
    guard case .choose(.ambiguous(let points)) = reader.savedChange, let second = points.last else {
        throw ReadingError.invalidPosition
    }
    let actions = reader.recoveryActions
    try #require(openOffer() == nil && actions.acceptSavedChange() == nil)
    try #require(actions.acceptSavedChange(.match(SourcePosition(page: 0, offset: 0))) == nil)
    let choose = { actions.acceptSavedChange(beginning ? .beginning : .match(second)) }
    let cancel = { actions.currentSavedFile?.dismissProblem() }

    // The replacement differs in bytes, but exposes exactly the same two choices.
    try ReferenceManual.pdf(.duplicated, sentinel: UUID()).write(to: f.file)
    try await #require(choose()).value
    try #require(reader.savedChange == .superseded && reader.display.reading == nil)
    try #require(choose() == nil && openOffer() == nil)
    if scope == .protected {
        reader.session.lock()
        try #require(reader.savedChange == nil && choose() == nil)
        try await reader.session.unlock()
        try await #require(reader.restoreWindow(window)).value
        try #require(reader.savedChange == .available)
    }
    try await #require(reader.recoveryActions.acceptSavedChange()).value
    try #require(reader.savedChange == .choose(.ambiguous(points)))
    let late = choose()
    #expect(late == nil)
    await late?.value
    cancel()
    #expect(reader.savedChange == .choose(.ambiguous(points)) && reader.display.reading == nil)
    let saved = try await f.store.localFile(f.document, permit: reader.session.permit())
    #expect(saved.current == f.revision && saved.history.windows[window]?.revision == f.revision)
    try await #require(reader.recoveryActions.acceptSavedChange(.match(second))).value
    #expect(reader.display.reading?.anchor == second && reader.savedChange == nil)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [false, true])
@MainActor func readerFileSelectionDistinguishesOpenFromLocate(scope: Protection, locate: Bool) async throws {
    let fixture = try await SavedReviewFixture(scope)
    defer { fixture.finish() }
    let reader = fixture.reader
    reader.checkFocus { true }
    let selected = fixture.directory.appending(component: "Moved.pdf")
    try FileManager.default.copyItem(at: fixture.file, to: selected)
    try ReferenceManual.pdf(.duplicated).write(to: fixture.file)
    try await #require(reader.restoreWindow(reader.session.id)).value
    try #require(reader.savedChange == .available && reader.relinkTarget == fixture.document)
    try #require(reader.canPresentFilePanel)
    let permit = try reader.session.permit()
    let before = try await fixture.store.localFile(fixture.document, permit: permit)
    let document = locate ? fixture.document : nil
    let select = reader.filePanelSelection(relinking: document, authorizedBy: permit)
    try await #require(select(selected)).value
    try #require(await reader.finishWrites())
    let reading = try #require(reader.display.reading)
    let latest = try await fixture.store.localFile(fixture.document, permit: permit)
    #expect(reader.savedChange == nil && reader.problem == nil)
    #expect((reading.document == fixture.document) == locate)
    #expect(reading.anchor.page == (locate ? 1 : 0))
    #expect(latest.current == fixture.revision)
    #expect((latest.access != before.access) == locate)
    #expect(latest.pathKey == (locate ? StoredFile.key(for: selected) : before.pathKey))
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [false, true])
@MainActor func fileSelectionBelongsToThePresentingReview(scope: Protection, askForPassage: Bool)
    async throws
{
    let fixture = try await SavedReviewFixture(scope)
    defer { fixture.finish() }
    let reader = fixture.reader
    reader.checkFocus { true }
    let copy = fixture.directory.appending(component: "Moved.pdf")
    try FileManager.default.copyItem(at: fixture.file, to: copy)
    try ReferenceManual.pdf(.duplicated).write(to: fixture.file)
    try await #require(reader.restoreWindow(reader.session.id)).value
    try #require(reader.savedChange == .available && reader.relinkTarget == fixture.document)
    let grant = try reader.session.permit()
    let previous = try await fixture.store.localFile(fixture.document, permit: grant)
    let first = reader.filePanelSelection(relinking: fixture.document, authorizedBy: grant)
    if askForPassage {
        try await #require(reader.acceptSavedChange()).value
        guard case .choose = reader.savedChange else { throw ReadingError.invalidPosition }
    } else {
        reader.dismissProblem()
        try await #require(reader.restoreWindow(reader.session.id)).value
        try #require(reader.savedChange == .available)
    }
    let current = reader.savedChange
    try #require(reader.relinkTarget == fixture.document)
    try #require(try reader.session.permit() === grant)
    let obsolete = first(copy)
    await obsolete?.value
    #expect(obsolete == nil && reader.display.reading == nil)
    #expect(reader.savedChange == current && reader.relinkTarget == fixture.document)
    let untouched = try await fixture.store.localFile(fixture.document, permit: grant)
    try #require(untouched.access == previous.access && untouched.pathKey == previous.pathKey)

    let fresh = reader.filePanelSelection(relinking: fixture.document, authorizedBy: grant)
    try await #require(fresh(copy)).value
    #expect(reader.display.reading?.revision == fixture.revision && reader.display.reading?.anchor.page == 1)
    #expect(reader.savedChange == nil && reader.problem == nil)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [false, true])
@MainActor func aNewOpeningWithdrawsTheOldFilePanel(scope: Protection, cancelled: Bool) async throws {
    let fixture = try await SavedReviewFixture(scope)
    defer { fixture.finish() }
    let reader = fixture.reader
    reader.checkFocus { true }
    let other = fixture.directory.appending(component: "Other.pdf")
    try ReferenceManual.pdf(.inserted).write(to: other)
    let grant = try reader.session.permit()
    let first = reader.filePanelSelection(relinking: nil, authorizedBy: grant)
    let next = reader.openFile(other)
    if cancelled { reader.cancelOpen() }
    await next.value
    let visible = reader.display.reading?.revision
    try #require((visible == nil) == cancelled)
    let late = first(fixture.file)
    await late?.value
    #expect(late == nil && reader.display.reading?.revision == visible)
    #expect(reader.problem == nil && !reader.isOpening)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected], [false, true])
@MainActor func onlyTheCurrentFilePanelCanDeliverOneSelection(scope: Protection, cancel: Bool) async throws {
    let fixture = try await SavedReviewFixture(scope)
    defer { fixture.finish() }
    let reader = fixture.reader
    reader.checkFocus { true }
    let grant = try reader.session.permit()
    let earlier = reader.filePanelSelection(relinking: nil, authorizedBy: grant)
    if cancel {
        #expect(earlier(nil) == nil)
        #expect(earlier(fixture.file) == nil)
    }
    let current = reader.filePanelSelection(relinking: nil, authorizedBy: grant)
    #expect(earlier(fixture.file) == nil)
    try #require(!reader.isOpening && reader.display.reading == nil)
    // The sheet took key status. Selection still belongs to this window.
    reader.checkFocus { false }
    try await #require(current(fixture.file)).value
    #expect(reader.display.reading?.revision == fixture.revision)
    #expect(current(fixture.file) == nil)
}

@Test(.readerFixture) @MainActor
func renewingThePrivateWindowDoesNotRenewItsFileSheet() async throws {
    let fixture = try await SavedReviewFixture(.protected)
    defer { fixture.finish() }
    let reader = fixture.reader
    reader.checkFocus { true }
    let old = try reader.session.permit()
    let selection = reader.filePanelSelection(relinking: nil, authorizedBy: old)
    reader.session.lock()
    try await reader.session.unlock()
    let grant = try reader.session.permit()
    try #require(grant !== old)
    #expect(selection(fixture.file) == nil && reader.display.reading == nil)
    let fresh = reader.filePanelSelection(relinking: nil, authorizedBy: grant)
    try await #require(fresh(fixture.file)).value
    #expect(reader.display.reading?.revision == fixture.revision)
}
