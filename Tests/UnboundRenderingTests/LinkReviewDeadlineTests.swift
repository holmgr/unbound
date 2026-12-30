import Foundation
import Testing
import UnboundCore
import UnboundFixtures

@testable import UnboundRendering

private enum ReviewAccess: CaseIterable, Sendable {
    case ordinary, extended, expired
}

@MainActor private final class LinkedReviewWindow {
    let fixture: SavedReader
    let reader: ReaderWindow
    let clock = FixtureWindowClock()
    let protection: WindowProtection?

    init(_ access: ReviewAccess, update: ReferenceManual, sampling: ReviewReadClock? = nil) async throws {
        let reply = LocalPublisher.Reply(
            200, headers: ["ETag": "\"b\""], body: ReferenceManual.pdf(update))
        let fixture = try await SavedReader(
            [reply], scope: access == .ordinary ? .ordinary : .protected, policy: "public")
        self.fixture = fixture
        // A failed initial transfer can throw before this window has a deinitializer.
        var prepared = false
        defer { if !prepared { fixture.close() } }
        _ = try await fixture.save(check: true)
        reader = try await fixture.cold()
        if access == .ordinary {
            protection = nil
        } else {
            let session = reader.session
            session.lock()
            let timer: any WindowClock = sampling ?? clock
            let controller = WindowProtection(session: session, clock: timer, visible: { true }, cover: {})
            let policy = try #require(controller)
            protection = policy
            await policy.unlock()?.value
        }
        prepared = true
        await restore()
    }

    isolated deinit {
        reader.close()
        fixture.close()
    }

    func restore() async {
        await reader.restoreWindow(fixture.window)?.value
        await reader.link.inspect()?.value
    }

    // Keep the delayed alarm and queued writes off the main actor during both samples.
    func advanceToDeadline(_ access: ReviewAccess) throws {
        let grant = try reader.session.permit()
        if access == .extended { protection?.recordActivity() }
        clock.advance(.seconds(1), deliver: false)
        let valid = (try? grant.check()) != nil
        try #require(valid == (access != .expired))
    }
}

@Test(.readerFixture, arguments: ReviewAccess.allCases, [false, true]) @MainActor
private func linkReviewHidesLaterActivityAndFailureWithoutLosingPendingWrites(
    access: ReviewAccess, pending: Bool
) async throws {
    let window = try await LinkedReviewWindow(access, update: .inserted)
    let reader = window.reader
    let versions = reader.versions
    let offer = try #require(versions.update)
    let work = try #require(versions.later(offer))
    if !pending {
        work.cancel()
        await work.value
    }
    window.clock.advance(.seconds(299), deliver: false)
    let reviewed = try #require(versions.update)
    try #require(versions.isDeferring == pending && reader.needsLinkRetry == !pending)
    try #require(versions.problem == (pending ? nil : .unavailable))
    try #require(versions.hasPendingWrites && reader.hasPendingWrites)

    try window.advanceToDeadline(access)
    let visible = access != .expired
    let showsUpdate = versions.update != nil
    let showsProblem = versions.problem != nil
    #expect(showsUpdate == visible)
    #expect(showsProblem == (visible && !pending))
    #expect(versions.isDeferring == (visible && pending))
    #expect(reader.needsLinkRetry == (visible && !pending))
    #expect(versions.hasPendingWrites && reader.hasPendingWrites)
    #expect(!reader.session.isLocked)

    if let protection = window.protection {
        protection.lock()
        await work.value
        await protection.unlock()?.value
        try reader.session.permit().check()
        #expect(!versions.hasPendingWrites && !versions.isDeferring && versions.problem == nil)
        await window.restore()
        let fresh = try #require(versions.update)
        try #require(fresh.id == reviewed.id && !fresh.isDeferred)
        #expect(versions.later(reviewed) == nil)
        await versions.later(fresh)?.value
    } else {
        await work.value
        if !pending { reader.retryWrite() }
    }
    #expect(await reader.finishWrites())
    #expect(versions.update?.isDeferred == true && !reader.hasPendingWrites)
    #expect(window.fixture.server.requests.count == 2)
}

