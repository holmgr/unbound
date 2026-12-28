import Foundation
import Observation

@MainActor @Observable
public final class WindowContents: ReadingSurface {
    private let display: ReadingPresentation
    private let finder: WindowFind?
    public private(set) var isPresented = false
    public private(set) var count = 0
    public private(set) var input = ""
    public private(set) var invalidPage = false
    public private(set) var contents: DocumentContents?
    public private(set) var isLoading = false
    public private(set) var checked = 0
    public private(set) var failed = false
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
        count = current.summary.pageCount
        isPresented = true
        guard current.summary.allowsCopy else { return Task {} }
        let id = UUID()
        request = id
        isLoading = true
        let work = Task { [weak self] in
            guard self?.request == id else { return }
            defer {
                if self?.request == id {
                    self?.request = nil
                    self?.isLoading = false
                    self?.task = nil
                }
            }
            do {
                let result = try await session.contents { [weak self] page, _ in
                    if self?.request == id { self?.checked = page }
                }
                guard self?.request == id else { return }
                self?.contents = result
            } catch {
                if self?.request == id { self?.failed = true }
            }
        }
        task = work
        return work
    }

    public func edit(_ text: String) throws(ReadingError) {
        _ = try display.session.permit()
        guard isPresented else { throw .stale }
        invalidPage = text.utf16.prefix(33).count > 32
        input = invalidPage ? "" : text
    }

    /// Accept localized decimal digits. Reject signs, group separators and
    /// ambiguous number forms instead of navigating to a surprising page.
    public func submit() throws(ReadingError) -> Int? {
        _ = try display.session.permit()
        guard isPresented else { throw .stale }
        var page = 0
        invalidPage = true
        for scalar in input.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars {
            guard scalar.properties.numericType == .decimal, let digit = scalar.properties.numericValue
            else { return nil }
            page = page * 10 + Int(digit)
            guard page <= count else { return nil }
        }
        guard page > 0 else { return nil }
        dismiss()
        return page - 1
    }

    public func dismiss() {
        request = nil
        task?.cancel()
        task = nil
        count = 0
        checked = 0
        contents = nil
        input = ""
        invalidPage = false
        failed = false
        isLoading = false
        isPresented = false
    }

    public func clearReading() { dismiss() }
}
