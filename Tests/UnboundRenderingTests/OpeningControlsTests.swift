import AppKit
import CryptoKit
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@MainActor private final class OpeningOwner: SessionAuthenticating {
    private let key = SymmetricKey(size: .bits256)
    func authenticate() async throws -> SymmetricKey { key }
    func cancel() {}
}

@MainActor final class OpeningControlsTests {
    private let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    private let clock = FixtureWindowClock()
    private let protection: WindowProtection
    private let reader: ReaderWindow

    init() async throws {
        let session = WindowSession(scope: .protected, authenticator: OpeningOwner())
        let controller = WindowProtection(session: session, clock: clock, visible: { true }, cover: {})
        protection = try #require(controller)
        let store = LibraryStore(root: root.appending(component: "Library"), scope: .protected)
        reader = ReaderWindow(session: session, store: store)
        await protection.unlock()?.value
        clock.advance(.seconds(299), deliver: false)
        try session.permit().check()
    }

    isolated deinit {
        reader.close()
        try? FileManager.default.removeItem(at: root)
    }

    // Keep the presentation reads and the following command on the same actor turn.
    private func expire() throws {
        let grant = try reader.session.permit()
        clock.advance(.seconds(1), deliver: false)
        let expired = (try? grant.check()) == nil
        try #require(expired && protection.state == .unlocked)
    }

    @Test(.readerFixture) func dropAndFilePanelWithdrawWithoutLockingDuringARead() async throws {
        let ordinary = ReaderWindow(
            session: WindowSession(scope: .ordinary),
            store: LibraryStore(root: root.appending(component: "Ordinary"), scope: .ordinary))
        defer { ordinary.close() }
        reader.checkFocus { false }
        #expect(!reader.canPresentFilePanel)
        reader.checkFocus { true }
        reader.showsDropTarget = true
        ordinary.showsDropTarget = true
        try #require(reader.showsDropTarget && reader.canReceiveDrop && reader.canPresentFilePanel)
        try expire()
        #expect(!reader.showsDropTarget)
        #expect(!reader.canReceiveDrop)
        #expect(!reader.canPresentFilePanel)
        #expect(protection.state == .unlocked)
        #expect(ordinary.showsDropTarget && ordinary.canReceiveDrop && ordinary.canPresentFilePanel)
        #expect(ordinary.canEnterLink)

        let item = NSItemProvider(object: root.appending(component: "Manual.pdf") as NSURL)
        #expect(!reader.acceptFileDrop([item]))
        #expect(protection.state == .locked())
        reader.showsDropTarget = true
        await protection.unlock()?.value
        #expect(!reader.showsDropTarget && reader.canReceiveDrop && reader.canPresentFilePanel)
    }

    @Test(arguments: [false, true]) func linkAvailabilityIsPassiveButEntryRevokesAnExpiredGrant(
        paste: Bool
    ) throws {
        try #require(reader.canEnterLink)
        try expire()
        #expect(!reader.canEnterLink)
        #expect(protection.state == .unlocked)
        if paste {
            #expect(!reader.pasteLink([NSItemProvider(object: "https://example.com/manual.pdf" as NSString)]))
        } else {
            #expect(reader.enterLink() == nil)
        }
        #expect(protection.state == .locked())
    }
}
