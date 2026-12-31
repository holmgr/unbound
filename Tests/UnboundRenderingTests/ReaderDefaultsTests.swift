import AppKit
import CryptoKit
import Foundation
import Testing
import UnboundCore
import UnboundFixtures

@testable import UnboundRendering

@MainActor
private final class Owner: SessionAuthenticating {
    func authenticate() async throws -> SymmetricKey { SymmetricKey(size: .bits256) }
    func cancel() {}
}

@Test @MainActor
func readerDefaultsApplyOnFirstPresentationAndNeverPersistDocumentValues() async throws {
    let domain = "com.holmgr.Unbound.Test." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let file = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString + ".pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let first = ReaderWindow(session: WindowSession(scope: .ordinary), defaults: defaults)
    await first.openFile(file).value
    let hit = try #require(try await first.session.find("Compare the two readings"))
    try await first.display.visit(hit)
    var style = ReaderStyle()
    style.pointSize = 24
    style.measure = 570
    style.lineHeight = 1.75
    style.face = .sans
    style.palette = .sepia
    try first.setStyle(style)
    try first.setDimming(true)
    #expect(first.display.reading?.style == style)
    #expect(first.display.reading?.anchor == hit.position)
    #expect(first.display.focus?.selectionLength == hit.utf16Count)
    var invalid = style
    invalid.pointSize = 100
    #expect(throws: ReadingError.invalidStyle) { try first.setStyle(invalid) }
    #expect(first.display.reading?.style == style)
    let saved = try #require(defaults.persistentDomain(forName: domain))
    #expect(Set(saved.keys) == ["readerStyle", "dimOriginal"])
    let encoded = try #require(saved["readerStyle"] as? Data)
    #expect(try JSONDecoder().decode(ReaderStyle.self, from: encoded) == style)
    #expect(String(decoding: encoded, as: UTF8.self).contains(file.lastPathComponent) == false)
    let second = ReaderWindow(session: WindowSession(scope: .ordinary), defaults: defaults)
    defer { second.close() }
    await second.openFile(file).value
    #expect(second.display.reading?.style == style)
    #expect(second.dimOriginal)
    try second.setStyle(ReaderStyle())
    #expect(first.display.reading?.style == style)
    first.close()
    #expect(throws: ReadingError.closed) { try first.setDimming(false) }
    #expect(throws: ReadingError.closed) { try first.setStyle(style) }
    defaults.set(try JSONEncoder().encode(invalid), forKey: "readerStyle")
    let fresh = ReaderWindow(session: WindowSession(scope: .ordinary), defaults: defaults)
    defer { fresh.close() }
    await fresh.openFile(file).value
    #expect(fresh.display.reading?.style == ReaderStyle())
    #expect(fresh.problem == nil)
}

@Test @MainActor
func protectedStyleChangesStayOutsideOrdinaryDefaultsAndRequireLiveAuthority() async throws {
    let domain = "com.holmgr.Unbound.Test." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    defaults.set(true, forKey: "dimOriginal")
    let owner = WindowSession(scope: .protected, authenticator: Owner())
    let reader = ReaderWindow(session: owner, defaults: defaults)
    defer { reader.close() }
    #expect(!reader.dimOriginal)
    #expect(throws: ReadingError.locked) { try reader.setDimming(true) }
    try await owner.unlock()
    try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    try await reader.display.presentCurrent()
    var style = ReaderStyle()
    style.palette = .paper
    try reader.setStyle(style)
    try reader.setDimming(false)
    #expect(reader.display.reading?.style == style)
    #expect(defaults.data(forKey: "readerStyle") == nil)
    #expect(defaults.bool(forKey: "dimOriginal"))
    owner.lock()
    #expect(throws: ReadingError.locked) { try reader.setStyle(ReaderStyle()) }
    #expect(throws: ReadingError.locked) { try reader.setDimming(true) }
}

@Test @MainActor
func readerLockDropsFailedFileGrantsAndPendingRequestsEvenWithoutAVisiblePage() async throws {
    let owner = WindowSession(scope: .protected, authenticator: Owner())
    let reader = ReaderWindow(session: owner)
    defer { reader.close() }
    let file = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString + ".pdf")
    for _ in 0..<2 {
        try await owner.unlock()
        await reader.openFile(file).value
        #expect(reader.problem == .missing && reader.canRetry)
        reader.showsDropTarget = true
        owner.lock()
        #expect(reader.problem == nil && !reader.canRetry && !reader.showsDropTarget)
        #expect(reader.retry() == nil)
    }

    try await owner.unlock()
    let job = reader.openFile(file)
    #expect(reader.isOpening)
    owner.lock()
    #expect(!reader.isOpening)
    try await owner.unlock()
    await job.value
    #expect(reader.display.reading == nil && reader.problem == nil && !reader.canRetry)
    try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original)))
    try await reader.display.presentCurrent()
    try reader.setDimming(true)
    await reader.openFile(file).value
    owner.lock()
    #expect(!reader.dimOriginal && reader.problem == nil && !reader.canRetry)
    #expect(reader.display.reading == nil)
}

@Test(.readerFixture) @MainActor
func originalZoomStaysOutOfDefaultsAndIsRevokedWithItsWindow() async throws {
    _ = NSApplication.shared
    let domain = "com.holmgr.Unbound.Test." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let first = ReaderWindow(session: WindowSession(scope: .ordinary), defaults: defaults)
    let second = ReaderWindow(
        session: WindowSession(scope: .protected, authenticator: Owner()), defaults: defaults)
    defer {
        first.close()
        second.close()
    }
    let request = OpenPDF(data: ReferenceManual.pdf(.original), mode: .original)
    func mount(_ window: ReaderWindow) async throws -> OriginalReader {
        let current = try await window.session.open(request)
        try await window.display.presentCurrent()
        let view = OriginalReader(frame: NSRect(x: 0, y: 0, width: 820, height: 610), owner: window.session)
        try view.display(current.revision, at: current.anchor, scheme: .light)
        try window.zoom.attach(view)
        return view
    }
    let ordinary = try await mount(first)
    first.zoom.perform(.actualSize)
    ordinary.isHidden = true
    ordinary.setFrameSize(NSSize(width: 720, height: 600))
    await withCheckedContinuation { ready in DispatchQueue.main.async { ready.resume() } }
    #expect(!first.zoom.canPerform(.fit))
    ordinary.isHidden = false
    #expect(first.zoom.canPerform(.fit))
    try await second.session.unlock()
    let old = try await mount(second)
    #expect(old.pdf.autoScales)
    second.zoom.perform(.zoomIn)
    #expect(!old.pdf.autoScales && ordinary.pdf.scaleFactor == 1)
    second.session.lock()
    #expect(!second.zoom.canPerform(.fit))
    try await second.session.unlock()
    let fresh = try await mount(second)
    old.zoom(.zoomOut)
    #expect(fresh.pdf.autoScales)
    #expect(ordinary.pdf.scaleFactor == 1 && first.zoom.canPerform(.fit))
    #expect(defaults.persistentDomain(forName: domain)?.isEmpty != false)
}
