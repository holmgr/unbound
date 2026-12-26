import AppKit
import CryptoKit
import SwiftUI
import Testing
import UnboundCore
import UnboundFixtures
import os

@testable import UnboundViews

@MainActor private final class ManualActivity: PublisherActivity {
    var shouldDefer = false
    var callback: (@MainActor @Sendable () async -> LinkedLibrary.ScheduledPass)?
    var started = 0
    var stopped = 0

    func schedule(_ job: @escaping @MainActor @Sendable () async -> LinkedLibrary.ScheduledPass) {
        callback = job
        started += 1
    }
    func invalidate() {
        callback = nil
        stopped += 1
    }
}

@MainActor private final class ScheduledProfile {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let app = NotificationCenter()
    let workspace = NotificationCenter()
    let owner = SceneOwner()
    let activity = ManualActivity()
    let windows: PrivateWindows
    let time = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_744_170_000))
    let server: LocalPublisher
    let ordinary: LinkedLibrary
    let personal: LinkedLibrary
    let scheduler: ScheduledChecks

    init(_ replies: [LocalPublisher.Reply]) async throws {
        server = try await LocalPublisher.start(replies)
        windows = PrivateWindows(application: app, workspace: workspace, distributed: NotificationCenter())
        let now: @Sendable () -> Date = { [time] in time.withLock { $0 } }
        ordinary = LinkedLibrary(
            store: LibraryStore(root: root, scope: .ordinary, now: now), route: server.route)
        personal = LinkedLibrary(
            store: LibraryStore(root: root, scope: .protected, now: now), route: server.route)
        scheduler = ScheduledChecks(
            ordinary: ordinary, personal: personal, windows: windows, workspace: workspace, activity: activity
        )
    }

    func seed(_ scope: Protection) async throws {
        let session = WindowSession(scope: scope, authenticator: owner)
        defer { session.close() }
        if scope == .protected { try await session.unlock() }
        _ = try await session.openLink(
            PublisherURL("https://manuals.example.com/current"),
            using: scope == .ordinary ? ordinary : personal)
        advanceDay()
    }

    func advanceDay() { time.withLock { $0.addTimeInterval(86_400) } }
    func wake() { workspace.post(name: NSWorkspace.didWakeNotification, object: nil) }

    func close() {
        scheduler.stop()
        server.stop()
        try? FileManager.default.removeItem(at: root)
    }
}

private func manualReply() -> LocalPublisher.Reply {
    .init(200, headers: ["ETag": "\"a\""], body: ReferenceManual.pdf(.original))
}

@Test @MainActor
func scheduledChecksCatchUpWithoutOpenWindowsAndRespectDeferralOnWake() async throws {
    let profile = try await ScheduledProfile([manualReply(), .init(304), .init(304), .init(304)])
    defer { profile.close() }
    try await profile.seed(.ordinary)
    let service = profile.scheduler
    let activity = profile.activity
    service.start()
    service.start()
    #expect(activity.started == 1)
    let tick = try #require(activity.callback)
    try await profile.server.waitForRequest(2)
    #expect(await tick() == .finished)
    #expect(profile.server.requests.count == 2)
    profile.advanceDay()
    activity.shouldDefer = true
    profile.wake()
    #expect(await tick() == .deferred)
    #expect(profile.server.requests.count == 2)
    activity.shouldDefer = false
    profile.wake()
    try await profile.server.waitForRequest(3)
    #expect(await tick() == .finished)
    #expect(profile.server.requests.count == 3)
    service.stop()
    service.stop()
    #expect(activity.stopped == 1)
    profile.advanceDay()
    profile.wake()
    #expect(await tick() == .finished)
    #expect(profile.server.requests.count == 3)
    // Cancelled Quit must create a new generation. A late prior tick cannot use it.
    activity.shouldDefer = true
    service.start()
    #expect(activity.started == 2)
    let restarted = try #require(activity.callback)
    #expect(await restarted() == .deferred)
    activity.shouldDefer = false
    #expect(await tick() == .finished)
    #expect(profile.server.requests.count == 3)
    #expect(await restarted() == .finished)
    #expect(profile.server.requests.count == 4)
    #expect(profile.owner.prompts == 0)
    #expect(
        !FileManager.default.fileExists(atPath: profile.root.appending(component: "Protected.noindex").path))
}

@Test @MainActor
func scheduledChecksCancelHeldWorkOnQuitAndFinishPendingActivity() async throws {
    let profile = try await ScheduledProfile([manualReply(), .init(200, hold: true)])
    defer { profile.close() }
    try await profile.seed(.ordinary)
    profile.scheduler.start()
    let tick = try #require(profile.activity.callback)
    let waiting = Task { await tick() }
    try await profile.server.waitForRequest(2)
    profile.wake()
    profile.scheduler.stop()
    #expect(await waiting.value == .finished)
    #expect(profile.server.requests.count == 2)
    #expect(profile.activity.callback == nil)
}

