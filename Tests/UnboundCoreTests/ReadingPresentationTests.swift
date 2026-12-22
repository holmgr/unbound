import Foundation
import Testing
import UnboundCore
import UnboundFixtures

@Test @MainActor
func displayedLocalFileStaysBoundUntilReplacedOrClosed() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let file = space.root.appending(component: "Reading sample.pdf")
    let data = ReferenceManual.pdf(.original)
    try data.write(to: file)
    let owner = WindowSession(scope: .ordinary)
    let window = ReadingPresentation(session: owner)
    let files = LocalFiles()
    await #expect(throws: ReadingError.empty) { try await window.presentCurrent() }
    try await owner.openFile(file, using: files)
    try await window.presentCurrent()
    #expect(window.reading?.mode == .reader)
    #expect(window.fileName == "Reading sample.pdf")
    #expect(window.slice?.pages == 0..<4)
    #expect(window.focus?.position == window.reading?.anchor)
    #expect(!window.isExpanding)
    let current = try #require(window.reading)
    await #expect(throws: PDFReadError.invalid) { try await owner.open(OpenPDF(data: Data())) }
    #expect(window.reading?.revision == current.revision)
    #expect(try Data(contentsOf: file) == data)
    try await owner.open(OpenPDF(data: ReferenceManual.pdf(.inserted), mode: .original))
    #expect(window.reading == nil && window.slice == nil && window.focus == nil && window.fileName == nil)
    try await window.presentCurrent()
    #expect(window.reading?.mode == .original)
    #expect(window.slice == nil)
    owner.close()
    #expect(window.reading == nil && window.focus == nil)
}

@Test @MainActor
func visiblePrivateStateClearsSynchronouslyOnLockAndCannotBeRebound() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let file = space.root.appending(component: UUID().uuidString + ".pdf")
    try ReferenceManual.pdf(.original, sentinel: UUID()).write(to: file)
    let privateSession = WindowSession(scope: .protected, authenticator: StorageOwner())
    let window = ReadingPresentation(session: privateSession)
    try await privateSession.unlock()
    try await privateSession.openFile(file, using: LocalFiles())
    try await window.presentCurrent()
    #expect(window.fileName == nil)
    #expect(window.slice != nil && window.reading != nil && window.focus != nil)
    privateSession.lock()
    #expect(window.reading == nil && window.slice == nil && window.focus == nil && window.fileName == nil)
    #expect(!window.isExpanding)
    await #expect(throws: ReadingError.locked) { try await window.presentCurrent() }
}
