import Foundation
import Observation

@MainActor @Observable
public final class WindowLink: ReadingSurface {
    public var scope: Protection { session.scope }
    public enum Status: Equatable { case inactive, inspecting, ready, temporary, unavailable }
    private struct Inspection {
        let lifetime: ListingLifetime
        var item: LibraryItem
        let onlineUpdate: OnlineUpdate?
        var choices: [RevisionChoice]

        mutating func recheck(at date: Date) -> Bool {
            guard let visible = item.forDisplay(at: date) else { return false }
            item = visible
            // Withdraw only expired offers while the timer is pending. The
            // next inspection can return them with new access requirements.
            choices.removeAll { choice in
                guard case .offlineUntil(let deadline) = choice.reuse else { return false }
                return date < choice.verifiedAt || date >= deadline
            }
            return true
        }
    }
    private var phase = Status.inactive
    private var grant: SessionPermit?
    private var temporaryHost: String?
    private var inspection: Inspection?
    private var bookmarkStorage: ListingLifetime?
    private var authorized: Bool {
        guard let grant else { return false }
        return (try? grant.check()) != nil
    }
    package var allowsBookmarkStorage: Bool { authorized && bookmarkStorage?.isCurrent == true }
    private var published: Inspection? {
        guard var inspection, let grant, let client,
            (try? grant.permitsReuse({ inspection.recheck(at: client.store.now()) })) == true,
            inspection.lifetime.isCurrent
        else { return nil }
        return inspection
    }
    public var status: Status {
        guard authorized else { return .inactive }
        return phase == .ready && published == nil ? .inspecting : phase
    }
    public var item: LibraryItem? { published?.item }
    public var onlineUpdate: OnlineUpdate? { published?.onlineUpdate }
    public var choices: [RevisionChoice] {
        published?.choices.filter { $0.lifetime.isCurrent } ?? []
    }
    public var host: String? {
        if phase == .temporary { return authorized ? temporaryHost : nil }
        return item?.host
    }

    public enum Setting: Sendable {
        case pin(Bool)
        case updates(UpdatePreference)
        case later(OnlineUpdate)
    }
    public enum SettingFailure: Equatable { case changed, unavailable }
    private var settingProblem: SettingFailure?
    public var settingFailure: SettingFailure? { authorized ? settingProblem : nil }
    public var isSavingSetting: Bool { settingID != nil && authorized }
    private var settingID: UUID?
    private var unsavedSetting: (Setting, LibraryItem)?
    package var hasPendingWrites: Bool { settingID != nil || unsavedSetting != nil }
    @ObservationIgnored private var settingWork: Task<Void, Never>?

    @discardableResult public func change(_ setting: Setting, for expected: LibraryItem) -> Task<Void, Never>?
    {
        guard status == .ready, item?.inspection == expected.inspection, !hasPendingWrites
        else { return nil }
        switch setting {
        case .later(let offer):
            guard !isChecking, !offer.isDeferred, onlineUpdate?.id == offer.id else { return nil }
        case .pin(let enabled):
            guard enabled != expected.pinRequested, !enabled || expected.canPin else { return nil }
        case .updates(let preference):
            guard preference != expected.updates, expected.reuse != .onlineOnly else { return nil }
        }
        return persist(setting, for: expected)
    }

    private func persist(_ setting: Setting, for expected: LibraryItem) -> Task<Void, Never>? {
        guard settingID == nil, let store = client?.store, let grant = try? session.permit(),
            display.reading?.document == expected.id, display.reading?.revision == expected.revision
        else { return nil }
        let id = UUID()
        settingID = id
        settingProblem = nil
        let work = Task { [weak self] in
            var failure: SettingFailure?
            do {
                try Task.checkCancellation()
                switch setting {
                case .later(let offer):
                    guard let self else { return }
                    try await self.session.later(offer)
                case .pin(let enabled):
                    _ = try await store.pin(expected.id, enabled: enabled, permit: grant, expecting: expected)
                case .updates(let preference):
                    try await store.setUpdates(
                        preference, for: expected.id, permit: grant, expecting: expected)
                }
            } catch {
                failure = error is ReadingError ? .changed : .unavailable
            }
            guard let self, self.settingID == id, (try? self.session.validate(grant)) != nil else { return }
            await self.inspect()?.value
            guard self.settingID == id, (try? self.session.validate(grant)) != nil else { return }
            self.unsavedSetting = failure == .unavailable ? (setting, expected) : nil
            self.settingProblem = failure
            self.settingID = nil
            self.settingWork = nil
            await self.finishDeferredInspection()
        }
        settingWork = work
        return work
    }

