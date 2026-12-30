import CryptoKit
import Foundation
import Testing
import UnboundFixtures
import UnboundRendering

@testable import UnboundCore

@MainActor private final class RememberOwner: SessionAuthenticating {
    let key = SymmetricKey(size: .bits256)
    func authenticate() async throws -> SymmetricKey { key }
    func cancel() {}
}

@MainActor final class RememberConsentTests {
    private let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    private let clock = FixtureWindowClock()
    private let protection: WindowProtection
    private let reader: ReaderWindow
    private var file: URL { root.appending(component: "Manual.pdf") }

    init() async throws {
        let session = WindowSession(scope: .protected, authenticator: RememberOwner())
        let controller = WindowProtection(session: session, clock: clock, visible: { true }, cover: {})
        protection = try #require(controller)
        let store = LibraryStore(root: root.appending(component: "Library"), scope: .protected)
        reader = ReaderWindow(session: session, store: store)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        try ReferenceManual.pdf(.original).write(to: file)
        await protection.unlock()?.value
        await reader.openFile(file).value
        clock.advance(.seconds(299), deliver: false)
        try #require(reader.canRemember)
    }

    isolated deinit {
        reader.close()
        try? FileManager.default.removeItem(at: root)
    }

    private func expire() throws {
        let grant = try reader.session.permit()
        clock.advance(.seconds(1), deliver: false)
        let expired = (try? grant.check()) == nil
        try #require(expired && protection.state == .unlocked)
    }

    @Test(.readerFixture) func expiredRegistrationIsHiddenButStillPendingUntilLock() async throws {
        let work = try #require(reader.remember())
        try #require(reader.isRemembering && reader.hasPendingWrites)
        #expect(reader.remember() == nil)
        try expire()
        let busy = reader.isRemembering
        #expect(!busy)
        #expect(!reader.canRemember && reader.hasPendingWrites)
        #expect(protection.state == .unlocked)
        protection.lock()
        await work.value
        await protection.unlock()?.value
        try await reader.refreshFiles()
        #expect(!reader.hasPendingWrites && !reader.isRemembering && reader.localItems.isEmpty)
    }

    @Test(.readerFixture) func expiredConfirmationCannotRegisterAnotherFileAfterUnlock() async throws {
        reader.rememberAction?()
        let prompt = try #require(reader.rememberPrompt)
        try expire()
        let offered = reader.rememberPrompt != nil || reader.rememberAction != nil
        #expect(!offered)
        #expect(!reader.canRemember && protection.state == .unlocked)
        #expect(reader.remember(from: prompt) == nil)
        protection.lock()
        await protection.unlock()?.value
        let other = root.appending(component: "Other.pdf")
        try ReferenceManual.pdf(.inserted).write(to: other)
        await reader.openFile(other).value
        try #require(reader.canRemember && reader.rememberPrompt == nil)
        #expect(reader.remember(from: prompt) == nil)
        #expect(!reader.hasPendingWrites && reader.rememberedDocument == nil && reader.localItems.isEmpty)
    }

    @Test(.readerFixture) func cancelledAlertCannotDismissOrAcceptTheNextPrompt() async throws {
        let request = try #require(reader.rememberAction)
        request()
        let first = try #require(reader.rememberPrompt)
        request()
        #expect(reader.rememberPrompt == first && reader.rememberAction == nil)
        #expect(reader.remember() == nil)
        reader.dismissRemember(first)
        try #require(reader.rememberPrompt == nil && reader.canRemember)
        #expect(reader.remember(from: first) == nil && !reader.hasPendingWrites)
        request()
        let second = try #require(reader.rememberPrompt)
        reader.dismissRemember(first)
        #expect(reader.remember(from: first) == nil)
        #expect(reader.rememberPrompt == second && !reader.hasPendingWrites)
        let work = try #require(reader.remember(from: second))
        #expect(reader.rememberPrompt == nil && reader.isRemembering)
        #expect(reader.remember(from: second) == nil)
        await work.value
        #expect(reader.rememberedDocument != nil && reader.localItems.count == 1)
    }

    @Test(.readerFixture) func cancellingTheWriteDoesNotReviveTheConsumedConsent() async throws {
        reader.rememberAction?()
        let token = try #require(reader.rememberPrompt)
        let work = try #require(reader.remember(from: token))
        work.cancel()
        await work.value
        try #require(reader.canRemember && !reader.hasPendingWrites && reader.rememberedDocument == nil)
        #expect(reader.remember(from: token) == nil)
        reader.rememberAction?()
        let retry = try #require(reader.rememberPrompt)
        reader.dismissRemember(token)
        try await #require(reader.remember(from: retry)).value
        #expect(reader.rememberedDocument != nil && reader.problem == nil)
    }

    @Test(.readerFixture, arguments: [false, true])
    func oldControlsCannotRequestOrConfirmOnReopeningTheSameFile(lock: Bool) async throws {
        let document = try #require(reader.display.reading?.document)
        let revision = try #require(reader.display.reading?.revision)
        let request = try #require(reader.rememberAction)
        request()
        let first = try #require(reader.rememberPrompt)
        if lock {
            protection.lock()
            #expect(reader.rememberPrompt == nil && reader.remember(from: first) == nil)
            await protection.unlock()?.value
        }
        // A temporary file normally gets new IDs on a direct open. Reuse both
        // here so only the opening and, optionally, the grant distinguish it.
        let snapshot = try await LocalFiles().read(file, permit: reader.session.permit())
        var input = OpenPDF(data: snapshot.bytes, document: document, revision: revision)
        input.local = snapshot.source
        try await reader.session.open(input)
        try await reader.display.presentCurrent()
        try #require(reader.canRemember)
        #expect(reader.rememberPrompt == nil)
        request()
        #expect(reader.rememberPrompt == nil)
        reader.rememberAction?()
        let second = try #require(reader.rememberPrompt)
        reader.dismissRemember(first)
        #expect(reader.remember(from: first) == nil)
        #expect(reader.rememberPrompt == second && !reader.hasPendingWrites)
        try await #require(reader.remember(from: second)).value
        #expect(reader.rememberedDocument == document && reader.localItems.count == 1)
    }

    @Test(.readerFixture) func ordinaryConfirmationStartsOneWriteAndSurvivesLateDismissal() async throws {
        let ordinary = ReaderWindow(
            session: WindowSession(scope: .ordinary),
            store: LibraryStore(root: root.appending(component: "Ordinary"), scope: .ordinary))
        defer { ordinary.close() }
        await ordinary.openFile(file).value
        let document = try #require(ordinary.display.reading?.document)
        ordinary.rememberAction?()
        let token = try #require(ordinary.rememberPrompt)
        try expire()
        try #require(ordinary.rememberPrompt == token)
        let work = try #require(ordinary.remember(from: token))
        ordinary.dismissRemember(token)
        #expect(ordinary.rememberPrompt == nil && ordinary.isRemembering && ordinary.hasPendingWrites)
        #expect(ordinary.remember(from: token) == nil && ordinary.remember() == nil)
        #expect(await ordinary.finishWrites())
        await work.value
        #expect(ordinary.rememberedDocument == document && ordinary.localItems.count == 1)
        #expect(!ordinary.isRemembering && !ordinary.hasPendingWrites && ordinary.rememberAction == nil)
    }
}
