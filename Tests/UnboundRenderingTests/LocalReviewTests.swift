import CryptoKit
import Foundation
import Testing
import UnboundCore
import UnboundFixtures

@testable import UnboundRendering

@MainActor private final class ReviewOwner: SessionAuthenticating {
    func authenticate() async throws -> SymmetricKey { SymmetricKey(size: .bits256) }
    func cancel() {}
}

@MainActor private final class ReviewFixture {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let file: URL
    let store: LibraryStore
    let reader: ReaderWindow

    init(scope: Protection = .ordinary) async throws {
        file = directory.appending(component: "Guide.pdf")
        store = LibraryStore(root: directory.appending(component: "store"), scope: scope)
        reader = ReaderWindow(
            session: WindowSession(scope: scope, authenticator: ReviewOwner()), store: store)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        try ReferenceManual.pdf(.original).write(to: file)
        if scope == .protected { try await reader.session.unlock() }
        await reader.openFile(file).value
        try await reader.display.go(to: 1)
    }
    func remove() {
        reader.close()
        try? FileManager.default.removeItem(at: directory)
    }
    func replace(_ data: Data) throws {
        var failure: NSError?
        var written: Result<Void, Error>?
        NSFileCoordinator().coordinate(writingItemAt: file, options: .forReplacing, error: &failure) { url in
            written = Result { try data.write(to: url, options: .atomic) }
        }
        if let failure { throw failure }
        try #require(written).get()
    }
    func waitForNotice(_ expected: LocalReview.Notice) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        while reader.changes.notice != expected {
            guard ContinuousClock.now < deadline else { throw CocoaError(.fileReadUnknown) }
            try await Task.sleep(for: .milliseconds(15))
        }
    }
}

@Test @MainActor
func localReviewDefersChangesPreservesThePageAndRearmsAfterAcceptance() async throws {
    let fixture = try await ReviewFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    let previous = try #require(reader.display.reading?.revision)
    await reader.remember()?.value
    let document = try #require(reader.display.progress.document)
    #expect(reader.changes.isMonitoring && reader.changes.notice == .none)
    try fixture.replace(ReferenceManual.pdf(.inserted))
    try await fixture.waitForNotice(.available)
    #expect(reader.display.reading?.revision == previous)
    reader.changes.later()
    #expect(reader.changes.notice == .later)
    await reader.changes.check()?.value
    #expect(reader.changes.notice == .later && reader.display.reading?.revision == previous)
    await reader.acceptChange()?.value
    #expect(reader.changes.isMonitoring && reader.changes.notice == .none)
    #expect(reader.display.reading?.anchor.page == 2)
    #expect(reader.display.progress.document == document)
    #expect(reader.display.progress.status == .saved)
    let current = try #require(reader.display.reading?.revision)
    #expect(current != previous)
    let next = WindowSession(scope: .ordinary)
    let resumed = try await next.reopenLocal(document, from: fixture.store, using: LocalFiles())
    #expect(resumed.revision == current && resumed.anchor.page == 2)
    try fixture.replace(ReferenceManual.pdf(.original))
    try await fixture.waitForNotice(.available)
    #expect(reader.display.reading?.revision == current)
}

@Test @MainActor
func localReviewRequiresAnExplicitChoiceAndDoesNotRetainTemporaryFiles() async throws {
    let fixture = try await ReviewFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    let before = try #require(reader.display.reading?.revision)
    try fixture.replace(ReferenceManual.pdf(.duplicated))
    await reader.changes.check()?.value
    await reader.acceptChange()?.value
    guard case .choose(.ambiguous(let matches)) = reader.changes.notice, let target = matches.last else {
        Issue.record("Missing passage choices")
        return
    }
    #expect(reader.display.reading?.revision == before)
    #expect(!reader.isOpening && reader.problem == nil)
    await reader.acceptChange(.match(target))?.value
    #expect(reader.display.reading?.anchor == target)
    #expect(reader.display.progress.status == .inactive)
    #expect(reader.changes.notice == .none && reader.canRemember)
    try await reader.refreshFiles()
    #expect(reader.localItems.isEmpty)
}

@Test @MainActor
func localReviewRejectsBrokenFilesThenSurfacesANewerOfferAfterLater() async throws {
    let fixture = try await ReviewFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    let before = try #require(reader.display.reading?.revision)
    try fixture.replace(Data([0]))
    await reader.changes.check()?.value
    #expect(reader.changes.notice == .unavailable && reader.acceptChange() == nil)
    try fixture.replace(ReferenceManual.pdf(.inserted))
    await reader.changes.check()?.value
    reader.changes.later()
    #expect(reader.changes.notice == .later)
    try fixture.replace(ReferenceManual.pdf(.duplicated))
    await reader.changes.check()?.value
    #expect(reader.changes.notice == .available && reader.display.reading?.revision == before)
    try FileManager.default.removeItem(at: fixture.file)
    await reader.changes.check()?.value
    #expect(reader.changes.notice == .removed && reader.acceptChange() == nil)
    #expect(reader.display.reading?.revision == before)
}

@Test @MainActor
func localReviewClearsPrivateOffersAndIgnoresDelayedChecksAfterLock() async throws {
    let fixture = try await ReviewFixture(scope: .protected)
    defer { fixture.remove() }
    let reader = fixture.reader
    try fixture.replace(ReferenceManual.pdf(.inserted))
    await reader.changes.check()?.value
    #expect(reader.changes.notice == .available)
    let late = reader.changes.check()
    reader.session.lock()
    #expect(!reader.changes.isMonitoring && !reader.changes.isChecking)
    #expect(reader.changes.notice == .none && reader.acceptChange() == nil)
    await late?.value
    #expect(reader.changes.notice == .none && reader.changes.check() == nil)
}

@Test @MainActor
func localReviewOnReturnChecksAnUncoordinatedEditAndPreservesDeferral() async throws {
    let fixture = try await ReviewFixture()
    defer { fixture.remove() }
    let reader = fixture.reader
    let before = try #require(reader.display.reading?.revision)
    let review = reader.changes
    #expect(await review.checkOnReturn()?.value == false)
    try ReferenceManual.pdf(.inserted).write(to: fixture.file, options: .atomic)
    #expect(await review.checkOnReturn()?.value == true)
    #expect(review.notice == .available)
    review.later()
    #expect(await review.checkOnReturn()?.value == false)
    #expect(review.notice == .later)
    try ReferenceManual.pdf(.duplicated).write(to: fixture.file)
    #expect(await review.checkOnReturn()?.value == true)
    #expect(review.notice == .available)
    #expect(reader.display.reading?.revision == before)
    try FileManager.default.removeItem(at: fixture.file)
    #expect(await review.checkOnReturn()?.value == true)
    #expect(review.notice == .removed)
    #expect(await review.checkOnReturn()?.value == false)
    try ReferenceManual.pdf(.original).write(to: fixture.file)
    #expect(await review.checkOnReturn()?.value == true)
    #expect(review.notice == .none)
    reader.close()
    #expect(review.checkOnReturn() == nil)
}

@Test @MainActor
func localReviewOnReturnDoesNotCheckAPrivateFileAfterRevocation() async throws {
    let fixture = try await ReviewFixture(scope: .protected)
    defer { fixture.remove() }
    let reader = fixture.reader
    try ReferenceManual.pdf(.inserted).write(to: fixture.file)
    let pending = reader.changes.checkOnReturn()
    let check = try #require(pending)
    reader.session.lock()
    #expect(await check.value == false)
    let denied = reader.changes.checkOnReturn() == nil
    #expect(denied)
    #expect(reader.changes.notice == .none)
}