@Test(.hostedScene) @MainActor
func scheduledChecksOnlyUseAFreshPrivateGrantAndNeverRequestAnUnlock() async throws {
    let profile = try await ScheduledProfile([manualReply(), .init(304), .init(200, hold: true)])
    defer { profile.close() }
    try await profile.seed(.protected)
    let session = WindowSession(scope: .protected, authenticator: profile.owner)
    let surface = PrivateWindowSurface()
    let policy = WindowProtection(session: session, visible: { true }, cover: surface.cover)
    let protection = try #require(policy)
    let reading = PrivateReading(protection: protection, surface: surface, store: profile.personal.store)
    let host = ShieldedHost(dark: true) {
        PrivateReader(reading: reading, windows: profile.windows, restoration: .constant(nil))
    }
    defer {
        reading.reader.close()
        host.window.close()
    }
    try await host.settle { host.element("private.unlock") != nil }
    let previous = profile.owner.prompts
    profile.scheduler.start()
    let tick = try #require(profile.activity.callback)
    profile.wake()
    #expect(await tick() == .finished)
    #expect(profile.owner.prompts == previous)
    #expect(profile.server.requests.count == 1)
    profile.owner.cancelled = true
    try #require(host.press("private.unlock"))
    try await host.settle { profile.owner.prompts == previous + 1 && host.element("private.unlock") != nil }
    #expect(await tick() == .finished)
    #expect(profile.server.requests.count == 1)
    profile.owner.cancelled = false
    try #require(host.press("private.unlock"))
    try await profile.server.waitForRequest(2)
    #expect(await tick() == .finished)
    #expect(profile.owner.prompts == previous + 2)
    #expect(profile.server.requests.count == 2)
    profile.advanceDay()
    let waiting = Task { await tick() }
    try await profile.server.waitForRequest(3)
    profile.app.post(name: NSApplication.willResignActiveNotification, object: nil)
    #expect(session.isLocked)
    #expect(await waiting.value == .finished)
    profile.advanceDay()
    profile.wake()
    #expect(await tick() == .finished)
    #expect(profile.server.requests.count == 3)
    #expect(profile.owner.prompts == previous + 2)
}

private actor ScheduleKey: OwnerChallenge {
    var key: SymmetricKey?
    init(_ key: SymmetricKey) { self.key = key }
    func confirmOwner() async throws {}
    func confirmRemoval() async throws {}
    func readKey() throws -> SymmetricKey? { key }
    func addKey() throws { throw ReadingError.restricted }
    func deleteKey() throws { key = nil }
    func invalidate() {}
}

@Test(.hostedScene) @MainActor
func scheduledChecksCannotRecreatePrivateDataAfterAConfirmedRemoval() async throws {
    let profile = try await ScheduledProfile([manualReply(), .init(200, hold: true)])
    defer { profile.close() }
    try await profile.seed(.protected)
    let store = profile.personal.store
    let key = ScheduleKey(profile.owner.key)
    let session = WindowSession.privateWindow(store: store, visible: { true }, make: { key })
    let surface = PrivateWindowSurface()
    let candidate = WindowProtection(session: session, visible: { true }, cover: surface.cover)
    let policy = try #require(candidate)
    let reading = PrivateReading(protection: policy, surface: surface, store: store)
    let host = ShieldedHost(dark: false) {
        PrivateReader(reading: reading, windows: profile.windows, restoration: .constant(nil))
    }
    defer {
        reading.reader.close()
        host.window.close()
    }
    try await host.settle { host.element("private.unlock") != nil }
    profile.scheduler.start()
    let tick = try #require(profile.activity.callback)
    try #require(host.press("private.unlock"))
    try await profile.server.waitForRequest(2)
    let waiting = Task { await tick() }
    let grant = try #require(profile.windows.activePermit())
    try await session.removePrivateLibrary(confirmed: true)
    #expect(session.isLocked && profile.windows.activePermit() == nil)
    #expect(throws: ReadingError.stale) { try grant.check() }
    #expect(await waiting.value == .finished)
    try await host.settle { host.element("private.unlock") != nil }
    profile.advanceDay()
    profile.wake()
    #expect(await tick() == .finished)
    #expect(profile.server.requests.count == 2)
    for name in ["Protected.noindex", "RemovingProtected.noindex"] {
        #expect(!FileManager.default.fileExists(atPath: profile.root.appending(component: name).path))
    }
}
