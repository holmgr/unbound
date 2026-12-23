import Foundation
import Testing
import UnboundFixtures

@testable import UnboundCore

@MainActor private final class SavedFixture {
    let source: ScratchSpace
    let catalog: ScratchSpace
    let file: URL
    let store: LibraryStore
    let files = LocalFiles()
    let first: WindowSession
    let document: UUID
    let revision: UUID
    let marker = UUID()
    let position = SourcePosition(page: 1, offset: 334)

    init(_ scope: Protection = .ordinary) async throws {
        source = try ScratchSpace()
        catalog = try ScratchSpace()
        file = source.root.appending(component: marker.uuidString + ".pdf")
        store = LibraryStore(root: catalog.root, scope: scope)
        first = WindowSession(scope: scope, authenticator: StorageOwner())
        if scope == .protected { try await first.unlock() }
        try ReferenceManual.pdf(.original, sentinel: marker).write(to: file)
        revision = try await first.openFile(file, using: files).revision
        try await first.showPage(1, at: position)
        try first.perform(.mode(.original))
        document = try await first.rememberLocal(in: store, using: files)
    }

    func finish() {
        first.close()
        try? source.remove()
        try? catalog.remove()
    }
}

@Test(.libraryFixture) @MainActor
func savedReplacementNeedsConsentAfterRestartAndKeepsTheOldReadingRecord() async throws {
    let f = try await SavedFixture()
    defer { f.finish() }
    let id = f.first.id
    f.first.close()
    let reader = WindowSession(scope: .ordinary, id: id)
    defer { reader.close() }
    let previous = try await f.store.localFile(f.document, permit: reader.permit())
    let changed = ReferenceManual.pdf(.inserted)
    try changed.write(to: f.file)
    let offer = try #require(
        try await reader.reviewSavedChange(f.document, in: f.store, using: f.files, restoring: true))
    #expect(throws: ReadingError.empty) { try reader.perform(.read) }
    let initial = try await f.store.localFile(f.document, permit: reader.permit())
    #expect(initial.current == f.revision && initial.access == previous.access)
    let result = try await reader.acceptSavedChange(offer, using: f.files)
    #expect(result == .displayed(offer.id))
    let reading = try reader.perform(.read)
    #expect(reading.document == f.document && reading.mode == .original)
    #expect(reading.anchor == SourcePosition(page: 2, offset: 334))
    let latest = try await f.store.localFile(f.document, permit: reader.permit())
    #expect(latest.history.focused[f.revision]?.passage.position == f.position)
    #expect(latest.history.departures?[id]?[f.revision] == f.position)
    #expect(latest.current == offer.id && latest.access != previous.access)
    #expect(try await reader.destination(in: f.store) == .local(f.document))
    let fresh = WindowSession(scope: .ordinary)
    let cold = LibraryStore(root: f.catalog.root, scope: .ordinary)
    let restored = try await fresh.reopenLocal(f.document, from: cold, using: LocalFiles())
    #expect(restored.revision == offer.id && restored.anchor == reading.anchor)
    #expect(try Data(contentsOf: f.file) == changed)
    #expect(f.catalog.files.allSatisfy { !["body", "partial"].contains($0.pathExtension) })
}

