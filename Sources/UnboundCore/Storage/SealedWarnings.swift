import Foundation

/// Only previously sealed warning bytes survive revocation. Lock never joins
/// this worker. A clean quit, or the next authorized check, can retry it.
@MainActor final class WarningWrites {
    private struct Pending {
        let warning: CatalogDatabase.SealedWarning
        let registration: RegistrationReceipt?
    }
    private var pending: [UUID: Pending] = [:]
    private var worker: Task<Bool, Never>?
    var hasPending: Bool { !pending.isEmpty }

    func discard() {
        pending.removeAll()
        worker?.cancel()
    }

    func enqueue(
        _ warning: CatalogDatabase.SealedWarning, in store: LibraryStore,
        registration: RegistrationReceipt? = nil
    ) {
        pending[warning.id] = Pending(warning: warning, registration: registration)
        if worker == nil { start(in: store) }
    }

    func finish(in store: LibraryStore) async -> Bool {
        guard hasPending else { return true }
        if worker == nil { start(in: store) }
        return await worker?.value == true
    }

    private func start(in store: LibraryStore) {
        worker = Task {
            defer { worker = nil }
            while let notice = pending.values.first {
                do {
                    try await store.record(notice.warning, registration: notice.registration)
                    pending[notice.warning.id] = nil
                } catch {
                    return false
                }
            }
            return true
        }
    }
}

extension LibraryStore {
    @MainActor public var hasPendingWarnings: Bool { changes.warnings.hasPending }

    @MainActor public func finishWarnings() async -> Bool {
        await changes.warnings.finish(in: self)
    }

    fileprivate func record(
        _ warning: CatalogDatabase.SealedWarning, registration: RegistrationReceipt?
    ) throws {
        // The same store runs registration without suspension. By this turn
        // its receipt is final, even if the original window has already closed.
        if let registration, !registration.committed { return }
        try warning.append(to: files)
    }
}
