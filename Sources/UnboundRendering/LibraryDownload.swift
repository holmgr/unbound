import Foundation
import Observation
import UnboundCore

/// A visible row verifies only its own default revision. Release this
/// observation when SwiftUI reuses a list cell or the window locks.
@MainActor @Observable
public final class LibraryDownload: ReadingSurface {
    // A queued or failed inspection has no checked item to enforce its grant.
    private struct Inspection {
        let id: UUID
        let grant: SessionPermit
        var failed = false
    }

    private var current: Inspection?
    private var visibleInspection: Inspection? {
        guard let current, (try? current.grant.check()) != nil else { return nil }
        return current
    }
    public var inspection: UUID? { visibleInspection?.id }
    public var failed: Bool { visibleInspection?.failed == true }
    public var item: LibraryItem? {
        guard let checkedItem else { return nil }
        return checkedItem.entry.visibleStatus(checkedItem.value)
    }
    public var preview: LibraryPreview? { artwork?.allowed == true ? artwork : nil }
    private var checkedItem: (entry: RememberedLink, value: LibraryItem)?
    private var artwork: LibraryPreview?
    private let wait: @Sendable (TimeInterval) async throws -> Void

    public convenience init() {
        self.init { try await Task.sleep(for: .seconds($0)) }
    }

    package init(wait: @escaping @Sendable (TimeInterval) async throws -> Void) {
        self.wait = wait
    }

    @ObservationIgnored private var request = UUID()
    @ObservationIgnored private var expiry: Task<Void, Never>?
    @ObservationIgnored private var work: Task<Void, Never>?

    private func begin(_ document: RecentDocument, in library: WindowLibrary)
        -> (SessionPermit, LibraryStore)?
    {
        guard let grant = try? library.session.permit(), let store = library.store, !Task.isCancelled
        else { return nil }
        // A task retained across unlock must not cancel the replacement row.
        switch document {
        case .link(let entry):
            guard library.contains(entry) else {
                // An explicit reload can retire this inspection within the same grant.
                if current?.grant === grant, current?.id == entry.inspection { clearReading() }
                return nil
            }
        case .file(let entry):
            guard entry.isAuthorized(by: grant), library.contains(entry) else { return nil }
        }
        clearReading()
        library.session.bindWindow(self)
        current = Inspection(id: document.inspection, grant: grant)
        return (grant, store)
    }

    public func inspectVisible(_ document: RecentDocument, in library: WindowLibrary) async {
        guard let (grant, store) = begin(document, in: library) else { return }
        let token = request
        let task = library.schedulePreview(for: document) { [weak self, weak library] in
            guard let self, self.request == token, let library,
                (try? library.session.validate(grant)) != nil
            else { return }
            switch document {
            case .link(let entry):
                guard library.contains(entry) else { return }
                await self.load(entry, in: library, store: store, grant: grant, withPreview: true)
            case .file(let entry):
                guard library.contains(entry) else { return }
                let result = try? await library.session.preview(entry, in: store)
                guard self.request == token, !Task.isCancelled, library.contains(entry),
                    (try? library.session.validate(grant)) != nil
                else { return }
                self.artwork = result
            }
        }
        work = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        if request == token { work = nil }
    }

    public func inspect(_ entry: RememberedLink, in library: WindowLibrary) async {
        guard let (grant, store) = begin(.link(entry), in: library) else { return }
        await load(entry, in: library, store: store, grant: grant, withPreview: false)
    }

    private func load(
        _ entry: RememberedLink, in library: WindowLibrary, store: LibraryStore, grant: SessionPermit,
        withPreview: Bool
    ) async {
        guard !Task.isCancelled else { return }
        let token = request
        do {
            let checked: LibraryItem
            let artwork: LibraryPreview?
            if withPreview {
                (checked, artwork) = try await store.inspectPreview(entry, permit: grant)
            } else {
                checked = try await library.inspect(entry)
                artwork = nil
            }
            guard request == token, !Task.isCancelled, library.contains(entry),
                (try? library.session.validate(grant)) != nil
            else { return }
            checkedItem = (entry, checked)
            self.artwork = artwork
            guard let deadline = checked.freshUntil else { return }
            let delay = store.delayUntilRefresh(deadline)
            expiry = Task { [weak self, weak library, wait] in
                do { try await wait(delay) } catch { return }
                guard let self, self.request == token, !Task.isCancelled, let library,
                    (try? library.session.validate(grant)) != nil
                else { return }
                self.expiry = nil
                if withPreview {
                    await self.inspectVisible(.link(entry), in: library)
                } else {
                    await self.inspect(entry, in: library)
                }
            }
        } catch {
            guard request == token, !Task.isCancelled,
                (try? library.session.validate(grant)) != nil, library.contains(entry)
            else { return }
            current?.failed = true
        }
    }

    public func clearReading() {
        request = UUID()
        work?.cancel()
        work = nil
        expiry?.cancel()
        expiry = nil
        current = nil
        checkedItem = nil
        artwork = nil
    }

    isolated deinit {
        work?.cancel()
        expiry?.cancel()
    }
}
