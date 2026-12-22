import AppKit
import UnboundCore

@MainActor protocol PublisherActivity: AnyObject {
    var shouldDefer: Bool { get }
    func schedule(_ job: @escaping @MainActor @Sendable () async -> LinkedLibrary.ScheduledPass)
    func invalidate()
}

/// No daemon, shared private credentials or extra authentication prompt.
/// Each pass borrows one live permit until it finishes or the window locks.
@MainActor final class ScheduledChecks: NSObject {
    private struct Pass {
        let id: UUID
        let permit: SessionPermit
        let task: Task<LinkedLibrary.ScheduledPass, Never>
    }
    private let ordinary: LinkedLibrary
    private let personal: LinkedLibrary
    private let windows: PrivateWindows
    private let workspace: NotificationCenter
    private let activity: any PublisherActivity
    private var running: [Protection: Pass] = [:]
    private var lifetime: WindowSession?

    init(
        ordinary: LinkedLibrary, personal: LinkedLibrary, windows: PrivateWindows,
        workspace: NotificationCenter, activity: any PublisherActivity
    ) {
        self.ordinary = ordinary
        self.personal = personal
        self.windows = windows
        self.workspace = workspace
        self.activity = activity
    }

    func start() {
        guard lifetime == nil else { return }
        let owner = WindowSession(scope: .ordinary)
        lifetime = owner
        workspace.addObserver(
            self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
        windows.afterUnlock = { [weak self, weak owner] grant in
            guard let self, let owner, self.lifetime === owner else { return }
            _ = self.enqueue(self.personal, using: grant)
        }
        activity.schedule { [weak self, weak owner] in
            guard let self, let owner, self.lifetime === owner else { return .finished }
            let passes = self.checkLibraries()
            var result = LinkedLibrary.ScheduledPass.finished
            for pass in passes where await pass.task.value == .deferred { result = .deferred }
            return self.lifetime === owner ? result : .finished
        }
        _ = checkLibraries()
    }

    func stop() {
        guard let owner = lifetime else { return }
        lifetime = nil
        workspace.removeObserver(self)
        windows.afterUnlock = nil
        owner.close()
        for pass in running.values { pass.task.cancel() }
        running.removeAll()
        activity.invalidate()
    }

    @objc private func wake(_ notification: Notification) {
        _ = checkLibraries()
    }

    private func checkLibraries() -> [Pass] {
        guard let grant = try? lifetime?.permit() else { return [] }
        var passes = [enqueue(ordinary, using: grant)]
        if let authorized = windows.activePermit() {
            passes.append(enqueue(personal, using: authorized))
        }
        return passes
    }

    private func enqueue(_ client: LinkedLibrary, using permit: SessionPermit) -> Pass {
        let scope = client.store.scope
        if let pass = running[scope], (try? pass.permit.check()) != nil { return pass }
        let id = UUID()
        let task = Task<LinkedLibrary.ScheduledPass, Never>(priority: .background) { [weak self] in
            defer {
                if self?.running[scope]?.id == id { self?.running[scope] = nil }
            }
            do {
                return try await client.runScheduledChecks(permit: permit) { [weak self] in
                    self?.activity.shouldDefer ?? true
                }
            } catch {
                // A revoked grant ends this pass. A library that couldn't open
                // will be checked again after the next wake, tick or unlock.
                return .finished
            }
        }
        let pass = Pass(id: id, permit: permit, task: task)
        running[scope] = pass
        return pass
    }
}