@Test(.libraryFixture) @MainActor
func savedReplacementReviewsOnlyTheKnownPathAndRevalidatesBytesAndWindow() async throws {
    let f = try await SavedFixture()
    defer { f.finish() }
    let reader = WindowSession(scope: .ordinary)
    let opening = try await reader.open(OpenPDF(data: ReferenceManual.pdf(.deleted)))
    let other = f.source.root.appending(component: "Other.pdf")
    let bytes = ReferenceManual.pdf(.duplicated)
    try bytes.write(to: other)
    try replaceFile(f.file, contents: bytes)
    let wrong = try await reader.reviewSavedChange(f.document, choosing: other, in: f.store, using: f.files)
    #expect(wrong == nil)
    let offer = try #require(
        try await reader.reviewSavedChange(choosing: f.file, in: f.store, using: f.files))
    let answer = try await reader.acceptSavedChange(offer, selecting: f.file, using: f.files)
    guard case .needsChoice(.ambiguous(let points)) = answer, let target = points.last else {
        Issue.record("Missing passage choices on cold open")
        return
    }
    #expect(try reader.perform(.read).revision == opening.revision)
    #expect(try await f.store.localFile(f.document, permit: reader.permit()).current == f.revision)
    await #expect(throws: ReadingError.stale) {
        try await reader.acceptSavedChange(
            offer, selecting: other, using: f.files, resolution: .match(target))
    }
    try replaceFile(f.file, contents: ReferenceManual.pdf(.deleted))
    await #expect(throws: ReadingError.stale) {
        try await reader.acceptSavedChange(
            offer, selecting: f.file, using: f.files, resolution: .match(target))
    }
    let next = try #require(
        try await reader.reviewSavedChange(choosing: f.file, in: f.store, using: f.files))
    let confirmation = try await reader.acceptSavedChange(next, selecting: f.file, using: f.files)
    guard case .needsChoice(.missing) = confirmation else {
        Issue.record("A deleted passage must require a choice")
        return
    }
    let final = try await reader.acceptSavedChange(
        next, selecting: f.file, using: f.files, resolution: .beginning)
    #expect(final == .displayed(next.id))
    #expect(try reader.perform(.read).anchor.page == 0)
    #expect(try f.first.perform(.read).revision == f.revision)
    await #expect(throws: ReadingError.stale) {
        try await reader.acceptSavedChange(next, selecting: f.file, using: f.files)
    }
}

@Test(.libraryFixture) @MainActor
func savedReplacementRejectsAChangedDefaultPositionOrAReaderThatMovedOn() async throws {
    let f = try await SavedFixture()
    defer { f.finish() }
    let reader = WindowSession(scope: .ordinary)
    let new = ReferenceManual.pdf(.inserted)
    try new.write(to: f.file)
    let stale = try #require(try await reader.reviewSavedChange(f.document, in: f.store, using: f.files))
    try await f.first.showPage(3)
    try await f.store.save(f.first.captureProgress(.focusedNavigation))
    await #expect(throws: ReadingError.stale) { try await reader.acceptSavedChange(stale, using: f.files) }
    let next = try #require(try await reader.reviewSavedChange(f.document, in: f.store, using: f.files))
    let unrelated = try await reader.open(OpenPDF(data: new))
    await #expect(throws: ReadingError.stale) { try await reader.acceptSavedChange(next, using: f.files) }
    #expect(try reader.perform(.read).document == unrelated.document)
    #expect(try await f.store.localFile(f.document, permit: reader.permit()).current == f.revision)
}

@Test(.libraryFixture) @MainActor
func savedReplacementDiesWithPrivateAuthorizationAndStaysInsideItsScope() async throws {
    let f = try await SavedFixture(.protected)
    defer { f.finish() }
    let ordinary = WindowSession(scope: .ordinary)
    try ReferenceManual.pdf(.inserted, sentinel: f.marker).write(to: f.file)
    await #expect(throws: ReadingError.restricted) {
        _ = try await ordinary.reviewSavedChange(f.document, in: f.store, using: f.files)
    }
    let pending = try await f.first.reviewSavedChange(f.document, in: f.store, using: f.files)
    let offer = try #require(pending)
    f.first.lock()
    await #expect(throws: ReadingError.locked) { try await f.first.acceptSavedChange(offer, using: f.files) }
    try await f.first.unlock()
    await #expect(throws: ReadingError.stale) { try await f.first.acceptSavedChange(offer, using: f.files) }
    let hidden = try !MarkerCheck(f.marker).detectsFiles(in: f.catalog.root)
    #expect(hidden)
}
