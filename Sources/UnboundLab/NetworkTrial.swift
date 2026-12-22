import Foundation
import UnboundCore
import UnboundFixtures

@MainActor
private final class StreamProbe {
    var inspected = false
    var failure: TrialError?

    func check(_ event: TransferProgress, mode: String, marker: UUID, owner: WindowSession) async {
        guard !inspected, case .receiving(let bytes, let total) = event, let total, bytes >= 64, bytes < total
        else { return }
        inspected = true
        do {
            try await Experiment.inspect(marker: marker)
            if mode == "write-network-staging" {
                print("LAB:verified")
                fflush(nil)
                kill(getpid(), SIGKILL)
                throw TrialError.storage
            }
            if mode == "write-network-lock" { owner.lock() }
        } catch {
            failure = error as? TrialError ?? .inspection
            owner.lock()
        }
    }
}

extension Experiment {
    static func network(_ mode: String, marker: UUID, owner: WindowSession, store: LibraryStore) async throws
    {
        let trial = StreamProbe()
        let bytes = await Task.detached { ScaleManual.illustrated(sentinel: marker) }.value
        guard MarkerCheck(marker).detects(bytes.prefix(64)) else { throw TrialError.setup }
        let server = try await LocalPublisher.start([
            .init(
                200,
                headers: [
                    "Content-Type": "application/pdf", "Cache-Control": "private",
                    "ETag": "\"\(marker.uuidString)\"",
                ], body: bytes)
        ])
        defer { server.stop() }
        let source = try PublisherURL("https://manuals.example.com/current?id=" + marker.uuidString)
        let client = LinkedLibrary(store: store, route: server.route)
        do {
            let opened = try await owner.openLink(source, using: client) { event in
                await trial.check(event, mode: mode, marker: marker, owner: owner)
            }
            guard mode == "write-network-committed", let item = opened.item,
                opened.reading.summary.title == marker.uuidString
            else { throw TrialError.storage }
            let pinned = try await store.pin(item.id, enabled: true, permit: owner.permit())
            guard pinned.isPinned, pinned.byteCount == bytes.count else { throw TrialError.storage }
            try await owner.showPage(16)
            try await store.save(owner.captureProgress(.focusedNavigation))
            owner.lock()
        } catch ReadingError.stale {
            if let error = trial.failure { throw error }
            guard mode == "write-network-lock", owner.isLocked else { throw TrialError.isolation }
        } catch is TransportFailure {
            throw TrialError.transport
        }
        guard trial.inspected, server.requests.count == 1, (try? owner.permit()) == nil else {
            throw TrialError.isolation
        }
        try await inspect(marker: marker)
        if mode == "write-network-committed" {
            print("LAB:verified")
            fflush(nil)
            kill(getpid(), SIGKILL)
            throw TrialError.storage
        }
    }
}
