import Foundation
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@Test @MainActor
func readerRequestKeepsANonmatchingSelectionAndCanResumeTheOriginalAfterRetry() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: "Book.pdf")
    let other = directory.appending(component: "Another.pdf")
    let bytes = ReferenceManual.pdf(.original)
    try bytes.write(to: file)
    try ReferenceManual.pdf(.deleted).write(to: other)
    let store = LibraryStore(root: directory.appending(component: "store"), scope: .ordinary)
    let reader = ReaderWindow(session: WindowSession(scope: .ordinary), store: store)
    defer { reader.close() }
    await reader.openFile(file).value
    try await reader.display.go(to: 1, mode: .original)
    await reader.remember()?.value
    let document = try #require(reader.display.progress.document)
    await reader.openFile(other).value
    let independent = try #require(reader.display.reading?.document)
    try ReferenceManual.pdf(.inserted).write(to: file)
    await reader.reopenLocal(document).value
    #expect(reader.problem == .changed && reader.relinkTarget == document)
    #expect(reader.display.reading?.document == independent && reader.canRetry)
    #expect(reader.display.progress.status == .inactive)
    try bytes.write(to: file)
    await reader.retry()?.value
    #expect(reader.problem == nil && !reader.canRetry && reader.relinkTarget == nil)
    #expect(reader.display.progress.document == document)
    #expect(reader.display.reading?.mode == .original && reader.display.reading?.anchor.page == 1)
    #expect(reader.changes.isMonitoring && reader.display.progress.status == .saved)
}
