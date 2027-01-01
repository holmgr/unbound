import Foundation
import Testing
import UnboundFixtures
import os

@testable import UnboundCore

private func receivedPreviewEvent(_ event: DispatchSemaphore) async -> Bool {
    await withCheckedContinuation { result in
        DispatchQueue.global().async {
            result.resume(returning: event.wait(timeout: .now() + 5) == .success)
        }
    }
}

private final class ActivityClock: WindowClock {
    private let reads = OSAllocatedUnfairLock(initialState: (count: 0, pauseAt: 0))
    let inspecting = DispatchSemaphore(value: 0)
    let resume = DispatchSemaphore(value: 0)
    private let time: FixtureWindowClock?

    init(time: FixtureWindowClock? = nil) { self.time = time }

    func pauseNext() {
        reads.withLock { $0.pauseAt = $0.count + 1 }
    }

    // Replay the successful path with its last clock read suspended.
    // The operation may combine checks or introduce additional ones.
    @MainActor func pauseOnLastRead(of control: () async throws -> Void) async throws {
        let start = reads.withLock { $0.count }
        try await control()
        let count = reads.withLock { $0.count } - start
        try #require(count > 0)
        reads.withLock { $0.pauseAt = $0.count + count }
    }

    var source: WindowTimeSource {
        let pause = reads.withLock {
            $0.count += 1
            return $0.count == $0.pauseAt
        }
        if pause {
            inspecting.signal()
            #expect(resume.wait(timeout: .now() + 10) == .success)
        }
        return time?.source ?? .continuous
    }

    func sleep(until deadline: ContinuousClock.Instant) async throws {
        if let time { return try await time.sleep(until: deadline) }
        try await ContinuousClock().sleep(until: deadline)
    }
}

private enum RowValue: CaseIterable, Sendable { case image, pageCount, position }
private enum RowDeadline: CaseIterable, Sendable { case first, last, lastBeforeExpiry }