    package func finishSetting() async -> Bool {
        await settingWork?.value
        return !hasPendingWrites
    }

    package func retrySetting() {
        if let (setting, expected) = unsavedSetting { _ = persist(setting, for: expected) }
    }

    public var canCheck: Bool {
        guard status == .ready, let item, !publisherCheckInProgress, !isSavingSetting,
            item.reuse != .onlineOnly
        else {
            return false
        }
        return !item.hasOnlineUpdate && authorized
    }
    private var reportedFailure: CheckFailure?
    public private(set) var failure: CheckFailure? {
        get {
            guard authorized else { return nil }
            if reportedFailure == nil, !isChecking, inspection?.item.isCheckingPublisher == true {
                return item?.lastFailure
            }
            return reportedFailure
        }
        set { reportedFailure = newValue }
    }
    /// Only a subscribing window owns a Cancel action.
    public var isChecking: Bool { checkID != nil && authorized }
    public var publisherCheckInProgress: Bool { isChecking || item?.isCheckingPublisher == true }
    private var checkID: UUID?
    @ObservationIgnored private var checkWork: Task<Void, Never>?

    @discardableResult public func check() -> Task<Void, Never>? {
        startCheck(onOpen: false)
    }

    private func startCheck(onOpen: Bool) -> Task<Void, Never>? {
        guard canCheck, let item, let client, let grant = try? session.permit() else { return nil }
        if onOpen {
            guard item.updates == .automatic, !item.isFresh || item.publisher != item.revision else {
                return nil
            }
        }
        let id = UUID()
        checkID = id
        if !onOpen { failure = nil }
        let document = item.id
        let work = Task { [weak self] in
            var failure: CheckFailure?
            var attempted = true
            do {
                if onOpen {
                    attempted = try await client.checkIfDue(document, on: .opened, permit: grant) != nil
                } else {
                    _ = try await client.check(document, permit: grant)
                }
            } catch is CancellationError {
                // This subscription can end while another one continues, or
                // after the worker commits. Inspect the actual outcome below.
            } catch {
                failure = CheckFailure(error)
            }
            guard let self, self.checkID == id, (try? self.session.validate(grant)) != nil else { return }
            let inspection = attempted || self.status == .inspecting ? self.inspect() : nil
            let request = self.current
            await inspection?.value
            guard self.checkID == id, (try? self.session.validate(grant)) != nil else { return }
            // Even reserving a request can fail, e.g. if the disk is full.
            // A newer publication supersedes that local error.
            if let failure, self.current == request { self.failure = failure }
            self.checkID = nil
            self.checkWork = nil
            await self.finishDeferredInspection()
        }
        checkWork = work
        return work
    }

    public func cancelCheck() { checkWork?.cancel() }

    package func publisherChanged() {
        guard status != .inactive, status != .temporary else { return }
        // Our own check re-reads the catalog on completion. Withdraw old
        // assurances now without launching a second integrity scan.
        if (isChecking || isSavingSetting) && inspecting == nil {
            resetInspection()
            phase = .inspecting
        } else {
            inspect()
        }
    }

    // A notification can withdraw the result after the inspection finishes
    // but before its caller resumes. Drop ownership first so later changes
    // can start their own inspection, even while this one is returning.
    private func finishDeferredInspection() async {
        guard status == .inspecting else { return }
        await (inspecting ?? inspect())?.value
    }

    private let display: ReadingPresentation
    private let client: LinkedLibrary?
    private let wait: @Sendable (TimeInterval) async throws -> Void
    private var session: WindowSession { display.session }

    package init(
        display: ReadingPresentation, client: LinkedLibrary?,
        wait: @escaping @Sendable (TimeInterval) async throws -> Void = {
            try await Task.sleep(for: .seconds($0))
        }
    ) {
        self.display = display
        self.client = client
        self.wait = wait
    }

