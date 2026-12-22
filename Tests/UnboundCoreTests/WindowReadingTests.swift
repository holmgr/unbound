import CryptoKit
import Foundation
import Testing
import UnboundCore
import UnboundFixtures

@MainActor
private final class FixtureOwner: SessionAuthenticating {
    func authenticate() async throws -> SymmetricKey { SymmetricKey(size: .bits256) }
    func cancel() {}
}

@Test @MainActor
func firstReadablePageHonorsTheRequestedPositionAndProtectsThePreviousViewOnFailure() async throws {
    let owner = WindowSession(scope: .ordinary)
    let request = OpenPDF(
        data: ReferenceManual.pdf(.original), position: SourcePosition(page: 1, offset: 322))
    let reading = try await owner.open(request)
    #expect(reading.page.index == 1)
    #expect(reading.anchor == SourcePosition(page: 1, offset: 322))
    #expect(reading.summary.pageCount == 4)
    #expect(reading.mode == .reader)
    #expect(try owner.originalBytes(for: reading.revision) == request.data)
    await #expect(throws: PDFReadError.invalid) { try await owner.open(OpenPDF(data: Data())) }
    #expect(try owner.perform(.read).anchor == reading.anchor)
    await #expect(throws: PDFReadError.pageOutOfBounds) { try await owner.showPage(8) }
    #expect(try owner.perform(.read).anchor == reading.anchor)
    let next = try await owner.showPage(2)
    #expect(next.page.warning == .graphics)
    #expect(next.anchor.page == 2)
    #expect(next.revision == reading.revision)
    #expect(throws: ReadingError.stale) { try owner.originalBytes(for: UUID()) }
}

@Test @MainActor
func staleOpenRequestsCannotReplaceTheDisplayedRevision() async throws {
    let window = WindowSession(scope: .ordinary)
    let first = try window.beginOpen()
    let current = try window.beginOpen()
    let book = OpenPDF(data: ReferenceManual.pdf(.original))
    let loaded = try await window.open(book, ticket: current)
    await #expect(throws: ReadingError.stale) { try await window.open(book, ticket: first) }
    await #expect(throws: ReadingError.stale) { try await window.open(book, ticket: current) }
    let pending = try window.beginOpen()
    window.cancelOpen()
    await #expect(throws: ReadingError.stale) { try await window.open(book, ticket: pending) }
    #expect(try window.perform(.inspect).revision == loaded.revision)
}

@Test @MainActor
func relockingInvalidatesTheBodyAndAllReadingQueries() async throws {
    let window = WindowSession(scope: .protected, authenticator: FixtureOwner())
    let request = OpenPDF(data: ReferenceManual.pdf(.original))
    await #expect(throws: ReadingError.locked) { try await window.open(request) }
    try await window.unlock()
    let revision = try await window.open(request).revision
    let ticket = try window.beginOpen()
    window.lock()
    #expect(throws: ReadingError.locked) { try window.originalBytes(for: revision) }
    await #expect(throws: ReadingError.locked) { try await window.showPage(1) }
    try await window.unlock()
    #expect(throws: ReadingError.empty) { try window.perform(.inspect) }
    await #expect(throws: ReadingError.stale) { try await window.open(request, ticket: ticket) }
}

@Test @MainActor
func readerAndOriginalUseOneAnchorThroughLiveStyleChanges() async throws {
    let owner = WindowSession(scope: .ordinary)
    let request = OpenPDF(data: ReferenceManual.pdf(.original))
    try await owner.open(request)
    let page = try await owner.showPage(1)
    let paragraph = try #require(page.page.blocks.first { $0.text.hasPrefix("Compare the two readings") })
    let start = paragraph.position(atUTF16: 12)
    try owner.perform(.move(revision: page.revision, to: start))
    var style = ReaderStyle()
    style.pointSize = 24
    style.measure = 570
    style.lineHeight = 1.65
    style.face = .sans
    try owner.perform(.style(style))
    try owner.perform(.appearance(.dark))
    let original = try owner.perform(.mode(.original))
    #expect(original.mode == .original)
    #expect(original.appearance == .dark)
    #expect(original.anchor == SourcePosition(page: 1, offset: 334))
    let reader = try owner.perform(.mode(.reader))
    #expect(reader.mode == .reader)
    #expect(reader.style == style)
    #expect(reader.anchor == start)
    #expect(throws: ReadingError.stale) { try owner.perform(.move(revision: UUID(), to: start)) }
    #expect(throws: ReadingError.invalidPosition) {
        try owner.perform(.move(revision: page.revision, to: SourcePosition(page: 1, offset: -9)))
    }
    style.lineHeight = .nan
    #expect(throws: ReadingError.invalidStyle) { try owner.perform(.style(style)) }
    #expect(try owner.perform(.inspect).style.lineHeight == 1.65)
    #expect(try owner.perform(.inspect).anchor == start)
}

