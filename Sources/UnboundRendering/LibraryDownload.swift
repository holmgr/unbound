import Foundation
import Observation
import UnboundCore

/// A visible row verifies only its own default revision. Release this
/// observation when SwiftUI reuses a list cell or the window locks.
@MainActor @Observable
public final class LibraryDownload: ReadingSurface {
    public private(set) var failed = false
    public private(set) var item: LibraryItem?
    private let wait: @Sendable (TimeInterval) async throws -> Void

    public convenience init() {
        self.init { try await Task.sleep(for: .seconds($0)) }
    }

    package init(wait: @escaping @Sendable (TimeInterval) async throws -> Void) {
        self.wait = wait
    }

    public private(set) var inspection: UUID?
    @ObservationIgnored private var request = UUID()
    @ObservationIgnored private var expiry: Task<Void, Never>?

    public func inspect(_ entry: RememberedLink, in library: WindowLibrary) async {
        clearReading()
        guard let grant = try? library.session.permit(), let store = library.store,
            library.contains(entry), !Task.isCancelled
        else { return }
        library.session.bindWindow(self)
        let token = request
        inspection = entry.inspection
        do {
            let checked = try await library.inspect(entry)
            guard request == token, !Task.isCancelled else { return }
            item = checked
            guard let deadline = checked.freshUntil else { return }
            let delay = store.delayUntilRefresh(deadline)
            expiry = Task { [weak self, weak library, wait] in
                do { try await wait(delay) } catch { return }
                guard let self, self.request == token, !Task.isCancelled, let library,
                    (try? library.session.validate(grant)) != nil
                else { return }
                self.expiry = nil
                await self.inspect(entry, in: library)
            }
        } catch {
            guard request == token, !Task.isCancelled,
                (try? library.session.validate(grant)) != nil, library.contains(entry)
            else { return }
            failed = true
        }
    }

    public func clearReading() {
        request = UUID()
        expiry?.cancel()
        expiry = nil
        inspection = nil
        item = nil
        failed = false
    }

    isolated deinit { expiry?.cancel() }
}
