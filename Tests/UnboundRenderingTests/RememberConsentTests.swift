import CryptoKit
import Foundation
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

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
}
