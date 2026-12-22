import Darwin
import Foundation
import UnboundCore
import UnboundFixtures

/// The only permitted source is the synthetic original in the validated scenario profile.
@MainActor
enum LocalRestart {
    private nonisolated static let instant = Date(timeIntervalSince1970: 1_700_000_000)
    private static let target = SourcePosition(page: 1, offset: 322)

    private static func location(_ profile: URL) -> (root: URL, file: URL) {
        let root = profile.appending(component: Operation.recoverLocal.rawValue)
        return (root, root.appending(component: "Gauge.pdf"))
    }

    private static func restoredWindow(_ profile: URL) throws -> WindowSession {
        guard let id = UUID(uuidString: String(profile.lastPathComponent.dropFirst("unbound-".count)))
        else { throw InputError.profileFailure }
        return WindowSession(scope: .ordinary, id: id)
    }

    static func worker(_ phase: ColdRestart.Phase, profile: URL) async throws {
        if phase == .inspect {
            let reader = WindowSession(scope: .ordinary)
            try await inspect(profile, session: reader)
            reader.close()
            return
        }
        let (root, file) = location(profile)
        let reader = try restoredWindow(profile)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        try ReferenceManual.pdf(.original).write(to: file, options: .withoutOverwriting)
        let store = LibraryStore(root: root, scope: .ordinary, now: { instant })
        let files = LocalFiles()
        try await reader.openFile(file, using: files)
        try await reader.rememberLocal(in: store, using: files)
        try await reader.showPage(1, at: target)
        var style = ReaderStyle()
        style.pointSize = 24
        try reader.perform(.style(style))
        try reader.perform(.mode(.original))
        try await store.save(reader.captureProgress(.focusedNavigation))
        try await reader.showPage(2)
        try await store.save(reader.captureProgress(.restoreWindow))
        kill(getpid(), SIGKILL)
        throw InputError.profileFailure
    }

    static func inspect(_ profile: URL, session: WindowSession) async throws {
        let (root, file) = location(profile)
        let store = LibraryStore(root: root, scope: .ordinary, now: { instant })
        let grant = try session.permit()
        let report = try await store.recover(permit: grant)
        let items = try await store.localItems(permit: grant)
        guard report.stages == 0, report.orphans == 0, report.missing == 0, report.interrupted == 0,
            items.count == 1, let id = items.first?.id, try await store.documentIDs(permit: grant).isEmpty
        else { throw InputError.profileFailure }
        let window = try restoredWindow(profile)
        defer { window.close() }
        guard try await window.destination(in: store) == .local(id),
            try await session.destination(in: store) == nil
        else { throw InputError.profileFailure }
        let prior = try await window.reopenLocal(id, from: store, using: LocalFiles(), restoring: true)
        guard prior.anchor.page == 2, prior.mode == .original, prior.style.pointSize == 24
        else { throw InputError.profileFailure }
        let reading = try await session.reopenLocal(id, from: store, using: LocalFiles())
        let source = ReferenceManual.pdf(.original)
        guard reading.origin == .local, reading.mode == .original, reading.anchor == target,
            reading.style.pointSize == 24, try session.originalBytes(for: reading.revision) == source,
            try Data(contentsOf: file) == source
        else { throw InputError.profileFailure }
    }
}
