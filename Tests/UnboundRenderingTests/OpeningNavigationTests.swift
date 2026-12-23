import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

private enum Navigation: CaseIterable, Sendable { case page, find }

/// Starts an open and holds it while it inspects the new PDF.
@MainActor
private func beginInspection(_ request: OpenPDF, in session: WindowSession) async
    -> Task<ReadingSnapshot, any Error>
{
    var started = false
    let opening = Task {
        started = true
        return try await session.open(request)
    }
    while !started { await Task.yield() }
    return opening
}

@Test(arguments: Navigation.allCases) @MainActor
private func turningAPageKeepsAPendingOpen(navigation: Navigation) async throws {
    let session = WindowSession(scope: .ordinary)
    defer { session.close() }
    let first = try await session.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    let hit = try #require(try await session.find("Compare the two readings"))
    let gate = ExtractionGate()
    defer { gate.release() }
    gate.close()
    let next = OpenPDF(data: ScaleManual.text())
    let opening = await beginInspection(next, in: session)
    let turn = Task {
        switch navigation {
        case .page: try await session.showPage(1)
        case .find: try await session.visit(hit)
        }
    }
    for _ in 0..<20 { await Task.yield() }
    gate.release()
    let turned = try await turn.value
    #expect(turned.revision == first.revision && turned.anchor.page == 1)
    #expect(try await opening.value.revision == next.revision)
    #expect(try session.perform(.read).revision == next.revision)
}

@Test @MainActor func cancellingAnOpenDuringInspectionKeepsTheCurrentPDF() async throws {
    let session = WindowSession(scope: .ordinary)
    defer { session.close() }
    let first = try await session.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    let gate = ExtractionGate()
    defer { gate.release() }
    gate.close()
    let opening = await beginInspection(OpenPDF(data: ScaleManual.text()), in: session)
    session.cancelOpen()
    gate.release()
    await #expect(throws: ReadingError.stale) { try await opening.value }
    #expect(try session.perform(.read).revision == first.revision)
}

@Test(arguments: [false, true]) @MainActor
func reopeningTheCurrentDocumentKeepsAPageTurnedMeanwhile(turnsPage: Bool) async throws {
    let session = WindowSession(scope: .ordinary)
    defer { session.close() }
    let data = ReferenceManual.pdf(.original)
    let first = try await session.open(OpenPDF(data: data))
    let request = OpenPDF(
        data: data, document: first.document, revision: first.revision, position: first.anchor)
    let gate = ExtractionGate()
    defer { gate.release() }
    gate.close()
    let opening = await beginInspection(request, in: session)
    let turn = turnsPage ? Task { try await session.showPage(2) } : nil
    for _ in 0..<20 { await Task.yield() }
    gate.release()
    _ = try await turn?.value
    #expect(try await opening.value.anchor.page == (turnsPage ? 2 : 0))
    #expect(try session.perform(.read).page.index == (turnsPage ? 2 : 0))
}

@Test @MainActor func cancellingAnOpenKeepsAPageTurnInProgress() async throws {
    let session = WindowSession(scope: .ordinary)
    defer { session.close() }
    try await session.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    let gate = ExtractionGate()
    defer { gate.release() }
    gate.close()
    let opening = await beginInspection(OpenPDF(data: ScaleManual.text()), in: session)
    let turn = Task { try await session.showPage(1) }
    for _ in 0..<20 { await Task.yield() }
    session.cancelOpen()
    gate.release()
    #expect(try await turn.value.anchor.page == 1)
    await #expect(throws: ReadingError.stale) { try await opening.value }
}
