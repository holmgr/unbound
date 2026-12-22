import Foundation
import Observation
import UnboundCore
import UniformTypeIdentifiers

public enum ReaderProblem: Equatable {
    case missing, permission, invalid, tooLarge, password, changed, unavailable, display, drop
}

@MainActor @Observable
public final class ReaderWindow: ReadingSurface {
    public let display: ReadingPresentation
    public let finder: WindowFind
    public let pages: WindowContents
    public var session: WindowSession { display.session }
    public private(set) var isOpening = false
    public var showsDropTarget = false
    public private(set) var problem: ReaderProblem?
    public private(set) var dimOriginal: Bool
    private enum Source {
        case file(URL)
    }

    private var retrySource: Source?
    public var canRetry: Bool { retrySource != nil }

    @ObservationIgnored private let defaults: UserDefaults?

    public init(session: WindowSession, defaults: UserDefaults? = nil) {
        display = ReadingPresentation(session: session)
        finder = WindowFind(display: display)
        pages = WindowContents(display: display)
        // Never consult or mutate ordinary preferences for protected reading.
        self.defaults = session.scope == .ordinary ? defaults : nil
        dimOriginal = self.defaults?.bool(forKey: "dimOriginal") ?? false
        session.bindWindow(self)
    }

    public func setStyle(_ style: ReaderStyle) throws {
        try display.setStyle(style)
        if let defaults { defaults.set(try JSONEncoder().encode(style), forKey: "readerStyle") }
    }

    public func setDimming(_ value: Bool) throws {
        try session.perform(.inspect)
        dimOriginal = value
        defaults?.set(value, forKey: "dimOriginal")
    }

    private func applyDefaults() throws {
        guard let data = defaults?.data(forKey: "readerStyle"), data.count <= 1024,
            let style = try? JSONDecoder().decode(ReaderStyle.self, from: data), style.isValid
        else { return }
        try session.perform(.style(style))
    }

    @ObservationIgnored private let files = LocalFiles()
    @ObservationIgnored private var request: UUID?
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var drop: Progress?

    public func acceptFileDrop(_ providers: [NSItemProvider]) -> Bool {
        showsDropTarget = false
        guard let grant = try? session.permit() else { return false }
        cancelOpen()
        dismissProblem()
        guard providers.count == 1, let item = providers.first,
            item.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        else {
            problem = .drop
            return false
        }
        let id = UUID()
        request = id
        isOpening = true
        // Request the Finder URL. A temporary copy supplied by a provider
        // cannot track a move or a later change to the original.
        drop = item.loadObject(ofClass: URL.self) { [weak self] url, _ in
            Task { @MainActor in
                guard let self, self.request == id else { return }
                self.drop = nil
                self.cancelOpen()
                guard (try? self.session.validate(grant)) != nil else { return }
                guard let url, url.isFileURL else {
                    self.problem = .drop
                    return
                }
                self.openFile(url)
            }
        }
        job = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, let self, self.request == id else { return }
            self.cancelOpen()
            if (try? self.session.validate(grant)) != nil { self.problem = .drop }
        }
        return true
    }

    @discardableResult
    public func openFile(_ file: URL) -> Task<Void, Never> {
        open(.file(file))
    }

    private func load(_ source: Source) async throws {
        switch source {
        case .file(let url): try await session.openFile(url, using: files)
        }
    }

    private func open(_ source: Source) -> Task<Void, Never> {
        cancelOpen()
        dismissProblem()
        guard let grant = try? session.permit() else { return Task {} }
        let id = UUID()
        request = id
        isOpening = true
        let work = Task { [weak self] in
            guard let self, self.request == id else { return }
            defer {
                if self.request == id {
                    self.job = nil
                    self.request = nil
                    self.isOpening = false
                }
            }
            do {
                try self.session.validate(grant)
                try await self.load(source)
                guard self.request == id else { return }
                self.isOpening = false
                try self.applyDefaults()
                try await self.display.presentCurrent()
            } catch {
                guard self.request == id, (try? self.session.validate(grant)) != nil,
                    !(error is CancellationError), (error as? ReadingError) != .stale
                else { return }
                if self.isOpening {
                    self.problem = ReaderProblem(opening: error)
                    self.retrySource = source
                } else {
                    self.problem = .display
                }
            }
        }
        job = work
        return work
    }

    @discardableResult
    public func retry() -> Task<Void, Never>? {
        guard let retrySource else { return nil }
        return open(retrySource)
    }

    public func dismissProblem() {
        problem = nil
        retrySource = nil
    }

    public func failedToRender() {
        guard !session.isClosed, !session.isLocked else { return }
        retrySource = nil
        problem = .display
    }

    public func cancelOpen() {
        guard request != nil else { return }
        request = nil
        drop?.cancel()
        drop = nil
        job?.cancel()
        job = nil
        session.cancelOpen()
        isOpening = false
    }

    public func close() {
        session.close()
    }

    public func clearReading() {
        showsDropTarget = false
        if session.scope == .protected { dimOriginal = false }
        cancelOpen()
        dismissProblem()
    }
}

extension ReaderProblem {
    init(opening error: any Error) {
        switch error {
        case LocalFailure.missing: self = .missing
        case LocalFailure.permission, LocalFailure.staleGrant: self = .permission
        case LocalFailure.tooLarge, PDFReadError.tooLarge: self = .tooLarge
        case LocalFailure.changed: self = .changed
        case PDFReadError.passwordRequired: self = .password
        case PDFReadError.invalid, LocalFailure.notRegular: self = .invalid
        default: self = .unavailable
        }
    }
}
