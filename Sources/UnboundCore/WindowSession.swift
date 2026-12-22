import Foundation

public enum Protection: String, Sendable, Codable {
    case ordinary, protected
}

public enum ReadingError: String, Error, Sendable, CaseIterable, Codable {
    case locked, closed, empty, stale, authenticationFailed, cancelled, restricted, invalidPosition,
        invalidPDF, invalidStyle
}

public enum ReadingCommand: Sendable {
    case read, copy, share, print, export, inspect
    case mode(ReadingMode)
    case appearance(Appearance)
    case style(ReaderStyle)
    case move(revision: UUID, to: SourcePosition)
}

@MainActor
public final class WindowSession {
    public let scope: Protection
    public private(set) var isClosed = false
    public var isLocked: Bool { scope == .protected && current == nil }
    public var isAuthenticating: Bool { attempt != nil }
    private let authenticator: (any SessionAuthenticating)?
    private var current: SessionPermit?
    private var attempt: UUID?
    private var pendingOpen: UUID?
    private var navigation: UUID?
    private var content: WindowContent?
    private let surfaces = NSHashTable<AnyObject>.weakObjects()

    public init(scope: Protection, authenticator: (any SessionAuthenticating)? = nil) {
        self.scope = scope
        self.authenticator = authenticator
        current = scope == .ordinary ? SessionPermit() : nil
    }

    deinit {
        current?.revoke()
    }

    public func unlock() async throws(ReadingError) {
        guard !isClosed else { throw .closed }
        guard isLocked else { return }
        guard attempt == nil, let authenticator else { throw .authenticationFailed }
        let id = UUID()
        attempt = id
        defer { if attempt == id { attempt = nil } }

        do {
            try Task.checkCancellation()
            let key = try await authenticator.authenticate()
            try Task.checkCancellation()
            guard attempt == id, !isClosed else { throw ReadingError.stale }
            guard key.bitCount == 256 else { throw ReadingError.authenticationFailed }
            current = SessionPermit(key: key)
        } catch {
            guard attempt == id, !isClosed else { throw .stale }
            if error is CancellationError { throw .cancelled }
            throw .authenticationFailed
        }
    }

    public func lock() {
        guard scope == .protected else { return }
        revoke()
    }

    public func permit() throws(ReadingError) -> SessionPermit {
        guard !isClosed else { throw .closed }
        guard let current else { throw .locked }
        return current
    }

    public func validate(_ previous: SessionPermit) throws(ReadingError) {
        guard try permit() === previous else { throw .stale }
    }

    public func close() {
        isClosed = true
        revoke()
    }

    private func revoke() {
        current?.revoke()
        current = nil
        content = nil
        clearSurfaces()
        cancelOpen()
        let pending = attempt != nil
        attempt = nil
        if pending { authenticator?.cancel() }
    }

    public func beginOpen() throws(ReadingError) -> OpenTicket {
        _ = try permit()
        let ticket = OpenTicket()
        pendingOpen = ticket.id
        navigation = nil
        return ticket
    }

    public func cancelOpen() {
        pendingOpen = nil
        navigation = nil
    }

    /// The old view stays readable until a complete first page is authorized for publication.
    @discardableResult
    public func open(_ request: OpenPDF, ticket: OpenTicket? = nil) async throws -> ReadingSnapshot {
        let grant = try permit()
        let ticket = try ticket ?? beginOpen()
        guard pendingOpen == ticket.id else { throw ReadingError.stale }
        pendingOpen = nil
        navigation = ticket.id
        let source = SourcePDF(data: request.data, permit: grant)
        let summary = try await source.inspect()
        try validate(grant)
        guard navigation == ticket.id else { throw ReadingError.stale }
        let page = try await source.readingPage(at: request.position?.page ?? 0)
        try Task.checkCancellation()
        try validate(grant)
        guard navigation == ticket.id else { throw ReadingError.stale }
        let start = request.position ?? page.start
        guard page.contains(start) else { throw ReadingError.invalidPosition }
        let reading = ReadingSnapshot(
            summary: summary, document: request.document, revision: request.revision,
            page: page, anchor: start, mode: request.mode ?? (page.blocks.isEmpty ? .original : .reader)
        )
        content = WindowContent(source: source, bytes: request.data, reading: reading)
        clearSurfaces()
        try validate(grant)
        return reading
    }

    @discardableResult
    public func showPage(_ index: Int, at position: SourcePosition? = nil) async throws -> ReadingSnapshot {
        let grant = try permit()
        guard let source = content?.source else { throw ReadingError.empty }
        let id = UUID()
        navigation = id
        let page = try await source.readingPage(at: index)
        try Task.checkCancellation()
        try validate(grant)
        guard navigation == id, let content, content.source === source else { throw ReadingError.stale }
        let location = position ?? page.start
        guard page.contains(location) else { throw ReadingError.invalidPosition }
        content.reading.page = page
        content.reading.anchor = location
        return content.reading
    }

    public func originalBytes(for revision: UUID) throws(ReadingError) -> Data {
        _ = try permit()
        guard let content else { throw .empty }
        guard revision == content.reading.revision else { throw .stale }
        return content.bytes
    }

    @discardableResult
    public func perform(_ command: ReadingCommand) throws(ReadingError) -> ReadingSnapshot {
        _ = try permit()
        guard let content else { throw .empty }
        switch command {
        case .read, .inspect: break
        case .move(let revision, let position):
            guard revision == content.reading.revision else { throw .stale }
            guard content.reading.page.contains(position) else { throw .invalidPosition }
            content.reading.anchor = position
        case .mode(let mode):
            if mode == .reader && !content.reading.summary.allowsCopy { throw .restricted }
            content.reading.mode = mode
        case .style(let style):
            guard style.isValid else { throw .invalidStyle }
            content.reading.style = style
        case .appearance(let appearance):
            content.reading.appearance = appearance
        case .copy:
            guard content.reading.summary.allowsCopy else { throw .restricted }
        case .print, .share, .export:
            throw .restricted
        }
        return content.reading
    }
}

@MainActor
public protocol ReadingSurface: AnyObject {
    func clearReading()
}

extension WindowSession {
    public func bind(_ surface: any ReadingSurface, to revision: UUID) throws(ReadingError) {
        guard try perform(.read).revision == revision else { throw .stale }
        surfaces.add(surface)
    }

    private func clearSurfaces() {
        let bound = surfaces.allObjects
        surfaces.removeAllObjects()
        for case let surface as any ReadingSurface in bound {
            surface.clearReading()
        }
    }
}
