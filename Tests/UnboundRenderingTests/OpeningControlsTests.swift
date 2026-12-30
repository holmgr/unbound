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

    private func manual() throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let file = root.appending(component: "Manual.pdf")
        try ReferenceManual.pdf(.original).write(to: file)
        return file
    }

    @Test(arguments: [false, true]) func retainedCancelCannotStopANewOpenOfTheSameFile(
        afterUnlock: Bool
    ) async throws {
        let file = try manual()
        let first = reader.openFile(file)
        try #require(reader.isOpening)
        let cancel = try #require(reader.openingCancellation)
        if afterUnlock {
            try expire()
            #expect(!reader.isOpening)
            #expect(reader.openingCancellation == nil)
            #expect(protection.state == .unlocked)
            protection.lock()
            await protection.unlock()?.value
        }
        let next = reader.openFile(file)
        try #require(reader.isOpening && !reader.canEnterLink)
        cancel()
        #expect(reader.isOpening)
        await first.value
        await next.value
        let opened = reader.display.reading != nil
        #expect(opened && reader.problem == nil)
    }

    @Test func onlyTheCurrentCancelMayRevokeAnExpiredOpening() async throws {
        let file = try manual()
        let first = reader.openFile(file)
        let stale = try #require(reader.openingCancellation)
        try #require(reader.acceptFileDrop([NSItemProvider(object: file as NSURL)]))
        try #require(reader.isOpening)
        let current = try #require(reader.openingCancellation)
        try expire()
        #expect(!reader.isOpening)
        #expect(reader.openingCancellation == nil)
        #expect(!reader.canEnterLink)
        #expect(protection.state == .unlocked)
        stale()
        #expect(protection.state == .unlocked)
        current()
        #expect(protection.state == .locked())
        await first.value
        await protection.unlock()?.value
        #expect(!reader.isOpening && reader.canEnterLink)
    }

    @Test func currentCancelStopsOpeningAndLeavesRetryAvailable() async throws {
        let file = try manual()
        let work = reader.openFile(file)
        try #require(reader.isOpening)
        let cancel = try #require(reader.openingCancellation)
        cancel()
        #expect(!reader.isOpening && reader.canEnterLink)
        #expect(reader.openingCancellation == nil)
        await work.value
        #expect(reader.display.reading == nil && reader.problem == nil)
        await reader.openFile(file).value
        #expect(reader.display.reading != nil)
    }
}
