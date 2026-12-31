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
    private var focusRequest: UUID?
    private var searchText = ""
    private var searchState: State = .ready

    public var focus: UUID? { display.session.canPresentMetadata ? focusRequest : nil }
    public var query: String { display.session.canPresentMetadata ? searchText : "" }
    public var state: State { display.session.canPresentMetadata ? searchState : .ready }
    public var isSearching: Bool {
        if case .searching = state { return true }
        return false
    }
    public var canSearch: Bool {
        focus != nil && searchState != .tooLong
            && !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var isProtected: Bool { display.session.scope == .protected }
    @ObservationIgnored private weak var editor: (any ReadingSurface)?
    @ObservationIgnored private var excursion = UUID()
    @ObservationIgnored private var last: SearchHit?
    @ObservationIgnored private var request: UUID?
    @ObservationIgnored private var job: Task<Void, Never>?

    public init(display: ReadingPresentation) { self.display = display }

    public func begin() throws(ReadingError) {
        let reading = try display.session.perform(.inspect)
        guard reading.summary.allowsCopy else { throw .restricted }
        guard reading.revision == display.reading?.revision else { throw .stale }
        try display.session.bind(self, to: reading.revision)
        focusRequest = UUID()
    }

    /// A private editor can retain a separate value after its binding changes.
    public func bindEditor(_ surface: any ReadingSurface) throws(ReadingError) {
        _ = try display.session.permit()
        guard isProtected, focusRequest != nil else { throw .restricted }
        if editor !== surface { editor?.clearReading() }
        editor = surface
    }

    public func edit(_ text: String) throws(ReadingError) {
        _ = try display.session.permit()
        guard focusRequest != nil else { throw .stale }
        cancel()
        last = nil
        guard text.utf16.prefix(1025).count <= 1024 else {
            searchText = ""
            searchState = .tooLong
            return
        }
        searchText = text
        searchState = .ready
    }

    @discardableResult
    public func search(_ direction: SearchDirection = .forward) throws(ReadingError) -> Task<Void, Never> {
        let reading = try display.session.perform(.inspect)
        guard focusRequest != nil, let start = display.focus?.id,
            let version = display.session.positionVersion
        else { throw .stale }
        guard canSearch else { return Task {} }
        cancel()
        let id = UUID()
        let needle = searchText
        let input = display.captureNavigationInput(findExcursion: excursion)
        let origin = (focus: start, anchor: reading.anchor, version: version)
        let mapping = display.pendingOriginalMapping()
        let navigation = display.session.navigation
        request = id
        searchState = .searching(checked: 0, total: reading.summary.pageCount)
        let task = Task { [weak self] in
            guard let self, self.request == id else { return }
            defer {
                if self.request == id {
                    self.request = nil
                    self.job = nil
                }
            }
            do {
                let position = try await mapping?() ?? origin
                try Task.checkCancellation()
                let isCurrent = {
                    self.request == id && !self.display.hasPendingOriginalPosition
                        && self.display.focus?.id == position.focus
                        && self.display.reading?.anchor == position.anchor
                        && self.display.session.positionVersion == position.version
                }
                guard self.display.session.navigation == navigation, isCurrent() else {
                    throw ReadingError.stale
                }
                let prior = self.last?.position == position.anchor ? self.last : nil
                let match = try await self.display.session.find(needle, after: prior, direction: direction) {
                    [weak self] checked, total in
                    guard let self, self.request == id else { return }
                    if checked.isMultiple(of: max(1, total / 20)) {
                        self.searchState = .searching(checked: checked, total: total)
                    }
                }
                try Task.checkCancellation()
                // Visiting the hit reserves its own navigation ticket. Recheck
                // the viewport as well when the destination finishes extracting.
                guard self.display.session.navigation == navigation, isCurrent() else {
                    throw ReadingError.stale
                }
                guard let match else {
                    self.last = nil
                    self.searchState = .noMatches
                    return
                }
                try await self.display.visit(match, input: input, ifCurrent: isCurrent)
                guard self.request == id, self.display.reading?.anchor == match.position else {
                    throw ReadingError.stale
                }
                self.last = match
                self.searchState = .found(page: match.position.page, wrapped: match.wrapped)
            } catch {
                guard self.request == id else { return }
                self.searchState =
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
        if case .searching = searchState { searchState = .ready }
    }

    public func dismiss() {
        cancel()
        searchText = ""
        last = nil
        excursion = UUID()
        focusRequest = nil
        searchState = .ready
        editor?.clearReading()
        editor = nil
    }

    public func clearReading() { dismiss() }
}
