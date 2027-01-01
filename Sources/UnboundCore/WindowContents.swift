import Foundation
import Observation

@MainActor @Observable
public final class WindowContents: ReadingSurface {
    private let display: ReadingPresentation
    private let finder: WindowFind?
    private struct Panel {
        let count: Int
        var input = ""
        var invalidPage = false
        var contents: DocumentContents?
        var isLoading = false
        var checked = 0
        var failed = false
    }

    private var panel: Panel?
    private var visible: Panel? {
        guard let panel, display.session.canPresentMetadata else { return nil }
        return panel
    }

    public var isPresented: Bool { visible != nil }
    public var count: Int { visible?.count ?? 0 }
    public var input: String { visible?.input ?? "" }
    public var invalidPage: Bool { visible?.invalidPage ?? false }
    public var contents: DocumentContents? { visible?.contents }
    public var isLoading: Bool { visible?.isLoading ?? false }
    public var checked: Int { visible?.checked ?? 0 }
    public var failed: Bool { visible?.failed ?? false }
    @ObservationIgnored private var request: UUID?
    @ObservationIgnored private var task: Task<Void, Never>?

    public init(display: ReadingPresentation, finder: WindowFind? = nil) {
        self.display = display
        self.finder = finder
    }

    @discardableResult
    public func show() throws(ReadingError) -> Task<Void, Never> {
        let session = display.session
        let current = try session.perform(.inspect)
        guard display.reading?.revision == current.revision else { throw .stale }
        try session.bind(self, to: current.revision)
        finder?.dismiss()
        dismiss()
        panel = Panel(count: current.summary.pageCount, isLoading: current.summary.allowsCopy)
        guard current.summary.allowsCopy else { return Task {} }
        let id = UUID()
        request = id
        let work = Task { [weak self] in
            guard self?.request == id else { return }
            defer {
                if self?.request == id {
                    self?.request = nil
                    self?.panel?.isLoading = false
                    self?.task = nil
                }
            }
            do {
                let result = try await session.contents { [weak self] page, _ in
                    if self?.request == id { self?.panel?.checked = page }
                }
                guard self?.request == id else { return }
                self?.panel?.contents = result
            } catch {
                if self?.request == id { self?.panel?.failed = true }
            }
        }
        task = work
        return work
    }

    public func edit(_ text: String) throws(ReadingError) {
        _ = try display.session.permit()
        guard panel != nil else { throw .stale }
        let tooLong = text.utf16.prefix(33).count > 32
        panel?.invalidPage = tooLong
        panel?.input = tooLong ? "" : text
    }

    /// Accept localized decimal digits. Reject signs, group separators and
    /// ambiguous number forms instead of navigating to a surprising page.
    public func submit() throws(ReadingError) -> Int? {
        _ = try display.session.permit()
        guard let panel else { throw .stale }
        var page = 0
        self.panel?.invalidPage = true
        for scalar in panel.input.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars {
            guard scalar.properties.numericType == .decimal, let digit = scalar.properties.numericValue
            else { return nil }
            page = page * 10 + Int(digit)
            guard page <= panel.count else { return nil }
        }
        guard page > 0 else { return nil }
        dismiss()
        return page - 1
    }

    public func dismiss() {
        request = nil
        task?.cancel()
        task = nil
        panel = nil
    }

    public func clearReading() { dismiss() }
}
