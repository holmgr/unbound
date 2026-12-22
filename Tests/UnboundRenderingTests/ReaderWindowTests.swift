import Foundation
import Testing
import UnboundCore
import UnboundFixtures

@testable import UnboundRendering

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