    @ObservationIgnored private var current = UUID()
    @ObservationIgnored private var inspecting: Task<Void, Never>?
    @ObservationIgnored private var expiry: Task<Void, Never>?

    /// Never delay the first page on an integrity scan of a large saved body.
    @discardableResult package func attach(
        temporaryHost: String? = nil, afterOpen: Bool = false
    ) -> Task<Void, Never>? {
        clearReading()
        guard let permit = try? session.permit(),
            let reading = try? session.perform(.inspect), reading.origin != .local,
            (try? session.bind(self, to: reading.revision)) != nil
        else { return nil }
        grant = permit
        if reading.origin == .onlineOnly {
            phase = .temporary
            self.temporaryHost = temporaryHost
            return nil
        }
        // Stay bound to this exact reading even while an integrity scan
        // clears the older inspection or a publisher notification is queued.
        bookmarkStorage = client?.store.changes.readingLifetime(
            for: reading.document, revision: reading.revision, use: .bookmarkStorage)
        phase = .inspecting
        return inspect(checkAfter: afterOpen && reading.reopenedOffline)
    }

    /// Re-evaluate the saved copies on wake, clock changes and expiry.
    /// No link is contacted, even for an expired must-revalidate response.
    @discardableResult public func inspect() -> Task<Void, Never>? { inspect(checkAfter: false) }

    private func inspect(checkAfter: Bool) -> Task<Void, Never>? {
        guard status != .inactive, status != .temporary, let client,
            let grant = try? session.permit()
        else { return nil }
        resetInspection()
        phase = .inspecting
        let request = current
        let work = Task { [weak self] in
            guard let self, self.current == request else { return }
            defer { if self.current == request { self.inspecting = nil } }
            do {
                // Register before the first suspension. A restriction can land
                // between any of the store reads, including the final return.
                let reading = try self.session.perform(.inspect)
                let lifetime = client.store.changes.readingLifetime(
                    for: reading.document, revision: reading.revision)
                let item = try await self.session.linkedItem(in: client.store)
                try Task.checkCancellation()
                let choices = try await self.session.revisionChoices(in: client.store)
                let online =
                    item.hasOnlineUpdate
                    ? try await self.session.reviewOnlineUpdate(item.id, in: client.store) : nil
                let now = client.store.now()
                guard self.current == request, (try? self.session.validate(grant)) != nil else { return }
                if item.reuse == .onlineOnly { self.display.progress.clearReading() }
                let result = Inspection(
                    lifetime: lifetime, item: item, onlineUpdate: online, choices: choices)
                self.inspection = result
                self.failure = item.lastFailure
                self.phase = .ready
                self.scheduleExpiry(of: result, after: now, request: request)
                if checkAfter { _ = self.startCheck(onOpen: true) }
            } catch {
                guard self.current == request, (try? self.session.validate(grant)) != nil else { return }
                self.phase = .unavailable
            }
        }
        inspecting = work
        return work
    }

    private func scheduleExpiry(of result: Inspection, after now: Date, request: UUID) {
        // Even a copy that expired during inspection needs a new inspection.
        let deadlines = result.choices.compactMap { choice -> Date? in
            if case .offlineUntil(let date) = choice.reuse { return date }
            return nil
        }
        guard let next = (deadlines + [result.item.freshUntil].compactMap { $0 }).min() else { return }
        let interval = max(0, next.timeIntervalSince(now))
        expiry = Task { [weak self, wait] in
            do { try await wait(interval) } catch { return }
            guard !Task.isCancelled, self?.current == request else { return }
            self?.inspect()
        }
    }

    private func resetInspection() {
        current = UUID()
        inspecting?.cancel()
        inspecting = nil
        expiry?.cancel()
        expiry = nil
        inspection = nil
    }

    public func clearReading() {
        settingID = nil
        unsavedSetting = nil
        settingWork?.cancel()
        settingWork = nil
        settingProblem = nil
        checkID = nil
        checkWork?.cancel()
        checkWork = nil
        failure = nil
        resetInspection()
        bookmarkStorage = nil
        grant = nil
        temporaryHost = nil
        phase = .inactive
    }
}
