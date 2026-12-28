import Foundation
import Testing
import UnboundCore
import UnboundFixtures

@testable import UnboundRendering

@Test @MainActor
func openingLibraryCancelsFindBeforeItCanMoveTheCoveredReader() async throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let reader = ReaderWindow(
        session: WindowSession(scope: .ordinary), store: LibraryStore(root: root, scope: .ordinary))
    defer { reader.close() }
    let first = try await reader.session.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    try await reader.display.presentCurrent()
    let focus = try #require(reader.display.focus)
    try reader.finder.begin()
    try reader.finder.edit("Compare the two readings")
    let pending = try reader.finder.search()
    try #require(reader.finder.isSearching)
    reader.showLibrary()
    let token = try #require(reader.libraryID)
    #expect(reader.finder.focus == nil && reader.finder.query.isEmpty && !reader.finder.isSearching)
    await pending.value
    #expect(reader.display.reading?.anchor == first.anchor && reader.display.focus?.id == focus.id)
    #expect(reader.dismissLibrary(token))
    #expect(try reader.session.perform(.inspect).anchor == first.anchor)
    try reader.finder.begin()
    try reader.finder.edit("Compare the two readings")
    try await reader.finder.search().value
    #expect(reader.display.reading?.anchor.page == 1)
}

@Test @MainActor
func failedOpenCanBeRetriedWithoutDiscardingTheReadingOrAlteringTheSource() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let book = directory.appending(component: "Example.pdf")
    let broken = directory.appending(component: "Interrupted.pdf")
    let source = ReferenceManual.pdf(.original)
    try source.write(to: book)
    try Data("invalid".utf8).write(to: broken)
    let window = ReaderWindow(session: WindowSession(scope: .ordinary))
    let work = window.openFile(book)
    #expect(window.isOpening)
    await work.value
    #expect(!window.isOpening && window.problem == nil)
    #expect(window.display.fileName == "Example.pdf")
    let prior = try #require(window.display.reading?.revision)
    await window.openFile(broken).value
    #expect(window.problem == .invalid && window.canRetry)
    #expect(window.display.reading?.revision == prior)
    try ReferenceManual.pdf(.inserted).write(to: broken)
    await window.retry()?.value
    #expect(window.display.reading?.summary.pageCount == 5)
    #expect(window.problem == nil && !window.canRetry)
    #expect(try Data(contentsOf: book) == source)
    window.close()
    #expect(window.display.reading == nil)
}

@Test @MainActor
func abandonedOpensStayCancelledAndLaterChoicesWin() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: "Guide.pdf")
    let absent = directory.appending(component: "Absent.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let window = ReaderWindow(session: WindowSession(scope: .ordinary))
    let cancelled = window.openFile(file)
    window.cancelOpen()
    await cancelled.value
    #expect(!window.isOpening && window.problem == nil && window.display.reading == nil)
    await window.openFile(absent).value
    #expect(window.problem == .missing)
    window.dismissProblem()
    #expect(window.problem == nil && !window.canRetry)
    let superseded = window.openFile(absent)
    await window.openFile(file).value
    await superseded.value
    #expect(window.problem == nil && window.display.fileName == "Guide.pdf")
    let closing = window.openFile(file)
    window.close()
    await closing.value
    #expect(window.display.reading == nil && window.problem == nil && !window.isOpening)
}

@Test @MainActor
func readerRequestKeepsTheOriginalAndReplacesOnlyTheRetryTarget() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: "Original.pdf")
    let broken = directory.appending(component: "Invalid.pdf")
    let late = directory.appending(component: "Appears later.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    try Data("invalid".utf8).write(to: broken)
    let reader = ReaderWindow(session: WindowSession(scope: .ordinary))
    defer { reader.close() }
    await reader.openFile(file).value
    try await reader.display.go(to: 2, mode: .original)
    let previous = try #require(reader.display.reading)
    await reader.openFile(broken).value
    #expect(reader.problem == .invalid && reader.canRetry)
    await reader.openFile(late).value
    #expect(reader.problem == .missing && reader.canRetry)
    #expect(reader.display.reading?.anchor == previous.anchor)
    #expect(reader.display.reading?.mode == previous.mode)
    try ReferenceManual.pdf(.inserted).write(to: late)
    let retry = try #require(reader.retry())
    #expect(reader.isOpening && !reader.canRetry && reader.problem == nil)
    await retry.value
    #expect(reader.display.fileName == late.lastPathComponent)
    #expect(reader.display.reading?.summary.pageCount == 5)
    #expect(reader.display.reading?.mode == .reader)
    #expect(reader.retry() == nil)
}