@Test(.libraryFixture, arguments: RowValue.allCases, RowDeadline.allCases) @MainActor
private func privateRowHonorsPublisherExpiryDuringTheWindowDeadlineCheck(
    _ value: RowValue, deadline: RowDeadline
) async throws {
    let p = try await HistoryLibrary(.protected, policy: "max-age=60, must-revalidate")
    defer { p.close() }
    let time = FixtureWindowClock()
    let clock = ActivityClock(time: time)
    let permit = SessionPermit(key: p.owner.key, deadline: WindowDeadline(clock))
    let row = try #require(try await p.store.linkedItems(permit: permit).first)
    let inspection = try await p.store.inspectPreview(row, permit: permit)
    let cover = try #require(inspection.preview)
    let item = inspection.item
    try #require(cover.image != nil && cover.pageCount != nil && row.position(verifiedBy: item) != nil)
    time.advance(.seconds(299), deliver: false)
    p.dates.advance(deadline == .lastBeforeExpiry ? 58 : 59)
    let visible: @Sendable () -> Bool = {
        switch value {
        case .image: cover.image != nil
        case .pageCount: cover.pageCount != nil
        case .position: row.position(verifiedBy: item) != nil
        }
    }
    if deadline == .first {
        clock.pauseNext()
    } else {
        try await clock.pauseOnLastRead { try #require(visible()) }
    }
    let result = Task.detached { visible() }
    defer { result.cancel() }
    do {
        defer { clock.resume.signal() }
        try #require(await receivedPreviewEvent(clock.inspecting))
        p.dates.advance(1)
    }
    let delivered = await result.value
    try permit.check()
    if deadline == .lastBeforeExpiry {
        #expect(delivered)
        p.dates.advance(1)
    } else {
        #expect(!delivered)
    }
    #expect(cover.image == nil && cover.pageCount == nil && row.position(verifiedBy: item) == nil)
}

private enum RowCheckpoint: CaseIterable, Sendable { case initialPolicy, window, finalPolicy }
private enum RowWithdrawal: CaseIterable, Sendable { case revoke, retire, idle }

@Test(.libraryFixture, arguments: RowCheckpoint.allCases, RowWithdrawal.allCases) @MainActor
private func privateLinkedRowRechecksTheListingAndGrantAfterClockLookup(
    checkpoint: RowCheckpoint, withdrawal: RowWithdrawal
) async throws {
    let policy = checkpoint == .finalPolicy ? "max-age=60, must-revalidate" : "public"
    let p = try await HistoryLibrary(.protected, policy: policy)
    defer { p.close() }
    for value in RowValue.allCases {
        let time = FixtureWindowClock()
        let clock = ActivityClock(time: time)
        // Pause either the window deadline or the independent cache-policy check.
        let deadline: WindowDeadline?
        switch (checkpoint, withdrawal) {
        case (.window, _): deadline = WindowDeadline(clock)
        case (_, .idle): deadline = WindowDeadline(time)
        default: deadline = nil
        }
        let permit = SessionPermit(key: p.owner.key, deadline: deadline)
        let store = LibraryStore(
            root: p.space.root, scope: .protected,
            now: { [dates = p.dates] in
                if checkpoint != .window { _ = clock.now }
                return dates.now
            })
        let entry = try #require(try await store.linkedItems(permit: permit).first)
        let cover = try #require(try await store.inspectPreview(entry, permit: permit).preview)
        if withdrawal == .idle { time.advance(.seconds(299), deliver: false) }
        try #require(cover.pageCount != nil && cover.image != nil && entry.position != nil)
        let visible: @Sendable () -> Bool = {
            switch value {
            case .image: cover.image != nil
            case .pageCount: cover.pageCount != nil
            case .position: entry.position != nil
            }
        }
        if checkpoint == .finalPolicy {
            try await clock.pauseOnLastRead { try #require(visible()) }
        } else {
            clock.pauseNext()
        }
        let reading = Task.detached { visible() }
        defer { reading.cancel() }
        do {
            defer { clock.resume.signal() }
            try #require(await receivedPreviewEvent(clock.inspecting))
            switch withdrawal {
            case .revoke: permit.revoke()
            case .retire: entry.lifetime.clearReading()
            case .idle: time.advance(.seconds(1), deliver: false)
            }
        }
        #expect(await reading.value == false)
        if withdrawal == .idle { #expect(throws: ReadingError.stale) { try permit.check() } }
        #expect(cover.image == nil && cover.pageCount == nil && entry.position == nil)
    }
}

@Test(.libraryFixture, arguments: [false, true]) @MainActor
func withdrawnLibraryMetadataStaysHiddenAfterTheWindowDeadlineCheck(local: Bool) async throws {
    let p = try await HistoryLibrary(.protected)
    defer { p.close() }
    let clock = ActivityClock()
    let permit = SessionPermit(key: p.owner.key, deadline: WindowDeadline(clock))
    let lifetime: ListingLifetime
    let visible: @Sendable () -> Bool
    if local {
        let file = p.space.root.appending(component: "Chart.pdf")
        try ReferenceManual.pdf(.original).write(to: file)
        let files = LocalFiles()
        try await p.reader.openFile(file, using: files)
        try await p.reader.rememberLocal(in: p.store, using: files)
        let entry = try #require(try await p.store.localItems(permit: permit).first)
        lifetime = entry.lifetime
        visible = { entry.position != nil }
    } else {
        let entry = try #require(try await p.store.linkedItems(permit: permit).first)
        lifetime = entry.lifetime
        visible = { entry.title != nil }
    }
    try #require(visible())
    clock.pauseNext()
    let reading = Task.detached { visible() }
    defer { reading.cancel() }
    do {
        defer { clock.resume.signal() }
        try #require(await receivedPreviewEvent(clock.inspecting))
        lifetime.clearReading()
    }
    #expect(await reading.value == false)
    #expect(!visible())
}

@Test(.libraryFixture, arguments: [false, true], [false, true]) @MainActor
func privateStatusRejectsARevokedOrCancelledObserverDuringActivityLookup(preview: Bool, cancel: Bool)
    async throws
{
    let p = try await HistoryLibrary(.protected)
    defer { p.close() }
    let observer = try p.reader.permit()
    let clock = ActivityClock()
    let worker = SessionPermit(key: p.owner.key, deadline: WindowDeadline(clock))
    let id = p.first.id
    let attempt = try await p.store.prepareRefresh(id, permit: worker)
    defer { withExtendedLifetime(attempt) {} }
    let entry = try #require(try await p.store.linkedItems(permit: observer).first)
    clock.pauseNext()
    let work = Task {
        if preview {
            _ = try await p.store.inspectPreview(entry, permit: observer)
        } else {
            _ = try await p.store.item(id, permit: observer)
        }
    }
    defer { work.cancel() }
    do {
        defer { clock.resume.signal() }
        try #require(await receivedPreviewEvent(clock.inspecting))
        if cancel { work.cancel() } else { p.reader.lock() }
    }
    if cancel {
        await #expect(throws: CancellationError.self) { try await work.value }
    } else {
        await #expect(throws: ReadingError.stale) { try await work.value }
    }
    #expect(try await p.store.item(id, permit: worker).isCheckingPublisher)
}

@Test(.libraryFixture, arguments: [false, true]) @MainActor
func privateStatusUsesThePolicyAtDeliveryAfterLookingUpPublisherActivity(preview: Bool)
    async throws
{
    let p = try await HistoryLibrary(.protected, policy: "max-age=60, must-revalidate")
    defer { p.close() }
    let id = p.first.id
    let observer = try p.reader.permit()
    _ = try await p.store.pin(id, enabled: true, permit: observer)
    let clock = ActivityClock()
    let worker = SessionPermit(key: p.owner.key, deadline: WindowDeadline(clock))
    let attempt = try await p.store.prepareRefresh(id, permit: worker)
    defer { attempt.activity.finish() }
    let entry = try #require(try await p.store.linkedItems(permit: observer).first)
    p.dates.advance(59)
    let initial = try await p.store.item(id, permit: observer)
    try #require(initial.isFresh && initial.isPinned && initial.canPin && initial.isCheckingPublisher)
    clock.pauseNext()
    let work = Task {
        if preview {
            let inspection = try await p.store.inspectPreview(entry, permit: observer)
            let unavailable = inspection.preview == nil
            #expect(unavailable)
            return inspection.item
        }
        return try await p.store.item(id, permit: observer)
    }
    defer { work.cancel() }
    do {
        defer { clock.resume.signal() }
        try #require(await receivedPreviewEvent(clock.inspecting))
        p.dates.advance(1)
    }
    let result = try await work.value
    #expect(result.reuse == .connectionRequired && result.freshUntil == nil && !result.isFresh)
    #expect(!result.isPinned && !result.canPin)
    #expect(result.pinRequested && result.isCheckingPublisher)
}

private enum StatusExpiry: CaseIterable, Sendable {
    case publisherDuringWorkerCheck, publisherDuringObserverCheck, publisherThenWorker, workerOnly
    case workerDuringObserverCheck, observerDuringWorkerCheck, simultaneous
}

@Test(.libraryFixture, arguments: [false, true], StatusExpiry.allCases) @MainActor
private func privateStatusRechecksReuseDuringTheLastDeadlineRead(preview: Bool, expiry: StatusExpiry)
    async throws
{
    let p = try await HistoryLibrary(.protected, policy: "max-age=60, must-revalidate")
    defer { p.close() }
    let id = p.first.id
    let workerTime = FixtureWindowClock()
    let workerClock = ActivityClock(time: workerTime)
    let observerTime = FixtureWindowClock()
    let observerClock = ActivityClock(time: observerTime)
    let worker = SessionPermit(key: p.owner.key, deadline: WindowDeadline(workerClock))
    let observer = SessionPermit(key: p.owner.key, deadline: WindowDeadline(observerClock))
    _ = try await p.store.pin(id, enabled: true, permit: observer)
    let attempt = try await p.store.prepareRefresh(id, permit: worker)
    defer { attempt.activity.finish() }
    let entry = try #require(try await p.store.linkedItems(permit: observer).first)
    let inspect: @MainActor () async throws -> (LibraryItem, Bool) = {
        if preview {
            let result = try await p.store.inspectPreview(entry, permit: observer)
            return (result.item, result.preview != nil)
        }
        return (try await p.store.item(id, permit: observer), false)
    }

    let freshUntil = p.dates.now.addingTimeInterval(60)
    p.dates.advance(59)
    workerTime.advance(.seconds(299), deliver: false)
    observerTime.advance(.seconds(299), deliver: false)
    let holdObserver = expiry == .publisherDuringObserverCheck || expiry == .workerDuringObserverCheck
    let clock = holdObserver ? observerClock : workerClock
    try await clock.pauseOnLastRead {
        let (initial, hasPreview) = try await inspect()
        try #require(initial.isCheckingPublisher && initial.isFresh && initial.isPinned && initial.canPin)
        try #require(hasPreview == preview)
    }
    let workerOnly = expiry == .workerOnly || expiry == .workerDuringObserverCheck
    let expireWorker = expiry == .publisherThenWorker || workerOnly || expiry == .simultaneous
    let expireObserver = expiry == .observerDuringWorkerCheck || expiry == .simultaneous
    let work = Task { try await inspect() }
    defer { work.cancel() }
    do {
        defer { clock.resume.signal() }
        try #require(await receivedPreviewEvent(clock.inspecting))
        if !workerOnly && expiry != .observerDuringWorkerCheck { p.dates.advance(1) }
        if expireWorker { workerTime.advance(.seconds(1), deliver: false) }
        if expireObserver { observerTime.advance(.seconds(1), deliver: false) }
    }
    if expireObserver {
        await #expect(throws: ReadingError.stale) { _ = try await work.value }
        #expect(throws: ReadingError.stale) { try observer.check() }
        if !expireWorker { try worker.check() }
        return
    }
    let (item, hasPreview) = try await work.value
    try observer.check()
    #expect(item.pinRequested)
    if expireWorker {
        #expect(throws: ReadingError.stale) { try worker.check() }
        #expect(!item.isCheckingPublisher && item.lastFailure == .interrupted)
    } else {
        try worker.check()
        #expect(item.isCheckingPublisher && item.lastFailure == nil)
    }
    if workerOnly {
        #expect(item.isFresh && item.canPin && item.isPinned)
        #expect(item.reuse == .offlineUntil(freshUntil) && item.freshUntil == freshUntil)
        #expect(hasPreview == preview)
    } else {
        #expect(item.reuse == .connectionRequired)
        #expect(item.freshUntil == nil)
        #expect(!item.isFresh)
        #expect(!item.isPinned)
        #expect(!item.canPin)
        #expect(!hasPreview)
        let next = try await p.store.item(id, permit: observer)
        #expect(next.reuse == .connectionRequired && !next.isPinned && !next.canPin && next.pinRequested)
    }
}

private enum IdleChange: CaseIterable, Sendable { case observer, worker, bothExtended }

@Test(.libraryFixture, arguments: [false, true], IdleChange.allCases) @MainActor
private func privateStatusRechecksIdleDeadlinesAfterTheFinalPublisherClockRead(
    preview: Bool, change: IdleChange
) async throws {
    let p = try await HistoryLibrary(.protected, policy: "max-age=600, must-revalidate")
    defer { p.close() }
    let id = p.first.id
    let publisher = ActivityClock()
    let store = LibraryStore(
        root: p.space.root, scope: .protected,
        now: { [dates = p.dates] in
            _ = publisher.now
            return dates.now
        })
    let workerTime = FixtureWindowClock()
    let observerTime = FixtureWindowClock()
    let lookup = ActivityClock(time: workerTime)
    let workerDeadline = WindowDeadline(lookup)
    let observerDeadline = WindowDeadline(observerTime)
    let worker = SessionPermit(key: p.owner.key, deadline: workerDeadline)
    let observer = SessionPermit(key: p.owner.key, deadline: observerDeadline)
    let attempt = try await store.prepareRefresh(id, permit: worker)
    defer { attempt.activity.finish() }
    let entry = try #require(try await store.linkedItems(permit: observer).first)
    workerTime.advance(.seconds(299), deliver: false)
    observerTime.advance(.seconds(299), deliver: false)
    let initial = try await store.inspectPreview(entry, permit: observer)
    try #require(initial.item.isCheckingPublisher && initial.item.isFresh && initial.preview?.pageCount == 4)
    lookup.pauseNext()
    let work = Task {
        if preview {
            let result = try await store.inspectPreview(entry, permit: observer)
            if change != .observer { #expect(result.preview?.pageCount == 4) }
            return result.item
        }
        return try await store.item(id, permit: observer)
    }
    defer { work.cancel() }
    do {
        defer { lookup.resume.signal() }
        try #require(await receivedPreviewEvent(lookup.inspecting))
        // Skip the earlier policy reads used to authorize the body and draw the cover.
        publisher.pauseNext()
    }
    do {
        defer { publisher.resume.signal() }
        try #require(await receivedPreviewEvent(publisher.inspecting))
        if change == .bothExtended {
            #expect(workerDeadline.extendIfActive() && observerDeadline.extendIfActive())
        }
        if change != .worker { observerTime.advance(.seconds(1), deliver: false) }
        if change != .observer { workerTime.advance(.seconds(1), deliver: false) }
    }
    if change == .bothExtended {
        let item = try await work.value
        #expect(item.isCheckingPublisher && item.canPin && item.isFresh)
        try worker.check()
        try observer.check()
        return
    }
    if change == .worker {
        let item = try await work.value
        #expect(!item.isCheckingPublisher && item.lastFailure == .interrupted)
        #expect(item.isFresh && item.canPin)
        try observer.check()
    } else {
        await #expect(throws: ReadingError.stale) { _ = try await work.value }
        let peer = try await store.item(id, permit: worker)
        #expect(peer.isCheckingPublisher && peer.isFresh && peer.canPin)
    }
    let expired = change == .worker ? worker : observer
    #expect(throws: ReadingError.stale) { try expired.check() }
}

@Test(.libraryFixture, arguments: [false, true], [false, true]) @MainActor
func privateStatusStopsCheckingWhenTheWorkerEndsDuringTheFinalObserverCheck(preview: Bool, revoke: Bool)
    async throws
{
    let p = try await HistoryLibrary(.protected)
    defer { p.close() }
    let id = p.first.id
    let first = ActivityClock()
    let last = ActivityClock()
    let worker = SessionPermit(key: p.owner.key, deadline: WindowDeadline(first))
    let observer = SessionPermit(key: p.owner.key, deadline: WindowDeadline(last))
    let attempt = try await p.store.prepareRefresh(id, permit: worker)
    defer { attempt.activity.finish() }
    let entry = try #require(try await p.store.linkedItems(permit: observer).first)
    try #require(try await p.store.item(id, permit: observer).isCheckingPublisher)
    first.pauseNext()
    let work = Task {
        if preview {
            return try await p.store.inspectPreview(entry, permit: observer).item
        }
        return try await p.store.item(id, permit: observer)
    }
    defer { work.cancel() }
    do {
        defer { first.resume.signal() }
        try #require(await receivedPreviewEvent(first.inspecting))
        // Earlier observer checks authorize the body read. Pause only the
        // final one after the worker has been identified.
        last.pauseNext()
    }
    do {
        defer { last.resume.signal() }
        try #require(await receivedPreviewEvent(last.inspecting))
        if revoke { worker.revoke() } else { attempt.activity.finish() }
    }
    let result = try await work.value
    #expect(!result.isCheckingPublisher && result.lastFailure == .interrupted)
    try observer.check()
}

@Test(.libraryFixture, arguments: [false, true], [false, true]) @MainActor
func privateStatusStopsCheckingWhenTheWorkerEndsDuringActivityLookup(preview: Bool, revoke: Bool)
    async throws
{
    let p = try await HistoryLibrary(.protected)
    defer { p.close() }
    let observer = try p.reader.permit()
    let clock = ActivityClock()
    let worker = SessionPermit(key: p.owner.key, deadline: WindowDeadline(clock))
    let id = p.first.id
    let attempt = try await p.store.prepareRefresh(id, permit: worker)
    defer { withExtendedLifetime(attempt) {} }
    let entry = try #require(try await p.store.linkedItems(permit: observer).first)
    try #require(try await p.store.item(id, permit: observer).isCheckingPublisher)
    clock.pauseNext()
    let work = Task {
        if preview {
            return try await p.store.inspectPreview(entry, permit: observer).item
        }
        return try await p.store.item(id, permit: observer)
    }
    defer { work.cancel() }
    do {
        defer { clock.resume.signal() }
        try #require(await receivedPreviewEvent(clock.inspecting))
        if revoke { worker.revoke() } else { attempt.activity.finish() }
    }
    let item = try await work.value
    #expect(!item.isCheckingPublisher && item.lastFailure == .interrupted)
    try observer.check()
    let after = try await p.store.item(id, permit: observer)
    #expect(!after.isCheckingPublisher && after.lastFailure == .interrupted)
}

@Test(.libraryFixture, arguments: [false, true], [false, true]) @MainActor
func libraryPreviewAbandonsQueuedPrivateWorkBeforeTakingBytes(local: Bool, cancel: Bool) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let drawing = DispatchSemaphore(value: 0)
    let resume = DispatchSemaphore(value: 0)
    let ordinary = LibraryStore(
        root: space.root, scope: .ordinary, now: { dates.now },
        checkpoint: {
            guard $0 == .didDrawPreview else { return }
            drawing.signal()
            #expect(resume.wait(timeout: .now() + 15) == .success)
        })
    let first = WindowSession(scope: .ordinary)
    defer { first.close() }
    let grant = try first.permit()
    _ = try await ordinary.saveTestManual(.original, response: dates.response("public"), permit: grant)
    let active = try #require(try await ordinary.linkedItems(permit: grant).first)

    let started = DispatchSemaphore(value: 0)
    let finished = DispatchSemaphore(value: 0)
    let reads = OSAllocatedUnfairLock(initialState: 0)
    let store = LibraryStore(
        root: space.root, scope: .protected, now: { dates.now },
        checkpoint: {
            if $0 == .willReadPreview { reads.withLock { $0 += 1 } }
            if $0 == .queuedPreview || $0 == .willReadPreview { started.signal() }
        })
    let reader = WindowSession(scope: .protected, authenticator: StorageOwner())
    defer { reader.close() }
    try await reader.unlock()
    let permit = try reader.permit()
    let inspect: @MainActor () async throws -> LibraryPreview?
    if local {
        let file = space.root.appending(component: "Chart.pdf")
        try ReferenceManual.pdf(.original).write(to: file)
        let files = LocalFiles()
        try await reader.openFile(file, using: files)
        try await reader.rememberLocal(in: store, using: files)
        let entry = try #require(try await store.localItems(permit: permit).first)
        inspect = { try await reader.preview(entry, in: store) }
    } else {
        _ = try await store.saveTestManual(.original, response: dates.response("private"), permit: permit)
        let entry = try #require(try await store.linkedItems(permit: permit).first)
        inspect = { try await store.inspectPreview(entry, permit: permit).preview }
    }

    let rendering = Task { try await ordinary.inspectPreview(active, permit: grant) }
    let pending: Task<LibraryPreview?, any Error>
    var replacement: Task<LibraryPreview?, any Error>?
    do {
        defer { resume.signal() }
        try #require(await receivedPreviewEvent(drawing))
        pending = Task {
            defer { finished.signal() }
            return try await inspect()
        }
        try #require(await receivedPreviewEvent(started))
        if cancel { pending.cancel() } else { reader.lock() }
        try #require(await receivedPreviewEvent(finished))
        if cancel {
            replacement = Task { try await inspect() }
            try #require(await receivedPreviewEvent(started))
        }
        #expect(reads.withLock { $0 } == 0)
    }
    #expect(try await rendering.value.preview?.pageCount == 4)
    if cancel {
        await #expect(throws: CancellationError.self) { try await pending.value }
        #expect(try await replacement?.value?.pageCount == 4)
        #expect(reads.withLock { $0 } == 1)
    } else {
        await #expect(throws: ReadingError.stale) { try await pending.value }
    }
}

@Test(.libraryFixture) @MainActor
func libraryPreviewUsesTheDefaultBodyOnceAndLeavesNoDerivativeOnDisk() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let reads = OSAllocatedUnfairLock(initialState: 0)
    let store = LibraryStore(
        root: space.root, scope: .ordinary, now: { dates.now },
        checkpoint: { if $0 == .willReadPreview { reads.withLock { $0 += 1 } } })
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let saved = try await store.saveTestManual(
        .original, response: dates.response("max-age=600"), permit: permit)
    let server = try await LocalPublisher.start([.manual(.inserted)])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    _ = try await client.check(saved.item.id, permit: permit)
    let entry = try #require(try await store.linkedItems(permit: permit).first)
    try #require(entry.hasUpdate)
    let files = Set(space.files)
    #expect(reads.withLock { $0 } == 0)
    let other = LibraryStore(root: space.root, scope: .ordinary)
    await #expect(throws: ReadingError.stale) { try await other.inspectPreview(entry, permit: permit) }
    let (item, preview) = try await store.inspectPreview(entry, permit: permit)
    #expect(item.revision == saved.item.revision && item.canPin)
    #expect(preview?.pageCount == 4)
    let image = try #require(preview?.image)
    #expect(image.width > 0 && image.width < image.height && image.height <= 512)
    #expect(reads.withLock { $0 } == 1)
    #expect(Set(space.files) == files)
    let choice = try await owner.openSaved(entry.id, from: store)
    #expect(choice.revision == saved.item.revision)
    let update = try #require(try await owner.revisionChoices(in: store).first)
    _ = try await owner.activate(update, in: store, resolution: .beginning)
    #expect(preview?.image == nil && preview?.pageCount == nil)
    await #expect(throws: ReadingError.stale) { try await store.inspectPreview(entry, permit: permit) }
    #expect(reads.withLock { $0 } == 1)
    #expect(server.requests.count == 1)
}

@Test(.libraryFixture, arguments: ["no-cache", "no-store"]) @MainActor
func libraryPreviewWithdrawsPublishedArtworkWhenRevalidationChangesReuse(_ policy: String) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let server = try await LocalPublisher.start([
        .manual(.original, policy: "max-age=600", etag: "\"a\""),
        .init(304, headers: ["Cache-Control": policy]),
    ])
    defer { server.stop() }
    let client = LinkedLibrary(store: store, route: server.route)
    let permit = try owner.permit()
    _ = try await owner.openLink(PublisherURL("https://manuals.example.com/current"), using: client)
    try await store.save(owner.captureProgress(.focusedNavigation))
    let entry = try #require(try await store.linkedItems(permit: permit).first)
    let result = try await store.inspectPreview(entry, permit: permit)
    let cover = try #require(result.preview)
    try #require(cover.image != nil && cover.pageCount == 4 && entry.title != nil && entry.position != nil)
    _ = try await client.check(entry.id, permit: permit)
    #expect(server.requests.count == 2 && server.requests.last?.fields["if-none-match"] == "\"a\"")
    #expect(cover.image == nil && cover.pageCount == nil)
    #expect(entry.title == nil && entry.position == nil)
    let refreshed = try #require(try await store.linkedItems(permit: permit).first)
    #expect(refreshed.host == entry.host && refreshed.title == nil && refreshed.position == nil)
    #expect(try await store.inspectPreview(refreshed, permit: permit).preview == nil)
}

@Test(.libraryFixture) @MainActor
func libraryPreviewEndsOnlyTheRemovedDocumentsAuthorization() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .ordinary)
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let permit = try owner.permit()
    let file = space.root.appending(component: "Chart.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let files = LocalFiles()
    try await owner.openFile(file, using: files)
    try await owner.rememberLocal(in: store, using: files)
    let other = LibraryStore(root: space.root, scope: .ordinary)
    let foreign = try #require(try await other.localItems(permit: permit).first)
    #expect(try await owner.preview(foreign, in: store) == nil)
    let temporary = try #require(try await store.localItems(permit: permit).first)
    let previous = try #require(try await owner.preview(temporary, in: store))
    _ = try await owner.open(OpenPDF(data: ReferenceManual.pdf(.inserted)))
    #expect(previous.image == nil && previous.pageCount == nil)
    _ = try await owner.reopenLocal(temporary.id, from: store, using: files)
    #expect(previous.image == nil && previous.pageCount == nil)
    let local = try #require(try await store.localItems(permit: permit).first)
    let open = try #require(try await owner.preview(local, in: store))
    let dates = TestDates()
    _ = try await store.saveTestManual(.original, response: dates.response("public"), permit: permit)
    let link = try #require(try await store.linkedItems(permit: permit).first)
    let result = try await store.inspectPreview(link, permit: permit)
    let downloaded = try #require(result.preview)
    try #require(open.pageCount == 4 && downloaded.pageCount == 4)
    try await owner.confirmRemoval(owner.reviewRemoval(.download, of: link, in: store))
    #expect(downloaded.image == nil && downloaded.pageCount == nil)
    #expect(open.image != nil && open.pageCount == 4)
    #expect(try owner.perform(.inspect).document == local.id)
    try await owner.confirmRemoval(owner.reviewLocalRemoval(local.id, in: store))
    #expect(open.image == nil && open.pageCount == nil)
    #expect(throws: ReadingError.empty) { try owner.perform(.inspect) }
}