@Test(.readerFixture) @MainActor
private func linkReviewWithholdsSupersessionAtTheIdleDeadline() async throws {
    let window = try await LinkedReviewWindow(.expired, update: .inserted)
    let versions = window.reader.versions
    versions.superseded()
    window.clock.advance(.seconds(299), deliver: false)
    try #require(versions.problem == .superseded && versions.update != nil)
    try window.advanceToDeadline(.expired)
    #expect(versions.problem == nil && versions.update == nil)
    #expect(!versions.hasPendingWrites && !window.reader.session.isLocked)
    let protection = try #require(window.protection)
    protection.lock()
    await protection.unlock()?.value
    try window.reader.session.permit().check()
    #expect(versions.problem == nil)
}

@Test(.readerFixture) @MainActor
private func previousVersionAvailabilityCannotLockTheWindowDuringPresentation() async throws {
    let clock = ReviewReadClock()
    let window = try await LinkedReviewWindow(.expired, update: .inserted, sampling: clock)
    let protection = try #require(window.protection)
    let reader = window.reader
    let update = try #require(reader.versions.update)
    await reader.acceptUpdate(update)?.value
    await reader.link.inspect()?.value
    try #require(await reader.finishWrites())

    // Measure the authorized path, then expire at each sample without assuming a fixed read count.
    let start = clock.count
    let available = reader.versions.canBeginPrevious
    let samples = clock.count - start
    try #require(available && samples > 0)
    for sample in 1...samples {
        let grant = try reader.session.permit()
        clock.expire(on: sample)
        let enabled = reader.versions.canBeginPrevious
        let expired = (try? grant.check()) == nil
        #expect(expired && !enabled)
        #expect(protection.state == .unlocked && !reader.session.isLocked)
        protection.lock()
        if sample < samples {
            await protection.unlock()?.value
            await window.restore()
            try #require(reader.versions.canBeginPrevious)
        }
    }
    #expect(window.fixture.server.requests.count == 2)
}

@Test(.readerFixture, arguments: ReviewAccess.allCases, [false, true]) @MainActor
private func linkReviewChecksTheGrantForUpdateAndRollbackQuestions(access: ReviewAccess, previous: Bool)
    async throws
{
    let window = try await LinkedReviewWindow(access, update: previous ? .inserted : .duplicated)
    let reader = window.reader
    let versions = reader.versions
    let update = try #require(versions.update)
    await reader.acceptUpdate(update)?.value
    if previous {
        await reader.link.inspect()?.value
        try await reader.display.go(to: 1)
        let copy = try #require(versions.previous.first)
        let token = try #require(reader.showPreviousVersions())
        await reader.returnToVersion(copy, from: token)?.value
    }

    window.clock.advance(.seconds(299), deliver: false)
    let choice = try #require(previous ? versions.previous.first : versions.update)
    let question = versions.previousID
    try #require((question != nil) == previous && versions.isCurrent(choice))
    try #require(versions.canReturn(to: choice) == previous)
    try #require(previous ? versions.previousMatch != nil : versions.match != nil)

    try window.advanceToDeadline(access)
    let visible = access != .expired
    let showsUpdate = versions.update != nil
    let showsMatch = versions.match != nil
    let showsPreviousMatch = versions.previousMatch != nil
    #expect(showsUpdate == (visible && !previous))
    #expect(showsMatch == (visible && !previous))
    #expect(showsPreviousMatch == (visible && previous))
    #expect(versions.previousID == (visible ? question : nil))
    #expect(versions.previous.isEmpty == !(visible && previous))
    #expect(versions.canReturn(to: choice) == (visible && previous))
    #expect(versions.isCurrent(choice) == visible)
    #expect(!reader.session.isLocked)

    if let protection = window.protection {
        protection.lock()
        await protection.unlock()?.value
        await window.restore()
        #expect(versions.previousID == nil && versions.previousMatch == nil && versions.match == nil)
        #expect(!versions.isCurrent(choice))
        if let question {
            #expect(reader.returnToVersion(choice, from: question, resolution: .beginning) == nil)
        } else {
            #expect(reader.acceptUpdate(choice, resolution: .beginning) == nil)
        }
    }
    #expect(window.fixture.server.requests.count == 2)
}
