import Foundation
import Observation

@MainActor @Observable
public final class WindowFind: ReadingSurface {
    public enum State: Equatable {
        case ready
        case searching(checked: Int, total: Int)
        case found(page: Int, wrapped: Bool)
        case incomplete(pages: Int, firstPage: Int)
        case noSearchableText(firstPage: Int)
        case inspectionUnavailable(page: Int)
        case noMatches, tooLong, unavailable
    }

    private let display: ReadingPresentation
    private var focusRequest: UUID?
    private var searchText = ""
    private var searchState: State = .ready

    public var focus: UUID? { display.session.canPresentMetadata ? focusRequest : nil }
    public var query: String { display.session.canPresentMetadata ? searchText : "" }
    public var state: State { display.session.canPresentMetadata ? searchState : .ready }
    public var pageToInspect: Int? {
        switch state {
        case .incomplete(_, let page), .noSearchableText(let page), .inspectionUnavailable(let page): page
        default: nil
        }
    }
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
            defer { self.finish(id) }
            do {
                let position = try await mapping?() ?? origin
                try Task.checkCancellation()
                let isCurrent = {
                    self.isCurrent(position, for: id)
                }
                guard self.display.session.navigation == navigation, isCurrent() else {
                    throw ReadingError.stale
                }
                let prior = self.last?.position == position.anchor ? self.last : nil
                let result = try await self.display.session.searchDocument(
                    needle, after: prior, direction: direction
                ) {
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
                switch result {
                case .hit(let match):
                    try await self.display.visit(match, input: input, ifCurrent: isCurrent)
                    guard self.request == id, self.display.reading?.anchor == match.position else {
                        throw ReadingError.stale
                    }
                    self.last = match
                    self.searchState = .found(page: match.position.page, wrapped: match.wrapped)
                case .noMatches:
                    self.last = nil
                    self.searchState = .noMatches
                case .incomplete(let pages, let firstPage):
                    self.last = nil
                    self.searchState = .incomplete(pages: pages, firstPage: firstPage)
                case .noSearchableText(let firstPage):
                    self.last = nil
                    self.searchState = .noSearchableText(firstPage: firstPage)
                }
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

    @discardableResult
    public func inspectGap(on page: Int, from focus: UUID) throws(ReadingError) -> Task<Void, Never> {
        let reading = try display.session.perform(.inspect)
        guard focusRequest == focus, pageToInspect == page, let start = display.focus?.id,
            let version = display.session.positionVersion
        else { throw .stale }
        cancel()
        let id = UUID()
        let input = display.captureNavigationInput(findExcursion: excursion)
        let origin = (focus: start, anchor: reading.anchor, version: version)
        let mapping = display.pendingOriginalMapping()
        let navigation = display.session.navigation
        request = id
        let task = Task { [weak self] in
            guard let self, self.request == id else { return }
            defer { self.finish(id) }
            do {
                let position = try await mapping?() ?? origin
                try Task.checkCancellation()
                let isCurrent = { self.isCurrent(position, for: id) }
                guard self.display.session.navigation == navigation, isCurrent() else {
                    throw ReadingError.stale
                }
                try await self.display.inspectFindGap(on: page, input: input, ifCurrent: isCurrent)
                guard self.request == id else { return }
                self.dismiss()
            } catch {
                guard self.request == id, !(error is CancellationError), (error as? ReadingError) != .stale
                else { return }
                self.searchState = .inspectionUnavailable(page: page)
            }
        }
        job = task
        return task
    }

    private func isCurrent(_ position: ReadingPresentation.OriginalPosition, for id: UUID) -> Bool {
        request == id && !display.hasPendingOriginalPosition
            && display.focus?.id == position.focus
            && display.reading?.anchor == position.anchor
            && display.session.positionVersion == position.version
    }

    private func finish(_ id: UUID) {
        guard request == id else { return }
        request = nil
        job = nil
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
