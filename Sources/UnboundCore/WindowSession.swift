public enum Protection: String, Sendable, Codable {
    case ordinary, protected
}

public enum ReadingError: String, Error, Sendable, CaseIterable {
    case locked, closed, empty
}

public enum ReadingCommand: Sendable {
    case read, copy, share, print, export, inspect
}

@MainActor
public final class WindowSession {
    public let scope: Protection
    public private(set) var isClosed = false
    public var isLocked: Bool { scope == .protected }

    public init(scope: Protection) {
        self.scope = scope
    }

    public func close() {
        isClosed = true
    }

    public func perform(_ command: ReadingCommand) throws(ReadingError) {
        guard !isClosed else { throw .closed }
        guard !isLocked else { throw .locked }
        throw .empty
    }
}
