import Foundation
import Observation
import os

package protocol WindowClock: Sendable {
    var now: ContinuousClock.Instant { get }
    @MainActor func sleep(until deadline: ContinuousClock.Instant) async throws
}

private struct SystemWindowClock: WindowClock {
    var now: ContinuousClock.Instant { ContinuousClock.now }
    func sleep(until deadline: ContinuousClock.Instant) async throws {
        try await ContinuousClock().sleep(until: deadline)
    }
}

/// Workers enforce the same absolute deadline even if delivery of the UI timer is delayed.
final class WindowDeadline: Sendable {
    private static let timeout: Duration = .seconds(300)
    private let clock: any WindowClock
    private let end: OSAllocatedUnfairLock<ContinuousClock.Instant>

    init(_ clock: any WindowClock) {
        self.clock = clock
        end = OSAllocatedUnfairLock(initialState: clock.now.advanced(by: Self.timeout))
    }

    var due: ContinuousClock.Instant { end.withLock { $0 } }
    var expired: Bool { end.withLock { clock.now >= $0 } }

    func extendIfActive() -> Bool {
        end.withLock { until in
            let now = clock.now
            guard now < until else { return false }
            until = now.advanced(by: Self.timeout)
            return true
        }
    }
}

@MainActor @Observable
public final class WindowProtection {
    public enum Issue: Sendable { case cancelled, unavailable }
    public enum State: Equatable, Sendable {
        case locked(Issue? = nil)
        case setup, authenticating, unlocked
    }

    public private(set) var state = State.locked()
    public let session: WindowSession
    private let clock: any WindowClock
    private let visible: @MainActor () -> Bool
    private let cover: @MainActor () -> Void
    @ObservationIgnored private var bound = false
    @ObservationIgnored private var attempt: UUID?
    @ObservationIgnored private var challenge: Task<Void, Never>?
    @ObservationIgnored private var deadline: WindowDeadline?
    @ObservationIgnored private var alarm: Task<Void, Never>?

    public convenience init?(
        session: WindowSession, visible: @escaping @MainActor () -> Bool,
        cover: @escaping @MainActor () -> Void
    ) {
        self.init(session: session, clock: SystemWindowClock(), visible: visible, cover: cover)
    }

    package init?(
        session: WindowSession, clock: any WindowClock,
        visible: @escaping @MainActor () -> Bool, cover: @escaping @MainActor () -> Void
    ) {
        self.session = session
        self.clock = clock
        self.visible = visible
        self.cover = cover
        guard session.bindProtection(self) else { return nil }
        bound = true
    }

    isolated deinit {
        if bound {
            challenge?.cancel()
            alarm?.cancel()
            session.lock()
            if state == .unlocked { cover() }
        }
    }

    public func showSetup() {
        guard case .locked = state, !session.isClosed, visible() else { return }
        state = .setup
    }

    @discardableResult public func approveSetup() -> Task<Void, Never>? {
        guard state == .setup else { return nil }
        return begin(setup: true)
    }

    @discardableResult public func unlock() -> Task<Void, Never>? {
        guard case .locked = state else { return nil }
        return begin(setup: false)
    }

    private func begin(setup: Bool) -> Task<Void, Never>? {
        guard !session.isClosed, visible() else { return nil }
        let id = UUID()
        attempt = id
        state = .authenticating
        let work = Task { [weak self, session] in
            guard self?.attempt == id else { return }
            do {
                try await session.authorize(request: id, setup: setup)
                guard let self, self.attempt == id else { return }
                guard !Task.isCancelled, self.visible() else {
                    session.lock()
                    return
                }
                self.attempt = nil
                self.challenge = nil
                self.state = .unlocked
            } catch {
                guard let self, self.attempt == id else { return }
                self.attempt = nil
                self.challenge = nil
                self.state =
                    self.visible()
                    ? .locked(error as? ReadingError == .cancelled ? .cancelled : .unavailable) : .locked()
            }
        }
        challenge = work
        return work
    }

    func accepts(_ request: UUID) -> Bool {
        attempt == request && state == .authenticating && visible()
    }

    public func cancel() {
        switch state {
        case .setup: state = .locked()
        case .authenticating:
            session.lock()
            state = .locked(.cancelled)
        case .locked, .unlocked: return
        }
    }

    public func lock() { session.lock() }

    /// The session has revoked the grant. Cover before releasing documents or calling view cleanup.
    func willRevoke() {
        if state == .unlocked { cover() }
        attempt = nil
        challenge?.cancel()
        challenge = nil
        alarm?.cancel()
        alarm = nil
        deadline = nil
        state = .locked()
    }

    public func recordActivity() {
        guard state == .unlocked else { return }
        guard deadline?.extendIfActive() == true else {
            lock()
            return
        }
    }

    func checkIdle() {
        if deadline?.expired == true { lock() }
    }

    /// One sleeper per grant. Input only moves the deadline, never queues another task.
    func startIdlePeriod() -> WindowDeadline {
        let period = WindowDeadline(clock)
        deadline = period
        alarm = Task { [weak self, clock] in
            while !Task.isCancelled, let due = self?.deadline?.due {
                do { try await clock.sleep(until: due) } catch {
                    if !Task.isCancelled { self?.lock() }
                    return
                }
                guard !Task.isCancelled else { return }
                self?.checkIdle()
            }
        }
        return period
    }
}
