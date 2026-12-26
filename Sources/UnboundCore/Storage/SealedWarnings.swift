import Foundation

/// Only previously sealed warning bytes survive revocation. Lock never joins
/// this worker. A clean quit, or the next authorized check, can retry it.
@MainActor final class WarningWrites {
    private var pending: [UUID: CatalogDatabase.SealedWarning] = [:]
    private var worker: Task<Bool, Never>?
    var hasPending: Bool { !pending.isEmpty }

    func discard() {
        pending.removeAll()
        worker?.cancel()
    }

    func enqueue(_ warning: CatalogDatabase.SealedWarning, in store: LibraryStore) {
        pending[warning.id] = warning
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
                    try await store.record(notice)
                    pending[notice.id] = nil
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

    fileprivate func record(_ warning: CatalogDatabase.SealedWarning) throws {
        try warning.append(to: files)
    }
}
