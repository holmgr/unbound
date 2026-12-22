import Foundation
import Observation

public struct ReadingFocus: Identifiable, Sendable {
    public let id = UUID()
    public let position: SourcePosition
    public let selectionLength: Int
}

/// Only a successful open can bind these observable values to a window.
@MainActor @Observable
public final class ReadingPresentation: ReadingSurface {
    public let session: WindowSession
    public private(set) var reading: ReadingSnapshot?
    public private(set) var slice: ReadingSlice?
    public private(set) var focus: ReadingFocus?
    public private(set) var fileName: String?
    public private(set) var isExpanding = false

    public init(session: WindowSession) { self.session = session }

    @ObservationIgnored private var preparation: UUID?

    public func clearReading() {
        preparation = nil
        isExpanding = false
        reading = nil
        focus = nil
        slice = nil
        fileName = nil
    }

    public func presentCurrent() async throws {
        let current = try session.perform(.read)
        try session.bind(self, to: current.revision)
        if session.scope == .ordinary, let source = try? session.localOpening() {
            fileName = source.file.url.lastPathComponent
        } else {
            fileName = nil
        }
        try await present(current, keeping: nil)
    }

    private func present(
        _ current: ReadingSnapshot, keeping previous: ReadingSlice?,
        selectionLength: Int = 0, scroll: Bool = true
    ) async throws {
        let id = UUID()
        preparation = id
        defer {
            if preparation == id {
                preparation = nil
                isExpanding = false
            }
        }
        reading = current
        if scroll { focus = ReadingFocus(position: current.anchor, selectionLength: selectionLength) }
        guard current.mode == .reader else {
            slice = nil
            return
        }
        slice = previous
        isExpanding = true
        try await session.progressiveReading(for: current.revision, keeping: previous) { next in
            guard self.preparation == id else { throw ReadingError.stale }
            self.slice = next
        }
    }
}
