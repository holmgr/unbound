import Foundation
import Observation
import UnboundCore

@MainActor @Observable
public final class LocalReview: ReadingSurface {
    public enum Notice: Equatable {
        case none, available, later, moved, removed, unavailable
        case choose(PassageMatch)
    }
    private var quiet = false
    public private(set) var notice = Notice.none {
        didSet { if oldValue != notice { quiet = false } }
    }
    public var showsNotice: Bool { notice != .none && notice != .later && !quiet }
    public var hasOffer: Bool { offer != nil }
    public func dismissNotice() { quiet = true }
    public func showNotice() { quiet = false }

    public private(set) var isChecking = false

    public var isMonitoring: Bool { monitor?.isActive == true }
    private var monitor: LocalMonitor?
    private(set) var offer: LocalReplacement?
    private let files: LocalFiles
    private let session: WindowSession
    @ObservationIgnored private var current = UUID()
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var debounce: Task<Void, Never>?

    init(session: WindowSession, files: LocalFiles) {
        self.session = session
        self.files = files
    }

    func attach() async {
        clearReading()
        guard let reading = try? session.perform(.read), reading.origin == .local else { return }
        let id = current
        do {
            try session.bind(self, to: reading.revision)
            let token = try await session.monitorLocal(using: files) { [weak self] in self?.receive($0) }
            guard current == id else {
                token.clearReading()
                return
            }
            monitor = token
        } catch {
            if current == id && !Task.isCancelled { notice = .unavailable }
        }
    }

    private func receive(_ event: LocalFileEvent) {
        debounce?.cancel()
        switch event {
        case .moved:
            stopCheck()
            offer = nil
            notice = .moved
        case .changed, .removed:
            guard notice != .moved else { return }
            // A coordinated replacement can first signal deletion. Confirm a
            // missing file only by reading again after the writer finishes.
            let prior = work
            debounce = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
                await prior?.value
                guard !Task.isCancelled else { return }
                self?.check()
            }
        }
    }

    @discardableResult
    public func check() -> Task<Void, Never>? {
        guard isMonitoring, notice != .moved, let grant = try? session.permit() else { return nil }
        stopCheck()
        let id = current
        isChecking = true
        let check = Task { [weak self] in
            guard let self, self.current == id else { return }
            defer {
                if self.current == id {
                    self.work = nil
                    self.isChecking = false
                }
            }
            do {
                let latest = try await self.session.replacement(using: self.files)
                guard self.current == id, (try? self.session.validate(grant)) != nil else { return }
                if let latest, let previous = self.offer, latest.matches(previous) { return }
                self.offer = latest
                self.notice = latest == nil ? .none : .available
            } catch {
                guard self.current == id, (try? self.session.validate(grant)) != nil, !Task.isCancelled else {
                    return
                }
                self.offer = nil
                self.notice = (error as? LocalFailure) == .missing ? .removed : .unavailable
            }
        }
        work = check
        return check
    }

    @discardableResult
    public func checkOnReturn() -> Task<Bool, Never>? {
        guard let monitor, monitor.isActive, notice != .moved, !isChecking else { return nil }
        let id = current
        return Task { [weak self] in
            guard await monitor.hasChanged(), let self, self.current == id,
                let review = self.check()
            else { return false }
            await review.value
            return monitor.isActive
        }
    }

    public func later() {
        guard offer != nil else { return }
        notice = .later
    }

    func choose(_ match: PassageMatch, for change: LocalReplacement) {
        guard let offer, offer.matches(change) else { return }
        notice = .choose(match)
    }

    private func stopCheck() {
        current = UUID()
        isChecking = false
        work?.cancel()
        work = nil
        debounce?.cancel()
        debounce = nil
    }

    public func clearReading() {
        stopCheck()
        monitor?.clearReading()
        monitor = nil
        offer = nil
        notice = .none
    }
}
