import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@Test(.libraryFixture) @MainActor
func windowBookmarksOfferExplicitRetentionAndMakeCancellationHarmless() async throws {
    let source = try ScratchSpace()
    defer { try? source.remove() }
    let file = source.root.appending(component: "Gauge.pdf")
    let original = ReferenceManual.pdf(.original)
    try original.write(to: file)
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let files = LocalFiles()
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    let model = WindowBookmarks(display: display, store: store)
    #expect(model.begin(adding: true) == nil)
    try await owner.openFile(file, using: files)
    try await display.presentCurrent()
    try await display.go(to: 1)
    let initial = try #require(display.focus)
    await model.begin(adding: true)?.value
    #expect(model.state == .permission && !model.hasPendingWrites)
    let originalPrompt = try #require(model.id)
    #expect(model.dismiss(originalPrompt))
    #expect(space.files.isEmpty && display.focus?.id == initial.id)
    await model.begin(adding: false)?.value
    let token = try #require(model.id)
    #expect(token != originalPrompt)
    var calls = 0
    #expect(
        model.remember(from: originalPrompt) {
            calls += 1
            return nil
        } == nil)
    #expect(calls == 0)
    await model.remember(from: token) { Task {} }?.value
    #expect(model.state == .failed(.remember))
    #expect(model.id == token && model.entries.isEmpty && model.feedback == nil)
    let register = try #require(
        model.remember(from: token) {
            Task {
                do {
                    _ = try await owner.rememberLocal(in: store, using: files)
                    try display.progress.begin(in: store)
                } catch { Issue.record("The fixture could not be remembered") }
            }
        })
    #expect(model.hasPendingWrites && !model.dismiss(token))
    await register.value
    #expect(await model.finish())
    #expect(!model.hasPendingWrites && model.state == .ready)
    #expect(model.entries.count == 1 && model.entries.first?.position == initial.position)
    #expect(model.dismiss(token) && model.entries.isEmpty)
    #expect(try Data(contentsOf: file) == original)
}

@Test(.libraryFixture) @MainActor
func windowBookmarkQuickAddStaysOutOfTheWayAndRemovalRequiresThisPanelsDecision() async throws {
    let p = try await HistoryLibrary()
    defer { p.close() }
    let display = ReadingPresentation(session: p.reader)
    try await display.presentCurrent()
    let model = WindowBookmarks(display: display, store: p.store)
    let original = try #require(display.focus)
    let work = try #require(model.begin(adding: true))
    #expect(model.state == .saving && model.id == nil && model.hasPendingWrites)
    #expect(model.begin(adding: true) == nil)
    try await display.go(to: 3)
    await work.value
    #expect(await model.finish() && model.id == nil && model.entries.isEmpty)
    let feedback = try #require(model.feedback)
    #expect(display.reading?.anchor.page == 3)
    await model.begin(adding: true)?.value
    model.clearFeedback(feedback)
    #expect(model.feedback != nil)
    await model.begin(adding: false)?.value
    let token = try #require(model.id)
    #expect(model.state == .ready && model.entries.count == 2 && model.feedback == nil)
    let first = try #require(model.entries.last)
    #expect(first.position == original.position)
    #expect(model.confirmRemoval(UUID(), from: token) == nil)
    #expect(model.requestRemoval(first, from: token))
    guard case .confirmRemoval(let old) = model.state else {
        Issue.record("Missing confirmation")
        return
    }
    #expect(model.target?.id == first.id)
    let cancelled = { model.confirmRemoval(old, from: token) }
    #expect(model.visit(first, from: token) == nil)
    #expect(model.back(from: token))
    #expect(cancelled() == nil)
    let other = try #require(model.entries.first)
    try #require(model.requestRemoval(other, from: token))
    // A delayed click on the previous question must never remove this entry.
    try #require(cancelled() == nil)
    #expect(model.target?.id == other.id)
    #expect(model.back(from: token))
    #expect(model.requestRemoval(first, from: token))
    guard case .confirmRemoval(let new) = model.state else {
        Issue.record("Missing new prompt")
        return
    }
    #expect(cancelled() == nil)
    #expect(model.confirmRemoval(new, from: UUID()) == nil)
    await model.confirmRemoval(new, from: token)?.value
    #expect(model.entries.count == 1 && model.target == nil)
    #expect(model.visit(first, from: token) == nil)
    #expect(model.dismiss(token))
    #expect(model.id == nil && model.state == .idle)
    #expect(try await p.reader.bookmarks(in: p.store).count == 1)
}

