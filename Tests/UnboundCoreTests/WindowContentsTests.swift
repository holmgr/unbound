import Foundation
import Testing

@testable import UnboundCore
@testable import UnboundFixtures

@Test @MainActor
func contentsPanelValidatesPageNumbersAndKeepsReadingAvailableWithoutAnOutline() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    let panel = WindowContents(display: display)
    #expect(throws: ReadingError.empty) { _ = try panel.show() }
    try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    try await display.presentCurrent()
    let job = try panel.show()
    #expect(panel.isPresented && panel.isLoading && panel.count == 4)
    await job.value
    #expect(panel.contents?.chapters.count == 6 && !panel.isLoading)
    #expect(panel.input.isEmpty && !panel.invalidPage)
    for invalid in ["", "0", "5", "-1", "3.2", "1e2", "+2", "2 4", String(repeating: "9", count: 256)] {
        try panel.edit(invalid)
        #expect(try panel.submit() == nil)
        #expect(panel.invalidPage && panel.isPresented)
        #expect(display.reading?.anchor.page == 0)
    }
    try panel.edit(" ４ ")
    #expect(!panel.invalidPage)
    #expect(try panel.submit() == 3)
    #expect(!panel.isPresented && panel.contents == nil && panel.input.isEmpty)
    #expect(throws: ReadingError.stale) { _ = try panel.submit() }
    var page = ProofPage()
    page.line("One short sentence.", y: 680)
    try await owner.open(OpenPDF(data: SyntheticPDF.render([page])))
    try await display.presentCurrent()
    try await panel.show().value
    #expect(panel.contents?.chapters.isEmpty == true)
    try panel.edit("١")
    #expect(try panel.submit() == 0)
}

@Test @MainActor
func contentsPanelCancelsWorkAndForgetsAllHeadingsOnReplacementOrLock() async throws {
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    defer { owner.close() }
    let display = ReadingPresentation(session: owner)
    let panel = WindowContents(display: display)
    #expect(throws: ReadingError.locked) { _ = try panel.show() }
    try await owner.unlock()
    try await owner.open(OpenPDF(data: ScaleManual.text()))
    try await display.presentCurrent()
    let interrupted = try panel.show()
    panel.dismiss()
    await interrupted.value
    #expect(!panel.isLoading && !panel.isPresented && panel.contents == nil)
    let restarted = try panel.show()
    try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    try await display.presentCurrent()
    await restarted.value
    #expect(!panel.isPresented && panel.contents == nil)
    try await panel.show().value
    #expect(panel.contents?.chapters.count == 6)
    try panel.edit("2")
    owner.lock()
    #expect(panel.contents == nil && !panel.isPresented && panel.input.isEmpty && panel.count == 0)
    #expect(throws: ReadingError.locked) { _ = try panel.submit() }
    #expect(throws: ReadingError.locked) { try panel.edit("4") }
}
