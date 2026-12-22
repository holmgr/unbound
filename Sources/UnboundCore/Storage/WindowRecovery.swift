import Foundation
import Observation

@MainActor @Observable
public final class WindowRecovery: ReadingSurface {
    public enum State: Equatable, Sendable {
        case clear
        case interrupted(UUID)
        case acknowledging, unavailable
    }
    public private(set) var state = State.clear
    private let session: WindowSession
    private let store: LibraryStore?
    @ObservationIgnored private var request: UUID?
    @ObservationIgnored private var notice: SaveInterruption?

    public init(session: WindowSession, store: LibraryStore?) {
        self.session = session
        self.store = store
        session.bindWindow(self)
    }

    public func check() async {
        guard request == nil else { return }
        await review(after: nil)
    }

    public func acknowledge(_ id: UUID) async {
        guard request == nil, state == .interrupted(id), let notice, notice.id == id else { return }
        await review(after: notice)
    }

    private func review(after prior: SaveInterruption?) async {
        guard let store, let grant = try? session.permit() else { return }
        let ticket = UUID()
        request = ticket
        defer { if request == ticket { request = nil } }
        if prior != nil { state = .acknowledging }
        do {
            try await store.prepareForReading(permit: grant)
            try session.validate(grant)
            if let prior { try await session.acknowledge(prior) }
            let remaining = try await session.interruptions(in: store)
            try session.validate(grant)
            guard request == ticket else { return }
            notice = remaining
            state = remaining.map { .interrupted($0.id) } ?? .clear
        } catch {
            guard request == ticket, (try? session.validate(grant)) != nil else { return }
            notice = nil
            state = .unavailable
        }
    }

    public func clearReading() {
        request = nil
        notice = nil
        state = .clear
    }
}