@Test(.libraryFixture, arguments: ["no-cache", "max-age=60, must-revalidate", "public"]) @MainActor
func libraryPreviewChecksPolicyBeforeReadingAndNeverUsesMissingOrCorruptBytes(_ policy: String) async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let dates = TestDates()
    let reads = OSAllocatedUnfairLock(initialState: 0)
    let store = LibraryStore(
        root: space.root, scope: .ordinary, now: { dates.now },
        checkpoint: { if $0 == .willReadPreview { reads.withLock { $0 += 1 } } })
    let reader = WindowSession(scope: .ordinary)
    defer { reader.close() }
    let permit = try reader.permit()
    _ = try await store.saveTestManual(.original, response: dates.response(policy), permit: permit)
    let entry = try #require(try await store.linkedItems(permit: permit).first)
    let first = try await store.inspectPreview(entry, permit: permit)
    if policy == "no-cache" {
        #expect(first.preview == nil && first.item.reuse == .connectionRequired)
        #expect(reads.withLock { $0 } == 0)
    } else {
        #expect(first.preview?.image != nil && reads.withLock { $0 } == 1)
    }
    dates.advance(60)
    if policy.hasPrefix("max-age") {
        #expect(first.preview?.image == nil && first.preview?.pageCount == nil)
        let expired = try await store.inspectPreview(entry, permit: permit)
        #expect(expired.preview == nil && expired.item.reuse == .connectionRequired)
        #expect(reads.withLock { $0 } == 1)
    }
    let body = try #require(space.files.first { $0.pathExtension == "body" })
    try Data([0]).write(to: body)
    let broken = try await store.inspectPreview(entry, permit: permit)
    #expect(broken.preview == nil && broken.item.reuse == .connectionRequired)
    try FileManager.default.removeItem(at: body)
    let missing = try await store.inspectPreview(entry, permit: permit)
    #expect(missing.preview == nil && missing.item.reuse == .connectionRequired)
}

