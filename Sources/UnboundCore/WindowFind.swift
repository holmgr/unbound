import Foundation
import Observation

@MainActor @Observable
public final class WindowFind: ReadingSurface {
    public enum State: Equatable {
        case ready
        case searching(checked: Int, total: Int)
        case found(page: Int, wrapped: Bool)
        case noMatches, tooLong, unavailable
    }

    private let display: ReadingPresentation
    public private(set) var focus: UUID?
    public private(set) var query = ""
    public private(set) var state: State = .ready
    public var isSearching: Bool {
        if case .searching = state { return true }
        return false
    }
    public var canSearch: Bool {
        focus != nil && state != .tooLong && !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var isProtected: Bool { display.session.scope == .protected }
    @ObservationIgnored private weak var editor: (any ReadingSurface)?
    @ObservationIgnored private var last: SearchHit?
    @ObservationIgnored private var request: UUID?
    @ObservationIgnored private var job: Task<Void, Never>?

    public init(display: ReadingPresentation) { self.display = display }

    public func begin() throws(ReadingError) {
        let reading = try display.session.perform(.inspect)
        guard reading.summary.allowsCopy else { throw .restricted }
        guard reading.revision == display.reading?.revision else { throw .stale }
        try display.session.bind(self, to: reading.revision)
        focus = UUID()
    }

    /// A private editor can retain a separate value after its binding changes.
    public func bindEditor(_ surface: any ReadingSurface) throws(ReadingError) {
        _ = try display.session.permit()
        guard isProtected, focus != nil else { throw .restricted }
        if editor !== surface { editor?.clearReading() }
        editor = surface
    }

    public func edit(_ text: String) throws(ReadingError) {
        _ = try display.session.permit()
        guard focus != nil else { throw .stale }
        cancel()
        last = nil
        guard text.utf16.prefix(1025).count <= 1024 else {
            query = ""
            state = .tooLong
            return
        }
        query = text
        state = .ready
    }

    // Observe just the mapping in flight at submission. Draining all pending
    // positions would let a later page turn become the origin of this search.
    private func pendingOriginalTurn() -> AsyncStream<Void>? {
        guard display.hasPendingOriginalPosition else { return nil }
        return AsyncStream { completion in
            withObservationTracking {
                _ = display.hasPendingOriginalPosition
            } onChange: {
                completion.finish()
            }
        }
    }

    @discardableResult
    public func search(_ direction: SearchDirection = .forward) throws(ReadingError) -> Task<Void, Never> {
        let reading = try display.session.perform(.inspect)
        guard focus != nil, let start = display.focus?.id else { throw .stale }
        guard canSearch else { return Task {} }
        cancel()
        let id = UUID()
        let needle = query
        let origin = reading.anchor
        let page = display.visiblePage
        let turn = pendingOriginalTurn()
        let navigation = display.session.navigation
        request = id
        state = .searching(checked: 0, total: reading.summary.pageCount)
        let task = Task { [weak self] in
            guard let self, self.request == id else { return }
            defer {
                if self.request == id {
                    self.request = nil
                    self.job = nil
                }
            }
            do {
                let anchor: SourcePosition
                if let turn {
                    var completion = turn.makeAsyncIterator()
                    _ = await completion.next()
                    try Task.checkCancellation()
                    guard self.request == id, self.display.session.navigation == navigation,
                        self.display.focus?.id == start, !self.display.hasPendingOriginalPosition,
                        let mapped = self.display.reading?.anchor, mapped.page == page
                    else { throw ReadingError.stale }
                    anchor = mapped
                } else {
                    anchor = origin
                }
                let prior = self.last?.position == anchor ? self.last : nil
                let match = try await self.display.session.find(needle, after: prior, direction: direction) {
                    [weak self] checked, total in
                    guard let self, self.request == id else { return }
                    if checked.isMultiple(of: max(1, total / 20)) {
                        self.state = .searching(checked: checked, total: total)
                    }
                }
                try Task.checkCancellation()
                // Visiting the hit reserves its own navigation ticket. Recheck
                // the viewport as well when the destination finishes extracting.
                let isCurrent = {
                    self.request == id && !self.display.hasPendingOriginalPosition
                        && self.display.focus?.id == start && self.display.reading?.anchor == anchor
                }
                guard self.display.session.navigation == navigation, isCurrent() else {
                    throw ReadingError.stale
                }
                guard let match else {
                    self.last = nil
                    self.state = .noMatches
                    return
                }
                try await self.display.visit(match, ifCurrent: isCurrent)
                guard self.request == id, self.display.reading?.anchor == match.position else {
                    throw ReadingError.stale
                }
                self.last = match
                self.state = .found(page: match.position.page, wrapped: match.wrapped)
            } catch {
                guard self.request == id else { return }
                self.state =
                    error is CancellationError || (error as? ReadingError) == .stale
                    ? .ready : .unavailable
            }
        }
        job = task
        return task
    }

    public func cancel() {
        request = nil
        job?.cancel()
        job = nil
        if isSearching { state = .ready }
    }

    public func dismiss() {
        cancel()
        query = ""
        last = nil
        focus = nil
        state = .ready
        editor?.clearReading()
        editor = nil
    }

    public func clearReading() { dismiss() }
}
