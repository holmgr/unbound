import Foundation
import os

/// A shared ordinary transfer must not borrow the lifetime of the first
/// reader. Revoke its work-only permit synchronously with the last reader.
/// Private transfers always run with the originating session's exact grant.
private final class OrdinarySubscribers: Sendable {
    let permit = SessionPermit()
    private let members = OSAllocatedUnfairLock<Set<UUID>?>(initialState: [])

    func join(_ id: UUID) -> Bool {
        members.withLock { $0?.insert(id).inserted == true }
    }

    func leave(_ id: UUID) {
        let last = members.withLock { group in
            guard group?.remove(id) != nil, group?.isEmpty == true else { return false }
            group = nil
            return true
        }
        if last { permit.revoke() }
    }
}

/// One queue per store. A request can feed multiple readers, but it never
/// grants a new view. An explicit validation still needs its own open ticket.
actor PublisherChecks {
    typealias Progress = @Sendable (TransferProgress) async -> Void
    private typealias Outcome = Result<RefreshResult?, any Error>

    private struct Subscriber: Sendable {
        let permit: SessionPermit
        let progress: Progress
        let continuation: CheckedContinuation<RefreshResult?, any Error>
        let hook: UUID
    }

    private struct Work {
        let id = UUID()
        let client: LinkedLibrary
        let document: UUID
        let automatic: Bool
        let trigger: RefreshTrigger?
        let owner: SessionPermit
        let ordinary: OrdinarySubscribers?
        var waiting: [UUID: Subscriber] = [:]
        var worker: Task<Void, Never>?

        func accepts(_ other: Work) -> Bool {
            guard document == other.document, automatic == other.automatic, trigger == other.trigger,
                client.transportID == other.client.transportID, worker?.isCancelled != true,
                (try? owner.check()) != nil
            else { return false }
            return owner === other.owner || client.store.scope == .ordinary
        }
    }

    private var jobs: [Work] = []

    /// Queued checks will read the preference when their slot opens.
    /// Cancel only the automatic transfer that has already reserved a slot.
    func stopAutomatic(for document: UUID) {
        for job in jobs where job.document == document && job.automatic {
            job.worker?.cancel()
        }
    }

    func subscribers(for id: UUID) -> Int {
        jobs.reduce(0) { $0 + ($1.document == id ? $1.waiting.count : 0) }
    }

    func run(
        _ document: UUID, using client: LinkedLibrary, permit: SessionPermit,
        automatic: Bool, trigger: RefreshTrigger?, progress: @escaping Progress
    ) async throws -> RefreshResult? {
        try permit.require(client.store.scope)
        let subscriber = UUID()
        let result: RefreshResult? = try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try permit.check()
            return try await withCheckedThrowingContinuation { continuation in
                let ordinary = client.store.scope == .ordinary ? OrdinarySubscribers() : nil
                let request = Work(
                    client: client, document: document, automatic: automatic, trigger: trigger,
                    owner: ordinary?.permit ?? permit, ordinary: ordinary)
                let index =
                    jobs.firstIndex {
                        $0.accepts(request) && ($0.ordinary?.join(subscriber) ?? true)
                    } ?? jobs.endIndex
                if index == jobs.endIndex { _ = ordinary?.join(subscriber) }
                let group = index == jobs.endIndex ? ordinary : jobs[index].ordinary
                do {
                    let hook = try permit.cancelOnRevoke { [weak self] in
                        group?.leave(subscriber)
                        Task { await self?.withdraw(subscriber) }
                    }
                    if index == jobs.endIndex { jobs.append(request) }
                    jobs[index].waiting[subscriber] = Subscriber(
                        permit: permit, progress: progress, continuation: continuation, hook: hook)
                    startReady()
                } catch {
                    group?.leave(subscriber)
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: { [weak self] in
            Task { await self?.withdraw(subscriber) }
        }
        try permit.check()
        try Task.checkCancellation()
        return result
    }

    /// Keep a cancelled worker's slot until its transfer has unwound. A new
    /// request for that document cannot race the previous attempt's cleanup.
    private func withdraw(_ subscriber: UUID) {
        guard let index = jobs.firstIndex(where: { $0.waiting[subscriber] != nil }),
            let leaving = jobs[index].waiting[subscriber]
        else { return }
        if jobs[index].waiting.count == 1, let worker = jobs[index].worker {
            worker.cancel()
            return
        }
        leaving.permit.finished(leaving.hook)
        jobs[index].ordinary?.leave(subscriber)
        jobs[index].waiting[subscriber] = nil
        if jobs[index].waiting.isEmpty { jobs.remove(at: index) }
        do {
            try leaving.permit.check()
            leaving.continuation.resume(throwing: CancellationError())
        } catch { leaving.continuation.resume(throwing: error) }
    }

    private func startReady() {
        var running = Set(jobs.compactMap { $0.worker == nil ? nil : $0.document })
        for i in jobs.indices where running.count < 2 && !running.contains(jobs[i].document) {
            let job = jobs[i]
            running.insert(job.document)
            jobs[i].worker = Task {
                let outcome: Outcome
                do {
                    try Task.checkCancellation()
                    let attempt = try await job.client.store.prepareRefresh(
                        job.document, permit: job.owner, automatic: job.automatic, trigger: job.trigger)
                    let result = try await job.client.check(attempt, automatic: job.automatic) {
                        [id = job.id] event in
                        await self.report(event, for: id)
                    }
                    outcome = .success(result)
                } catch is CheckDeferred {
                    outcome = .success(nil)
                } catch {
                    outcome = .failure(error)
                }
                finish(job.id, outcome: outcome)
            }
        }
    }

    private func report(_ value: TransferProgress, for id: UUID) async {
        guard let current = jobs.first(where: { $0.id == id }) else { return }
        for (key, observer) in current.waiting {
            guard !Task.isCancelled, (try? observer.permit.check()) != nil,
                jobs.contains(where: { $0.id == id && $0.waiting[key] != nil })
            else { continue }
            await observer.progress(value)
        }
    }

    private func finish(_ id: UUID, outcome: Outcome) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        let work = jobs.remove(at: index)
        for (subscriber, consumer) in work.waiting {
            consumer.permit.finished(consumer.hook)
            work.ordinary?.leave(subscriber)
            do {
                try consumer.permit.check()
                try Task.checkCancellation()
                consumer.continuation.resume(with: outcome)
            } catch { consumer.continuation.resume(throwing: error) }
        }
        startReady()
    }
}