@MainActor
private final class Canvas: ReadingSurface {
    var resets = 0
    var verify = {}
    func clearReading() {
        resets += 1
        verify()
    }
}

@Test @MainActor
func renderingIsClearedSynchronouslyOnLockCloseAndSuccessfulReplacement() async throws {
    let owner = WindowSession(scope: .protected, authenticator: FixtureOwner())
    let reader = Canvas()
    let original = Canvas()
    #expect(throws: ReadingError.locked) { try owner.bind(reader, to: UUID()) }
    try await owner.unlock()
    let first = try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    try owner.bind(reader, to: first.revision)
    try owner.bind(reader, to: first.revision)
    #expect(throws: ReadingError.stale) { try owner.bind(original, to: UUID()) }
    await #expect(throws: PDFReadError.invalid) { try await owner.open(OpenPDF(data: Data())) }
    #expect(reader.resets == 0)
    let next = try await owner.open(OpenPDF(data: ReferenceManual.pdf(.inserted)))
    #expect(reader.resets == 1)
    #expect(original.resets == 0)
    try owner.bind(reader, to: next.revision)
    try owner.bind(original, to: next.revision)
    let permit = try owner.permit()
    reader.verify = { #expect(throws: ReadingError.stale) { try permit.check() } }
    owner.lock()
    #expect(reader.resets == 2 && original.resets == 1)
    try await owner.unlock()
    let last = try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    try owner.bind(original, to: last.revision)
    owner.close()
    #expect(reader.resets == 2 && original.resets == 2)
}

@Test @MainActor
func adjacentPagesNeverMoveTheViewportOrEscapeTheCurrentOpening() async throws {
    let a = WindowSession(scope: .ordinary)
    let b = WindowSession(scope: .ordinary)
    let request = OpenPDF(
        data: ReferenceManual.pdf(.original), position: SourcePosition(page: 1, offset: 322))
    let reading = try await a.open(request)
    try await b.open(request)
    let slice = try await a.slice(pages: 0..<4, for: reading.revision)
    #expect(try a.read(slice).text.contains("Compare the two readings"))
    #expect(try a.read(slice).items.last?.page == 3)
    #expect(try a.perform(.read).anchor == reading.anchor)
    #expect(throws: ReadingError.stale) { try b.read(slice) }
    await #expect(throws: ReadingError.stale) { try await a.slice(pages: 0..<4, for: UUID()) }
    for range in [-1..<0, 0..<0, 2..<5] {
        await #expect(throws: PDFReadError.pageOutOfBounds) {
            try await a.slice(pages: range, for: reading.revision)
        }
    }
    try await a.open(request)
    #expect(throws: ReadingError.stale) { try a.read(slice) }
    let cancelled = Task { @MainActor in try await a.slice(pages: 1..<2, for: reading.revision) }
    cancelled.cancel()
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    a.close()
    #expect(throws: ReadingError.closed) { try a.read(slice) }
}

@Test @MainActor
func retainedSurfacesAreClearedWhenTheLastWindowOwnerDisappears() async throws {
    let reader = Canvas()
    let original = Canvas()
    weak var released: WindowSession?
    let permit: SessionPermit
    do {
        let owner = WindowSession(scope: .protected, authenticator: FixtureOwner())
        released = owner
        try await owner.unlock()
        permit = try owner.permit()
        let reading = try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
        try owner.bind(reader, to: reading.revision)
        try owner.bind(original, to: reading.revision)
        reader.verify = { #expect(throws: ReadingError.stale) { try permit.check() } }
        #expect(reader.resets == 0 && original.resets == 0)
        withExtendedLifetime(owner) {}
    }
    #expect(released == nil)
    #expect(throws: ReadingError.stale) { try permit.check() }
    #expect(reader.resets == 1 && original.resets == 1)
}
