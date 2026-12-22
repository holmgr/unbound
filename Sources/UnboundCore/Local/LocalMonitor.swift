import Foundation
import os

public enum LocalFileEvent: Sendable { case changed, moved, removed }

@MainActor public final class LocalMonitor: ReadingSurface {
    public var isActive: Bool { unbind != nil }
    private var unbind: (() -> Void)?
    private var listener: Task<Void, Never>?

    private var inspect: (@Sendable () async throws -> FileStamp?)?
    private var lastStamp: FileStamp?

    fileprivate init(
        presenter: LocalPresenter, files: LocalFiles, source: LocalSource,
        permit: SessionPermit, acquired: Bool
    ) {
        let url = source.url
        lastStamp = source.stamp
        inspect = {
            try await files.currentStamp(presenter, at: url, permit: permit)
        }
        unbind = {
            presenter.stop()
            Task { await files.stopPresenting(presenter, at: url, acquired: acquired) }
        }
    }

    fileprivate func listen(
        to stream: AsyncStream<LocalFileEvent>, session: WindowSession, opening: UUID,
        onChange: @escaping @MainActor (LocalFileEvent) -> Void
    ) {
        listener = Task { [weak session, weak self] in
            for await event in stream {
                guard !Task.isCancelled, self?.isActive == true, let session,
                    (try? session.requireOpening(opening)) != nil
                else { return }
                onChange(event)
            }
        }
    }

    package func hasChanged() async -> Bool {
        guard let inspect else { return false }
        do {
            let present = try await inspect()
            guard isActive, present != lastStamp else { return false }
            lastStamp = present
            return true
        } catch { return false }
    }

    public func clearReading() {
        inspect = nil
        lastStamp = nil
        listener?.cancel()
        listener = nil
        unbind?()
        unbind = nil
    }

    isolated deinit { clearReading() }
}

/// Never coordinate a read from inside a presenter callback. The writer may
/// still be waiting for this queue. Only a bounded, path-free signal crosses it.
final class LocalPresenter: NSObject, NSFilePresenter, Sendable {
    private let location: OSAllocatedUnfairLock<URL?>
    private let events: AsyncStream<LocalFileEvent>.Continuation
    let presentedItemOperationQueue: OperationQueue

    init(_ url: URL, events: AsyncStream<LocalFileEvent>.Continuation) {
        self.events = events
        location = OSAllocatedUnfairLock(initialState: url)
        presentedItemOperationQueue = OperationQueue()
        presentedItemOperationQueue.maxConcurrentOperationCount = 1
        presentedItemOperationQueue.qualityOfService = .utility
    }

    var presentedItemURL: URL? { location.withLock { $0 } }
    func presentedItemDidChange() { events.yield(.changed) }

    func presentedItemDidMove(to newURL: URL) {
        location.withLock { if $0 != nil { $0 = newURL } }
        events.yield(.moved)
    }

    func accommodatePresentedItemDeletion(completionHandler: @escaping @Sendable ((any Error)?) -> Void) {
        events.yield(.removed)
        completionHandler(nil)
    }

    func stop() {
        events.finish()
        location.withLock { $0 = nil }
    }
}

extension WindowSession {
    public func monitorLocal(using files: LocalFiles, onChange: @escaping @MainActor (LocalFileEvent) -> Void)
        async throws -> LocalMonitor
    {
        let grant = try permit()
        let current = try localOpening()
        let revision = try perform(.read).revision
        let stream = AsyncStream<LocalFileEvent>.makeStream(bufferingPolicy: .bufferingNewest(8))
        let presenter = LocalPresenter(current.file.url, events: stream.continuation)
        let acquired = try await files.startPresenting(presenter, source: current.file, permit: grant)
        let monitor = LocalMonitor(
            presenter: presenter, files: files, source: current.file, permit: grant, acquired: acquired)
        do {
            try validate(grant)
            try Task.checkCancellation()
            try requireOpening(current.id)
            try bind(monitor, to: revision)
            monitor.listen(to: stream.stream, session: self, opening: current.id, onChange: onChange)
            return monitor
        } catch {
            monitor.clearReading()
            throw error
        }
    }
}