@Test(.libraryFixture) @MainActor
func libraryPreviewRequiresTheRememberedOpeningAndCurrentGrant() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let file = space.root.appending(component: "Chart.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let store = LibraryStore(root: space.root, scope: .protected)
    let identity = StorageOwner()
    let reader = WindowSession(scope: .protected, authenticator: identity)
    let peer = WindowSession(scope: .protected, authenticator: identity)
    defer {
        reader.close()
        peer.close()
    }
    try await reader.unlock()
    try await peer.unlock()
    let files = LocalFiles()
    try await reader.openFile(file, using: files)
    #expect(try await store.localItems(permit: reader.permit()).isEmpty)
    try await reader.rememberLocal(in: store, using: files)
    let entry = try #require(try await store.localItems(permit: reader.permit()).first)
    let peerEntry = try #require(try await store.localItems(permit: peer.permit()).first)
    try FileManager.default.removeItem(at: file)
    #expect(try await peer.preview(peerEntry, in: store) == nil)
    #expect(try await reader.preview(peerEntry, in: store) == nil)
    let local = try #require(try await reader.preview(entry, in: store))
    let permit = try reader.permit()
    let dates = TestDates()
    _ = try await store.saveTestManual(.original, response: dates.response("private"), permit: permit)
    let link = try #require(try await store.linkedItems(permit: permit).first)
    let linked = try await store.inspectPreview(link, permit: permit)
    #expect(local.pageCount == 4 && local.image != nil && linked.preview?.image != nil)
    reader.lock()
    #expect(local.image == nil && local.pageCount == nil && linked.preview?.image == nil)
    await #expect(throws: ReadingError.stale) { try await store.inspectPreview(link, permit: permit) }
    try await reader.unlock()
    #expect(try await reader.preview(entry, in: store) == nil)
    await #expect(throws: ReadingError.stale) {
        try await store.inspectPreview(link, permit: reader.permit())
    }
}