@Test(.libraryFixture) @MainActor
func windowBookmarkUnresolvedChoicesStayPrivateAndBoundToTheSamePanel() async throws {
    let p = try await HistoryLibrary(.protected)
    defer { p.close() }
    try await p.reader.addBookmark(in: p.store)
    try await p.publish(.duplicated)
    let display = ReadingPresentation(session: p.reader)
    try await display.presentCurrent()
    let model = WindowBookmarks(display: display, store: p.store)
    await model.begin(adding: false)?.value
    let old = try #require(model.id)
    let mark = try #require(model.entries.first)
    let matched = SourcePosition(page: 2, offset: 334)
    let matches = [SourcePosition(page: 1, offset: 334), matched]
    #expect(model.visit(mark, from: old, resolution: .match(matched)) == nil)
    await model.visit(mark, from: old)?.value
    #expect(model.state == .choose(.ambiguous(matches)) && display.reading?.anchor.page == 0)
    #expect(model.back(from: old) && model.state == .ready)
    await model.visit(mark, from: old)?.value
    p.reader.lock()
    #expect(model.target == nil && model.id == nil && model.state == .idle)
    #expect(model.entries.isEmpty && display.reading == nil)
    try await p.reader.unlock()
    try await p.reader.openSaved(p.first.id, from: p.store)
    try await display.presentCurrent()
    await model.begin(adding: false)?.value
    let token = try #require(model.id)
    let live = try #require(model.entries.first)
    #expect(!model.dismiss(old))
    #expect(model.visit(mark, from: token) == nil)
    #expect(!model.requestRemoval(mark, from: token))
    await model.visit(live, from: token)?.value
    #expect(model.visit(live, from: old, resolution: .match(matched)) == nil)
    await model.visit(live, from: token, resolution: .match(matched))?.value
    #expect(display.reading?.anchor == matched && model.id == nil && model.entries.isEmpty)
    #expect(try await p.reader.bookmarks(in: p.store).first?.position == matches.first)
}

@Test(.libraryFixture) @MainActor
func windowBookmarkRetryKeepsTheExactEditInsteadOfCapturingTheLatestPosition() async throws {
    let p = try await HistoryLibrary()
    defer { p.close() }
    let files = await p.store.files
    let directory = files.directory
    let backup = p.space.root.appending(component: "backup")
    let display = ReadingPresentation(session: p.reader)
    try await display.presentCurrent()
    let model = WindowBookmarks(display: display, store: p.store)
    let prior = try #require(display.focus)
    try FileManager.default.moveItem(at: directory, to: backup)
    try Data([1]).write(to: directory)
    let ticket = try p.reader.beginOpen()
    await model.begin(adding: true)?.value
    #expect(model.state == .failed(.save) && model.hasPendingWrites)
    #expect(await !model.finish() && model.feedback == nil)
    let token = try #require(model.id)
    try await display.go(to: 0)
    #expect(model.retry(from: UUID()) == nil)
    try FileManager.default.removeItem(at: directory)
    try FileManager.default.moveItem(at: backup, to: directory)
    // A replacement may have started before this edit was captured.
    let replacement = OpenPDF(data: ReferenceManual.pdf(.inserted))
    await #expect(throws: UnsavedBookmark.self) { try await p.reader.open(replacement, ticket: ticket) }
    #expect(model.hasPendingWrites && model.id == token)
    #expect(try p.reader.perform(.inspect).revision == p.first.revision)
    await model.retry(from: token)?.value
    #expect(await model.finish() && !model.hasPendingWrites)
    #expect(model.entries.first?.position == prior.position && model.state == .ready)
    let first = try #require(model.entries.first)
    #expect(model.requestRemoval(first, from: token))
    guard case .confirmRemoval(let question) = model.state else {
        Issue.record("Missing prompt")
        return
    }
    try FileManager.default.moveItem(at: directory, to: backup)
    try Data([1]).write(to: directory)
    await model.confirmRemoval(question, from: token)?.value
    #expect(model.state == .failed(.remove) && model.hasPendingWrites)
    try FileManager.default.removeItem(at: directory)
    try FileManager.default.moveItem(at: backup, to: directory)
    await model.retry(from: token)?.value
    #expect(model.state == .ready && model.entries.isEmpty)
    #expect(try await p.reader.bookmarks(in: p.store).isEmpty)
}

@Test(.libraryFixture) @MainActor
func windowBookmarkLockBeforeTheWorkerStartsLeavesOnlyASealedInterruptionWarning() async throws {
    let p = try await HistoryLibrary(.protected)
    defer { p.close() }
    let display = ReadingPresentation(session: p.reader)
    try await display.presentCurrent()
    let model = WindowBookmarks(display: display, store: p.store)
    let work = try #require(model.begin(adding: true))
    p.reader.lock()
    #expect(!model.hasPendingWrites && model.id == nil && model.feedback == nil)
    await work.value
    #expect(model.state == .idle && model.entries.isEmpty)
    try await p.reader.unlock()
    let warning = try #require(try await p.reader.interruptions(in: p.store))
    try await p.reader.acknowledge(warning)
    try await p.reader.openSaved(p.first.id, from: p.store)
    #expect(try await p.reader.bookmarks(in: p.store).isEmpty)
}
