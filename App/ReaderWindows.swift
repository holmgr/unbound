import AppKit
import UnboundCore
import UnboundRendering

/// SwiftUI can remove the last scene before AppKit asks to quit. Retain
/// ordinary readers only while completing work that the reader already chose.
@MainActor final class ReaderWindows {
    private let active = NSHashTable<ReaderWindow>.weakObjects()
    private var closing: [ObjectIdentifier: Task<Void, Never>] = [:]
    private let retryOnClose: @MainActor () -> Bool

    init(retryOnClose: @escaping @MainActor () -> Bool = ReaderWindows.offerRetry) {
        self.retryOnClose = retryOnClose
    }

    var hasPendingWrites: Bool {
        !closing.isEmpty || active.allObjects.contains { $0.hasPendingWrites }
    }

    func attach(_ reader: ReaderWindow) {
        guard !reader.session.isClosed else { return }
        active.add(reader)
    }

    func close(_ reader: ReaderWindow) {
        let id = ObjectIdentifier(reader)
        guard closing[id] == nil, !reader.session.isClosed else { return }
        active.remove(reader)
        guard reader.session.scope == .ordinary, reader.hasPendingWrites else {
            // Private revocation must never wait for disk or a confirmation.
            reader.close()
            return
        }
        reader.cancelOpen()
        closing[id] = Task {
            defer {
                reader.close()
                closing[id] = nil
            }
            while !(await reader.finishWrites()) {
                guard retryOnClose() else { return }
                reader.retryWrite()
            }
        }
    }

    func finishWrites() async -> Bool {
        while hasPendingWrites {
            if let job = closing.values.first {
                await job.value
            } else if let reader = active.allObjects.first(where: { $0.hasPendingWrites }) {
                if !(await reader.finishWrites()) && active.contains(reader) { return false }
            }
        }
        return true
    }

    func needsTerminationWait(including protectedLibrary: LibraryStore) -> Bool {
        hasPendingWrites || protectedLibrary.hasPendingWarnings
    }

    func finishForTermination(including protectedLibrary: LibraryStore) async -> Bool {
        // Private windows are already covered and revoked. Only a sealed
        // warning can remain, even if its window closed before the quit.
        repeat {
            let saved = await finishWrites()
            let recorded = await protectedLibrary.finishWarnings()
            guard saved && recorded else { return false }
        } while needsTerminationWait(including: protectedLibrary)
        return true
    }

    private static func offerRetry() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Couldn’t save your reading position"
        alert.informativeText =
            "Check that this Mac has available storage and try again. Closing without saving may lose your latest position."
        alert.addButton(withTitle: "Try Again")
        alert.addButton(withTitle: "Close Without Saving").hasDestructiveAction = true
        return alert.runModal() == .alertFirstButtonReturn
    }
}