private enum PreviewBody: CaseIterable, Sendable { case intact, expired, missing, corrupt }

@Test(.libraryFixture, arguments: PreviewBody.allCases, [false, true]) @MainActor
private func previewRequiresTheSameListingAfterTheFinalStatusCheck(body: PreviewBody, retire: Bool)
    async throws
{
    let p = try await HistoryLibrary(.protected, policy: "max-age=60, must-revalidate")
    defer { p.close() }
    let clock = ActivityClock()
    let worker = SessionPermit(key: p.owner.key, deadline: WindowDeadline(clock))
    let attempt = try await p.store.prepareRefresh(p.first.id, permit: worker)
    defer { attempt.activity.finish() }
    let grant = try p.reader.permit()
    let entry = try #require(try await p.store.linkedItems(permit: grant).first)
    let file = try #require(p.space.files.first { $0.pathExtension == "body" })
    switch body {
    case .intact: break
    case .expired: p.dates.advance(60)
    case .missing: try FileManager.default.removeItem(at: file)
    case .corrupt: try Data([0]).write(to: file)
    }
    clock.pauseNext()
    let work = Task { try await p.store.inspectPreview(entry, permit: grant) }
    defer { work.cancel() }
    do {
        defer { clock.resume.signal() }
        try #require(await receivedPreviewEvent(clock.inspecting))
        p.store.changes.changedLink(retire ? entry.id : UUID(), in: p.store)
        try #require(entry.lifetime.isCurrent != retire)
    }
    if retire {
        await #expect(throws: ReadingError.stale) { _ = try await work.value }
    } else {
        let row = try await work.value
        #expect(row.item.id == entry.id && row.item.isCheckingPublisher)
        #expect(row.item.canPin == (body == .intact))
        #expect((row.preview?.image != nil) == (body == .intact))
    }
}
