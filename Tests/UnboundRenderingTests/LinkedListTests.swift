import CryptoKit
import Foundation
import Testing
import UnboundFixtures
import os

@testable import UnboundCore
@testable import UnboundRendering

@MainActor private final class ListOwner: SessionAuthenticating {
    let key = SymmetricKey(size: .bits256)
    func authenticate() async throws -> SymmetricKey { key }
    func cancel() {}
}

@MainActor private final class ListProfile {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let owner = ListOwner()
    let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_744_170_000))
    let store: LibraryStore
    let client: LinkedLibrary
    let server: LocalPublisher
    let reader: ReaderWindow
    let welcome: ReaderWindow

    init(
        _ scope: Protection, count: Int = 1, policy: String = "public",
        additionalReplies: [LocalPublisher.Reply] = [],
        checkpoint: @escaping @Sendable (StorageCheckpoint) -> Void = { _ in }
    ) async throws {
        server = try await ReaderFixture.publisher(
            Array(
                repeating: .init(
                    200, headers: ["Cache-Control": policy], body: ReferenceManual.pdf(.original)),
                count: count) + additionalReplies)
        store = LibraryStore(
            root: root, scope: scope, now: { [clock] in clock.withLock { $0 } }, checkpoint: checkpoint)
        client = LinkedLibrary(store: store, route: server.route)
        reader = ReaderWindow(session: WindowSession(scope: scope, authenticator: owner), client: client)
        welcome = ReaderWindow(session: WindowSession(scope: scope, authenticator: owner), client: client)
        if scope == .protected { try await reader.session.unlock() }
    }

    func link(_ index: Int) async throws -> UUID {
        clock.withLock { $0.addTimeInterval(60) }
        let draft = try #require(reader.enterLink("https://manuals.example.com/current?v=\(index)"))
        try draft.choose(.manualOnly)
        // Each link is new, but a failed open can leave the previous document displayed.
        let before = server.activity
        await reader.submitLink(draft)?.value
        #expect(await reader.finishWrites())
        let after = server.activity
        if after.received == before.received {
            let priorWaits = before.clients[.waitingAddressInUse, default: 0]
            if after.clients[.waitingAddressInUse, default: 0] > priorWaits {
                Issue.record("Missing link GET with an address-in-use wait observed")
            } else {
                Issue.record("Missing link GET without an address-in-use wait observed")
            }
        }
        return try #require(reader.display.reading?.document)
    }

    func waitForList(_ ready: () -> Bool) async throws {
        let until = ContinuousClock.now.advanced(by: .seconds(3))
        while !ready() {
            try #require(ContinuousClock.now < until)
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    func close() {
        welcome.close()
        reader.close()
        server.stop()
        try? FileManager.default.removeItem(at: root)
    }
}

@Test(.readerFixture) @MainActor
func libraryKeepsLocalRetryAfterAnUnrelatedTemporaryOpen() async throws {
    let p = try await ListProfile(.ordinary)
    defer { p.close() }
    let linked = try await p.link(0)
    let file = p.root.appending(component: "Chart.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    await p.reader.openFile(file).value
    await p.reader.remember()?.value
    let local = try #require(p.reader.rememberedDocument)

    let reader = ReaderWindow(session: WindowSession(scope: .ordinary), client: p.client)
    defer { reader.close() }
    // The global catalog check succeeds before the local listing fails.
    await reader.recovery.check()
    let files = await p.store.files
    let permit = try reader.session.permit()
    let fault = UUID()
    try CatalogDatabase.transaction(files, .write, permit: permit) {
        try $0.put(Data([0]), id: fault, kind: .local)
    }
    await reader.loadRecentFiles()
    let library = reader.library
    try #require(library.filesUnavailable && library.results.map(\.id) == [linked])
    try CatalogDatabase.transaction(files, .write, permit: permit) { try $0.remove(fault, kind: .local) }

    let other = p.root.appending(component: "Other.pdf")
    try ReferenceManual.pdf(.inserted).write(to: other)
    await reader.openFile(other).value
    try #require(reader.canRemember && reader.display.reading != nil)
    #expect(library.filesUnavailable && library.count(.local) == nil)
    #expect(library.count(.all) == nil && library.results.map(\.id) == [linked])
    await reader.checkLibrary()
    #expect(!library.filesUnavailable && library.count(.local) == 1)
    #expect(library.localItems.map(\.id) == [local] && library.count(.all) == 2)
    #expect(p.server.requests.count == 1)
}

@Test(.readerFixture) @MainActor
func linkedListFailuresKeepOnlyCurrentVerifiedSourcesAfterStartup() async throws {
    let p = try await ListProfile(.ordinary)
    defer { p.close() }
    let linked = try await p.link(0)
    let url = p.root.appending(component: "Chart.pdf")
    try ReferenceManual.pdf(.original).write(to: url)
    await p.reader.openFile(url).value
    await p.reader.remember()?.value
    let reader = p.welcome
    await reader.checkLibrary()
    let library = reader.library
    let saved = try #require(library.localItems.first)
    reader.showLibrary()
    let token = try #require(reader.libraryID)
    try #require(reader.browse(.select(saved.id), from: token))
    try #require(reader.dismissLibrary(token))
    let files = await p.store.files
    let grant = try reader.session.permit()
    let fault = UUID()
    try CatalogDatabase.transaction(files, .write, permit: grant) {
        try $0.put(Data([0]), id: fault, kind: .local)
    }
    await reader.checkLibrary()
    #expect(reader.recovery.state == .clear)
    #expect(library.filesUnavailable && !library.linksUnavailable)
    #expect(library.recents.map(\.id) == [linked])
    #expect(library.selected(in: library.results) == linked)
    #expect(reader.menuRecents.map(\.id) == [linked])
    #expect(reader.openRecent(.file(saved)) == nil)

    // A cold catalog check still has to authenticate the entire catalog.
    p.reader.close()
    let cold = ReaderWindow(
        session: WindowSession(scope: .ordinary),
        store: LibraryStore(root: p.root, scope: .ordinary))
    defer { cold.close() }
    await cold.checkLibrary()
    #expect(cold.recovery.state == .unavailable && cold.library.recents.isEmpty)
    #expect(cold.menuRecents.isEmpty)

    try CatalogDatabase.transaction(files, .write, permit: grant) {
        try $0.remove(fault, kind: .local)
        try $0.put(Data([0]), id: fault)
    }
    await reader.checkLibrary()
    #expect(!library.filesUnavailable && library.linksUnavailable)
    #expect(library.recents.map(\.id) == [saved.id])
    try CatalogDatabase.transaction(files, .write, permit: grant) { try $0.remove(fault) }
    await reader.checkLibrary()
    await cold.checkLibrary()
    #expect(!library.filesUnavailable && !library.linksUnavailable)
    #expect(library.selected(in: library.results) == saved.id)
    #expect(cold.recovery.state == .clear && cold.library.recents.count == 2)
    #expect(library.recents.count == 2 && p.server.requests.count == 1)
}

@Test(.readerFixture, arguments: [false, true]) @MainActor
func continueReadingSupersedesASlowFileOpenWithoutContactingThePublisher(resumeLink: Bool) async throws {
    let p = try await ListProfile(.ordinary, policy: "no-cache")
    defer { p.close() }
    let link = try await p.link(0)
    let file = p.root.appending(component: "Chart.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    await p.reader.openFile(file).value
    try await p.reader.display.go(to: 1)
    await p.reader.remember()?.value
    let local = try #require(p.reader.rememberedDocument)
    let reader = p.welcome
    await reader.checkLibrary()
    let chosen = try #require(reader.library.recents.first { $0.id == (resumeLink ? link : local) })

    let slow = p.root.appending(component: "Other.pdf")
    try ReferenceManual.pdf(.inserted).write(to: slow)
    let gate = BlockedDocument(slow)
    NSFileCoordinator.addFilePresenter(gate)
    defer {
        gate.releaseRead()
        NSFileCoordinator.removeFilePresenter(gate)
    }
    let pending = reader.openFile(slow)
    try await gate.waitForRead()
    try #require(reader.isOpening && reader.display.reading == nil)
    let resume = reader.openDocument(chosen)
    gate.releaseRead()
    await pending.value
    await resume?.value
    #expect(!reader.isOpening && p.server.requests.count == 1)
    if resumeLink {
        #expect(reader.display.reading == nil && reader.publisherRecoveryDocument == link)
        #expect(reader.problem == .publisher(.restricted) && reader.reconnectHost == "manuals.example.com")
    } else {
        #expect(reader.problem == nil && reader.rememberedDocument == local)
        #expect(reader.display.reading?.anchor.page == 1)
    }
}

@Test(.readerFixture) @MainActor
func linkedListCombinesFourRecentsAndKeepsAllPinsReachableWithoutFetching() async throws {
    let p = try await ListProfile(.ordinary, count: 4)
    defer { p.close() }
    let first = try await p.link(0)
    let a = try await p.link(1)
    p.clock.withLock { $0.addTimeInterval(60) }
    let file = p.root.appending(component: "Chart.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    await p.reader.openFile(file).value
    await p.reader.remember()?.value
    let local = try #require(p.reader.display.reading?.document)
    let b = try await p.link(2)
    let c = try await p.link(3)
    let list = p.welcome.library
    try await p.waitForList { list.linkedItems.count == 4 && list.localItems.count == 1 }
    #expect(list.recents.map(\.id) == [c, b, local, a])
    let old = try #require(list.linkedItems.last)
    #expect(old.id == first && list.pinnedLinks.isEmpty)
    _ = try await p.store.pin(first, enabled: true, permit: p.reader.session.permit())
    try await p.waitForList { list.pinnedLinks.count == 1 }
    let pinned = try #require(list.pinnedLinks.first)
    #expect(pinned.id == first && list.otherLinks.map(\.id) == [c, b, a])
    #expect(list.recents.map(\.id) == [c, b, local, a])
    await #expect(throws: ReadingError.stale) { try await list.inspect(old) }
    let item = try await list.inspect(pinned)
    #expect(item.isPinned && item.reuse == .offline && item.updates == .manualOnly)
    p.welcome.showLibrary()
    let token = try #require(p.welcome.libraryID)
    #expect(p.welcome.openEntry(old, from: token) == nil)
    #expect(p.welcome.libraryID == token)
    await p.welcome.openEntry(pinned, from: token)?.value
    #expect(p.welcome.display.reading?.document == first && p.welcome.libraryID == nil)
    #expect(await p.welcome.finishWrites())
    #expect(p.server.requests.count == 4)
}

@Test(.readerFixture) @MainActor
func linkedListDiscardsPrivateInspectionsAndActionsAtLockAndOnNewPresentation() async throws {
    let p = try await ListProfile(.protected)
    defer { p.close() }
    let first = try await p.link(0)
    let list = p.welcome.library
    #expect(list.recents.isEmpty)
    try await p.welcome.session.unlock()
    await p.welcome.checkLibrary()
    p.welcome.showLibrary()
    let panel = try #require(p.welcome.libraryID)
    let entry = try #require(list.linkedItems.first)
    #expect(entry.id == first && entry.host != nil)
    p.welcome.session.lock()
    #expect(list.recents.isEmpty && entry.host == nil && p.welcome.libraryID == nil)
    await #expect(throws: ReadingError.locked) { try await list.inspect(entry) }
    try await p.welcome.session.unlock()
    await p.welcome.checkLibrary()
    let current = try #require(list.linkedItems.first)
    p.welcome.showLibrary()
    let fresh = try #require(p.welcome.libraryID)
    #expect(p.welcome.openEntry(current, from: panel) == nil)
    #expect(p.welcome.openEntry(entry, from: fresh) == nil)
    #expect(p.welcome.openEntry(current) == nil)
    #expect(p.welcome.dismissLibrary(fresh))
    await p.welcome.openEntry(current)?.value
    #expect(p.welcome.display.reading?.document == first)
    #expect(await p.welcome.finishWrites())
    p.welcome.session.lock()
    #expect(list.recents.isEmpty && list.linkedItems.isEmpty && current.title == nil)
    #expect(p.server.requests.count == 1)
}

@Test(.readerFixture) @MainActor
func linkedListRechecksTheVisibleDownloadAndRecoversAfterCatalogFailure() async throws {
    let p = try await ListProfile(.ordinary)
    defer { p.close() }
    let first = try await p.link(0)
    let list = p.welcome.library
    try await p.waitForList { list.linkedItems.first?.id == first }
    let entry = try #require(list.linkedItems.first)
    let initial = try await list.inspect(entry)
    #expect(initial.reuse == .offline)
    let root = p.root.appending(component: "Ordinary.noindex")
    let contents = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
    let body = try #require(contents.first { $0.pathExtension == "body" })
    try FileManager.default.removeItem(at: body)
    let next = try await list.inspect(entry)
    #expect(!next.canPin && next.reuse == .connectionRequired)
    let copy = p.root.appending(component: "backup")
    try FileManager.default.moveItem(at: root, to: copy)
    try Data([0]).write(to: root)
    await p.welcome.loadRecentFiles()
    #expect(list.linksUnavailable && list.linkedItems.isEmpty)
    #expect(p.welcome.openEntry(entry) == nil)
    try FileManager.default.removeItem(at: root)
    try FileManager.default.moveItem(at: copy, to: root)
    await p.welcome.loadRecentFiles()
    #expect(!list.linksUnavailable && list.linkedItems.first?.id == first)
    #expect(p.server.requests.count == 1)
}

/// Stop only the requested write, after the peer has inspected its own row.
private final class LinkWriteGate: Sendable {
    let armed = OSAllocatedUnfairLock(initialState: false)
    private let waiting = OSAllocatedUnfairLock(initialState: false)
    private let resume = DispatchSemaphore(value: 0)

    func pause() {
        guard armed.withLock({ $0 }) else { return }
        waiting.withLock { $0 = true }
        #expect(resume.wait(timeout: .now() + 6) == .success)
    }

    @MainActor func lockWriter(_ p: ListProfile) async throws {
        try await whilePaused(p) {
            p.reader.session.lock()
            try #require(p.reader.session.isLocked && p.reader.display.reading == nil)
        }
    }

    @MainActor func whilePaused(_ p: ListProfile, _ check: () throws -> Void) async throws {
        defer { resume.signal() }
        try await p.waitForList { waiting.withLock { $0 } }
        try check()
    }
}

@Test(.readerFixture) @MainActor
func libraryOfflineCheckWithdrawsThePriorDefaultAtActivationCommit() async throws {
    let gate = LinkWriteGate()
    let p = try await ListProfile(
        .ordinary, policy: "max-age=120, must-revalidate",
        additionalReplies: [
            .init(200, headers: ["Cache-Control": "public"], body: ReferenceManual.pdf(.inserted))
        ],
        checkpoint: { if $0 == .committedActivation { gate.pause() } })
    defer { p.close() }
    let id = try await p.link(0)
    let writer = p.reader.session
    let original = try writer.perform(.inspect).revision
    _ = try await p.client.check(id, permit: writer.permit())
    let update = try #require(try await writer.revisionChoices(in: p.store).first)
    try #require(
        try await writer.activate(update, in: p.store, resolution: .beginning) == .displayed(update.id))
    _ = try await p.store.pin(id, enabled: true, permit: writer.permit())
    let rollback = try #require(try await writer.revisionChoices(in: p.store).first { $0.id == original })
    await p.welcome.checkLibrary()
    let check = p.welcome.library.offlineCheck
    await check.start(in: p.welcome.library)?.value
    let prior = try #require(check.results.first)
    try #require(prior.item?.revision == update.id && prior.item?.reuse == .offline)
    gate.armed.withLock { $0 = true }
    let activation = Task { try await writer.activate(rollback, in: p.store, resolution: .beginning) }
    try await gate.whilePaused(p) {
        #expect(check.phase == .outdated && check.results.isEmpty && prior.item == nil)
    }
    #expect(try await activation.value == .displayed(original))
    try await p.waitForList { p.welcome.library.pinnedLinks.first?.revision == original }
    await check.start(in: p.welcome.library)?.value
    let current = try #require(check.results.first?.item)
    #expect(current.revision == original)
    if case .offlineUntil = current.reuse {} else { Issue.record("Expected a time-limited default.") }
    #expect(p.server.requests.count == 2)
}

@Test(.readerFixture, arguments: [StorageCheckpoint.willCommitActivation, .committedActivation])
@MainActor
func linkedListFollowsARollbackWhenTheWriterLocksAtCommit(stop: StorageCheckpoint) async throws {
    let gate = LinkWriteGate()
    let p = try await ListProfile(
        .protected, policy: "max-age=120, must-revalidate",
        additionalReplies: [
            .init(200, headers: ["Cache-Control": "public"], body: ReferenceManual.pdf(.inserted))
        ],
        checkpoint: { if $0 == stop { gate.pause() } })
    defer { p.close() }
    let id = try await p.link(0)
    let writer = p.reader.session
    let original = try writer.perform(.inspect).revision
    _ = try await p.client.check(id, permit: writer.permit())
    let update = try #require(try await writer.revisionChoices(in: p.store).first)
    try #require(
        try await writer.activate(update, in: p.store, resolution: .beginning) == .displayed(update.id))
    _ = try await p.store.pin(id, enabled: true, permit: writer.permit())
    let rollback = try #require(try await writer.revisionChoices(in: p.store).first { $0.id == original })
    try await p.welcome.session.unlock()
    await p.welcome.checkLibrary()
    let list = p.welcome.library
    let entry = try #require(list.pinnedLinks.first)
    let row = LibraryDownload()
    await row.inspectVisible(.link(entry), in: list)
    try #require(row.item?.isPinned == true && row.item?.revision == update.id && row.item?.reuse == .offline)
    gate.armed.withLock { $0 = true }
    let activation = Task { try await writer.activate(rollback, in: p.store, resolution: .beginning) }
    try await gate.lockWriter(p)
    await #expect(throws: ReadingError.stale) { try await activation.value }
    let committed = stop == .committedActivation
    p.clock.withLock { $0.addTimeInterval(120) }
    let current = try await p.store.item(id, permit: p.welcome.session.permit())
    try #require(current.revision == (committed ? original : update.id))
    try #require(current.reuse == (committed ? .connectionRequired : .offline))
    #expect(list.contains(entry) == !committed)
    #expect((row.item == nil) == committed)
    #expect((row.preview == nil) == committed)
    if committed {
        try await p.waitForList { list.pinnedLinks.first?.revision == original }
        let fresh = try #require(list.pinnedLinks.first)
        await row.inspectVisible(.link(fresh), in: list)
        #expect(row.item?.pinRequested == true && row.item?.isPinned == false)
        #expect(row.item?.reuse == .connectionRequired && row.preview == nil)
    }
    #expect(p.server.requests.count == 2)
}

@Test(
    .readerFixture, arguments: [StorageCheckpoint.willCommitLinkSetting, .committedLinkSetting],
    [false, true])
@MainActor
func linkedListFollowsOnlyCommittedSettingsAfterTheWriterLocks(stop: StorageCheckpoint, unpin: Bool)
    async throws
{
    let gate = LinkWriteGate()
    let p = try await ListProfile(.protected, checkpoint: { if $0 == stop { gate.pause() } })
    defer { p.close() }
    let id = try await p.link(0)
    let writer = try p.reader.session.permit()
    _ = try await p.store.pin(id, enabled: true, permit: writer)
    try await p.store.setUpdates(.automatic, for: id, permit: writer)
    try await p.welcome.session.unlock()
    await p.welcome.checkLibrary()
    let list = p.welcome.library
    let entry = try #require(list.pinnedLinks.first)
    let row = LibraryDownload()
    await row.inspectVisible(.link(entry), in: list)
    let saved = try #require(row.item)
    try #require(saved.isPinned && saved.updates == .automatic)
    gate.armed.withLock { $0 = true }
    let writing = Task {
        if unpin {
            _ = try await p.store.pin(id, enabled: false, permit: writer, expecting: saved)
        } else {
            try await p.store.setUpdates(.manualOnly, for: id, permit: writer)
        }
    }
    try await gate.lockWriter(p)
    await #expect(throws: ReadingError.stale) { try await writing.value }
    let committed = stop == .committedLinkSetting
    let current = try await p.store.item(id, permit: p.welcome.session.permit())
    try #require(current.isPinned == !(committed && unpin))
    try #require(current.updates == (committed && !unpin ? .manualOnly : .automatic))
    #expect(list.contains(entry) == !committed)
    #expect((row.item == nil) == committed)
    if committed {
        try await p.waitForList {
            guard let fresh = list.linkedItems.first else { return false }
            return fresh.pinRequested == current.pinRequested && fresh.updates == current.updates
        }
        #expect(list.pinnedLinks.isEmpty == unpin)
    }
    #expect(p.server.requests.count == 1)
}

/// Install an already received synthetic response without creating a publisher or opening a reader.
@MainActor private struct DownloadProfile {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let date = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_744_170_000))
    let store: LibraryStore

    init(_ scope: Protection) {
        store = LibraryStore(root: root, scope: scope, now: { [date] in date.withLock { $0 } })
    }

    func pin(_ policy: String, using session: WindowSession) async throws {
        let grant = try session.permit()
        let source = try PublisherURL("https://manuals.example.com/current")
        let now = date.withLock { $0 }
        let response = Representation(
            effective: source, headers: ["Cache-Control": policy], requested: now, received: now)
        let transfer = try await store.startLink(
            source, response: response, permit: grant, updates: .manualOnly)
        try await store.append(ReferenceManual.pdf(.original), to: transfer.ticket)
        let id = try await store.finishLink(transfer).item.id
        _ = try await store.pin(id, enabled: true, permit: grant)
    }

    func library(for session: WindowSession) async -> WindowLibrary {
        let recovery = WindowRecovery(session: session, store: store)
        let list = WindowLibrary(session: session, store: store, recovery: recovery)
        await list.loadRecentFiles()
        return list
    }

    func wait(until ready: () -> Bool, at location: SourceLocation = #_sourceLocation) async throws {
        let end = ContinuousClock.now.advanced(by: .seconds(3))
        while !ready() {
            try #require(ContinuousClock.now < end, sourceLocation: location)
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}

@Test(.readerFixture) @MainActor
func privateLibraryWithholdsRowsAndBrowsingBeforeTheIdleAlarm() async throws {
    let profile = DownloadProfile(.protected)
    defer { try? FileManager.default.removeItem(at: profile.root) }
    let owner = ListOwner()
    let peer = WindowSession(scope: .protected, authenticator: owner)
    defer { peer.close() }
    try await peer.unlock()
    try await profile.pin("public", using: peer)
    let file = profile.root.appending(component: "Chart.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    let files = LocalFiles()
    try await peer.openFile(file, using: files)
    try await peer.rememberLocal(in: profile.store, using: files)
    let other = await profile.library(for: peer)

    let clock = FixtureWindowClock()
    let session = WindowSession(scope: .protected, authenticator: owner)
    let reader = ReaderWindow(session: session, store: profile.store)
    defer { reader.close() }
    let controller = WindowProtection(session: session, clock: clock, visible: { true }, cover: {})
    let protection = try #require(controller)
    await protection.unlock()?.value
    let grant = try session.permit()
    await reader.checkLibrary()
    reader.showLibrary()
    let panel = try #require(reader.libraryID)
    let list = reader.library
    let local = try #require(list.localItems.first)
    let link = try #require(list.pinnedLinks.first)
    try #require(reader.browse(.filter(.pinned), from: panel))
    try #require(reader.browse(.search("manuals"), from: panel))
    try #require(reader.browse(.sort(.title), from: panel))
    try #require(reader.browse(.select(link.id), from: panel))
    let rows = list.results

    // A view can still hold individual row values after the list disappears.
    func retainedDetailsAreHidden() -> Bool {
        let checked: Date? = link.lastChecked
        let schedule: UpdatePreference? = link.updates
        return checked == nil && schedule == nil && !link.pinRequested
            && RecentDocument.link(link).lastRead == .distantPast
            && RecentDocument.file(local).lastRead == .distantPast
    }

    // Hold a complete listing across expiry and reauthentication.
    try await list.loadRecentFiles {
        clock.advance(.seconds(299), deliver: false)
        try #require(list.count(.all) == 2 && list.count(.pinned) == 1 && list.recents.count == 2)
        try #require(list.contains(local) && list.contains(link) && list.selected(in: rows) == link.id)
        try #require(list.query == "manuals" && list.source == .pinned && list.order == .title)
        try #require(local.lastRead != .distantPast && link.lastRead != .distantPast)
        try #require(link.lastChecked == profile.date.withLock { $0 })
        try #require(link.updates == .manualOnly && link.pinRequested)

        // Read every surface before a command or the alarm can clear the window.
        clock.advance(.seconds(1), deliver: false)
        let hiddenFiles = list.localItems.isEmpty
        let hiddenLinks = list.linkedItems.isEmpty
        let hiddenRecents = list.recents.isEmpty
        let hiddenResults = list.results.isEmpty
        let hiddenPins = list.pinnedLinks.isEmpty
        let hiddenQuery = list.query.isEmpty
        let hiddenSource = list.source == .all
        let hiddenOrder = list.order == .lastRead
        let hiddenSelection = !list.hasSelection
        let noSelectedRow = list.selected(in: rows) == nil
        let hiddenCounts = LibrarySource.allCases.allSatisfy { list.count($0) == 0 }
        let rejectedFile = !list.contains(local)
        let rejectedLink = !list.contains(link)
        let hiddenDetails = retainedDetailsAreHidden()
        let expired = (try? grant.check()) == nil
        try #require(expired && protection.state == .unlocked)
        #expect(hiddenFiles)
        #expect(hiddenLinks)
        #expect(hiddenRecents)
        #expect(hiddenResults)
        #expect(hiddenPins)
        #expect(hiddenQuery)
        #expect(hiddenSource)
        #expect(hiddenOrder)
        #expect(hiddenSelection)
        #expect(noSelectedRow)
        #expect(hiddenCounts)
        #expect(rejectedFile)
        #expect(rejectedLink)
        #expect(hiddenDetails)
        #expect(other.count(.all) == 2 && other.pinnedLinks.count == 1)

        #expect(!reader.browse(.next, from: panel))
        let denied = (try? session.perform(.read)) == nil
        #expect(denied)
        try #require(protection.state == .locked())
        await protection.unlock()?.value
    }
    try #require(protection.state == .unlocked)
    #expect(list.isLoading && list.recents.isEmpty && list.count(.all) == nil)
    #expect(list.query.isEmpty && list.source == .all && list.order == .lastRead && !list.hasSelection)
    await reader.checkLibrary()
    reader.showLibrary()
    #expect(!reader.browse(.search("stale"), from: panel))
    #expect(list.query.isEmpty && list.results.count == 2 && list.count(.pinned) == 1)
    #expect(!list.contains(link) && !list.contains(local))
    #expect(retainedDetailsAreHidden())
    #expect(list.pinnedLinks.first?.updates == .manualOnly)
    #expect(list.localItems.first?.lastRead == profile.date.withLock { $0 })
}

@Test(.readerFixture) @MainActor
func privateLibraryCannotReviveBrowsingWhenItOutlivesTheReader() async throws {
    let profile = DownloadProfile(.protected)
    defer { try? FileManager.default.removeItem(at: profile.root) }
    let session = WindowSession(scope: .protected, authenticator: ListOwner())
    defer { session.close() }
    try await session.unlock()
    try await profile.pin("public", using: session)
    let list: WindowLibrary
    let manage: LibraryManagement
    weak var owner: ReaderWindow?
    do {
        let reader = ReaderWindow(session: session, store: profile.store)
        owner = reader
        await reader.checkLibrary()
        reader.showLibrary()
        let token = try #require(reader.libraryID)
        list = reader.library
        manage = reader.management
        let row = try #require(list.pinnedLinks.first)
        try #require(reader.browse(.search("manuals"), from: token))
        try #require(reader.browse(.select(row.id), from: token))
        try #require(reader.manageLink(row, from: token) != nil)
    }
    try #require(owner == nil && list.hasSelection && manage.entry != nil)
    session.lock()
    // A view that reads just the hidden count must observe the next listing.
    let updated = OSAllocatedUnfairLock(initialState: false)
    let count = withObservationTracking {
        list.count(.pinned)
    } onChange: {
        updated.withLock { $0 = true }
    }
    #expect(count == 0)
    try await session.unlock()
    let hiddenQuery = list.query.isEmpty
    let hiddenRows = list.recents.isEmpty
    #expect(hiddenQuery)
    #expect(hiddenRows)
    #expect(!list.hasSelection)
    #expect(manage.id == nil && manage.entry == nil)
    await list.loadRecentFiles()
    #expect(list.query.isEmpty && !list.hasSelection && list.pinnedLinks.count == 1)
    #expect(list.count(.pinned) == 1)
    #expect(updated.withLock { $0 })
}

// Each getter must be safe as the first read after expiry, even if a read triggers cleanup.
private enum DownloadRead: CaseIterable, Sendable {
    case status, visibleStatus, preview

    @MainActor func inspect(_ row: LibraryDownload, _ entry: RememberedLink, in list: WindowLibrary) async {
        if self == .status {
            await row.inspect(entry, in: list)
        } else {
            await row.inspectVisible(.link(entry), in: list)
        }
    }

    @MainActor func cachedValues(_ row: LibraryDownload) -> (LibraryItem?, Bool) {
        if self == .preview {
            let hasPreview = row.preview != nil
            return (row.item, hasPreview)
        }
        return (row.item, row.preview != nil)
    }
}

@Test(.readerFixture, arguments: DownloadRead.allCases) @MainActor
private func linkedListHidesCachedDownloadsBeforeTheIdleAlarm(_ read: DownloadRead) async throws {
    let profile = DownloadProfile(.protected)
    defer { try? FileManager.default.removeItem(at: profile.root) }
    let owner = ListOwner()
    let clock = FixtureWindowClock()
    let idle = WindowSession(scope: .protected, authenticator: owner)
    let active = WindowSession(scope: .protected, authenticator: owner)
    defer {
        idle.close()
        active.close()
    }
    let first = WindowProtection(session: idle, clock: clock, visible: { true }, cover: {})
    let second = WindowProtection(session: active, clock: clock, visible: { true }, cover: {})
    let sleeping = try #require(first)
    let awake = try #require(second)
    await sleeping.unlock()?.value
    await awake.unlock()?.value
    try await profile.pin("public", using: idle)
    let list = await profile.library(for: idle)
    let other = await profile.library(for: active)
    let entry = try #require(list.pinnedLinks.first)
    let peer = try #require(other.pinnedLinks.first)
    let row = LibraryDownload()
    let control = LibraryDownload()
    await read.inspect(row, entry, in: list)
    await control.inspectVisible(.link(peer), in: other)
    try await profile.wait { clock.count == 2 }
    clock.advance(.seconds(299), deliver: false)
    awake.recordActivity()
    try #require(row.item?.isPinned == true && row.item?.title != nil && row.item?.host != nil)
    let cover = row.preview
    try #require((cover?.image != nil) == (read != .status))
    try #require(control.item?.id == entry.id && control.preview?.image != nil)

    clock.advance(.seconds(1), deliver: false)
    try #require(sleeping.state == .unlocked && awake.state == .unlocked)
    let (cached, exposedPreview) = read.cachedValues(row)
    let exposedStatus = cached != nil
    let exposedTitle = cached?.title != nil
    let exposedHost = cached?.host != nil
    #expect(!exposedPreview)
    #expect(!exposedStatus)
    #expect(!exposedTitle)
    #expect(!exposedHost)
    #expect(cover?.image == nil && cover?.pageCount == nil)
    #expect(entry.title == nil && entry.host == nil && !row.failed)
    #expect(control.item?.isPinned == true && control.item?.title != nil && control.item?.host != nil)
    #expect(control.preview?.image != nil && control.preview?.pageCount == 4)

    clock.advance(.zero)
    try await profile.wait { sleeping.state == .locked() && clock.count == 1 }
    #expect(row.item == nil && row.preview == nil && !row.failed)
    #expect(awake.state == .unlocked && control.item?.isPinned == true && control.preview?.image != nil)
}

@Test(.readerFixture, arguments: DownloadRead.allCases, [Protection.ordinary, .protected]) @MainActor
private func linkedListWithdrawsExpiredDownloadsBeforeTheRowTimer(_ read: DownloadRead, scope: Protection)
    async throws
{
    try await checkDownloadTimer(read, scope: scope, mustRevalidate: true)
}

@Test(.readerFixture, arguments: DownloadRead.allCases) @MainActor
private func linkedListKeepsReusableStaleDownloadsOffline(_ read: DownloadRead) async throws {
    try await checkDownloadTimer(read, scope: .ordinary, mustRevalidate: false)
}

@MainActor private func checkDownloadTimer(_ read: DownloadRead, scope: Protection, mustRevalidate: Bool)
    async throws
{
    let profile = DownloadProfile(scope)
    defer { try? FileManager.default.removeItem(at: profile.root) }
    let session = WindowSession(scope: scope, authenticator: ListOwner())
    defer { session.close() }
    if scope == .protected { try await session.unlock() }
    try await profile.pin(mustRevalidate ? "max-age=120, must-revalidate" : "max-age=120", using: session)
    let list = await profile.library(for: session)
    let entry = try #require(list.pinnedLinks.first)
    let timer = FixtureWindowClock()
    let row = LibraryDownload { seconds in
        try await timer.sleep(until: timer.now.advanced(by: .seconds(seconds)))
    }
    await read.inspect(row, entry, in: list)
    try await profile.wait { timer.count == 1 }
    let deadline = profile.date.withLock { $0.addingTimeInterval(120) }
    profile.date.withLock { $0.addTimeInterval(119) }
    timer.advance(.seconds(119), deliver: false)
    let before = try #require(row.item)
    let cover = row.preview
    try #require(before.isFresh && before.isPinned && before.pinRequested)
    try #require(before.reuse == (mustRevalidate ? .offlineUntil(deadline) : .offline))
    try #require((cover?.image != nil) == (read != .status))

    // A wall clock correction can invalidate freshness before the monotonic timer fires.
    profile.date.withLock { $0.addTimeInterval(-120) }
    let (earlier, previousPreview) = read.cachedValues(row)
    if mustRevalidate {
        #expect(earlier?.canPin != true && !previousPreview)
    } else {
        #expect(earlier?.canPin == true && earlier?.isFresh == false)
    }
    profile.date.withLock { $0.addTimeInterval(120) }
    #expect(row.item?.isFresh == true && row.item?.inspection == before.inspection)

    profile.date.withLock { $0.addTimeInterval(1) }
    timer.advance(.seconds(1), deliver: false)
    let (cached, hasPreview) = read.cachedValues(row)
    if mustRevalidate {
        // The row may withhold status while it waits for the scheduled reinspection.
        if let cached {
            #expect(cached.reuse == .connectionRequired)
            #expect(cached.pinRequested && !cached.isPinned)
            #expect(!cached.canPin && !cached.isFresh)
        }
        #expect(!hasPreview)
        #expect(cover?.image == nil && cover?.pageCount == nil)
    } else {
        #expect(cached?.reuse == .offline && cached?.isPinned == true && cached?.pinRequested == true)
        #expect(cached?.isFresh == false && cached?.freshUntil == nil)
        #expect(hasPreview == (read != .status))
        #expect((cover?.image != nil) == (read != .status))
    }
    #expect(entry.pinRequested && !row.failed)

    timer.advance(.zero)
    try await profile.wait {
        guard let current = row.item else { return false }
        return timer.count == 0 && current.inspection != before.inspection
    }
    let refreshed = try #require(row.item)
    #expect(refreshed.id == entry.id && refreshed.revision == entry.revision && !row.failed)
    #expect(!refreshed.isFresh && refreshed.pinRequested && refreshed.isPinned == !mustRevalidate)
    #expect(refreshed.reuse == (mustRevalidate ? .connectionRequired : .offline))
    #expect(refreshed.canPin == !mustRevalidate)
    #expect((row.preview != nil) == (!mustRevalidate && read != .status))
    #expect((row.preview?.image != nil) == (!mustRevalidate && read != .status))
}

@Test(.readerFixture) @MainActor
func linkedListExpiresTheVisiblePinAndWithdrawsItsStatusOnLock() async throws {
    let p = try await ListProfile(.protected, policy: "max-age=120, must-revalidate")
    defer { p.close() }
    let id = try await p.link(0)
    _ = try await p.store.pin(id, enabled: true, permit: p.reader.session.permit())
    try await p.welcome.session.unlock()
    await p.welcome.checkLibrary()
    let list = p.welcome.library
    let row = try #require(list.pinnedLinks.first)
    let wake = AsyncStream<Void>.makeStream()
    defer { wake.continuation.finish() }
    let delay = OSAllocatedUnfairLock(initialState: TimeInterval.zero)
    let status = LibraryDownload { seconds in
        delay.withLock { $0 = seconds }
        for await _ in wake.stream { return }
    }
    await status.inspect(row, in: list)
    try #require(status.item?.isPinned == true)
    #expect(!status.failed)
    try await p.waitForList { delay.withLock { $0 == 120 } }
    p.clock.withLock { $0.addTimeInterval(120) }
    wake.continuation.yield()
    try await p.waitForList { status.item?.reuse == .connectionRequired }
    #expect(status.item?.pinRequested == true && status.item?.isPinned == false)
    #expect(p.server.requests.count == 1)
    p.welcome.session.lock()
    #expect(status.item == nil && !status.failed)
    await status.inspect(row, in: list)
    #expect(status.item == nil && !status.failed)
}

@Test(.readerFixture) @MainActor
func linkedListPreviewFollowsTheVisibleDefaultAndExpiresWithIt() async throws {
    let p = try await ListProfile(.protected, policy: "max-age=120, must-revalidate")
    defer { p.close() }
    let id = try await p.link(0)
    try await p.welcome.session.unlock()
    await p.welcome.checkLibrary()
    let list = p.welcome.library
    let entry = try #require(list.recents.first)
    let wake = AsyncStream<Void>.makeStream()
    defer { wake.continuation.finish() }
    let row = LibraryDownload { _ in
        for await _ in wake.stream { return }
    }
    await row.inspectVisible(entry, in: list)
    #expect(row.item?.id == id && row.preview?.pageCount == 4 && row.preview?.image != nil)
    p.clock.withLock { $0.addTimeInterval(120) }
    wake.continuation.yield()
    try await p.waitForList { row.item?.reuse == .connectionRequired }
    #expect(row.preview == nil && !row.failed)
    #expect(p.server.requests.count == 1)
}

@Test(.readerFixture) @MainActor
func linkedListWithdrawsTheInspectedRowBeforeAnAsynchronousReload() async throws {
    let p = try await ListProfile(.protected, count: 2)
    defer { p.close() }
    _ = try await p.link(0)
    _ = try await p.link(1)
    try await p.welcome.session.unlock()
    await p.welcome.checkLibrary()
    let list = p.welcome.library
    let first = try #require(list.linkedItems.first)
    let last = try #require(list.linkedItems.last)
    let affected = LibraryDownload()
    let unrelated = LibraryDownload()
    await affected.inspectVisible(.link(first), in: list)
    await unrelated.inspectVisible(.link(last), in: list)
    try #require(affected.preview?.image != nil && affected.item?.canPin == true)
    p.store.changes.changedLink(first.id, in: p.store)
    #expect(affected.preview == nil && affected.item == nil)
    #expect(unrelated.preview?.image != nil && unrelated.item?.canPin == true)
    #expect(!list.contains(first) && list.contains(last))
    try await p.waitForList { list.linkedItems.first?.inspection != first.inspection }
    let fresh = try #require(list.linkedItems.first)
    #expect(list.contains(last) && list.linkedItems.last?.inspection == unrelated.inspection)
    await affected.inspectVisible(.link(fresh), in: list)
    #expect(affected.preview?.image != nil && affected.item?.canPin == true)

    // A newer change may finish first, but it must still honor an explicit reload.
    try await list.loadRecentFiles {
        _ = try await p.store.pin(fresh.id, enabled: true, permit: p.reader.session.permit())
        try await p.waitForList { list.pinnedLinks.first?.id == fresh.id }
    }
    #expect(!list.contains(last))
    #expect(p.server.requests.count == 2)
}

@Test(.readerFixture) @MainActor
func linkedListRechecksAnExpiredRowWhenAnotherLinkChanges() async throws {
    let p = try await ListProfile(.ordinary, count: 2, policy: "max-age=120, must-revalidate")
    defer { p.close() }
    let first = try await p.link(0)
    let second = try await p.link(1)
    await p.welcome.checkLibrary()
    let list = p.welcome.library
    let original = try #require(list.linkedItems.last)
    try #require(original.id == first)
    let row = LibraryDownload()
    await row.inspectVisible(.link(original), in: list)
    try #require(row.item?.canPin == true && row.preview?.image != nil)
    p.clock.withLock { $0.addTimeInterval(60) }
    _ = try await p.store.pin(second, enabled: true, permit: p.reader.session.permit())
    try await p.waitForList { list.pinnedLinks.first?.id == second }
    let expired = try #require(list.linkedItems.last)
    #expect(!list.contains(original) && row.preview?.image == nil)
    await row.inspectVisible(.link(expired), in: list)
    #expect(row.item?.reuse == .connectionRequired && row.preview == nil)
    #expect(p.server.requests.count == 2)
}

@Test(.readerFixture) @MainActor
func linkedListRejectsQueuedArtworkAfterReuseRemovalAndLock() async throws {
    let p = try await ListProfile(.protected, count: 2)
    defer { p.close() }
    _ = try await p.link(0)
    _ = try await p.link(1)
    try await p.welcome.session.unlock()
    await p.welcome.checkLibrary()
    let list = p.welcome.library
    let first = try #require(list.linkedItems.first)
    let last = try #require(list.linkedItems.last)
    let row = LibraryDownload()
    await row.inspectVisible(.link(first), in: list)
    try #require(row.preview != nil)
    let gate = AsyncStream<Void>.makeStream()
    defer { gate.continuation.finish() }
    let blocker = list.schedulePreview(for: .link(first)) { for await _ in gate.stream { return } }
    let pending = Task { await row.inspectVisible(.link(last), in: list) }
    try await p.waitForList { row.inspection == last.inspection }
    #expect(row.preview == nil && row.item == nil)
    list.forgotLink(last.id)
    let cancelled = LibraryDownload()
    let other = Task { await cancelled.inspectVisible(.link(first), in: list) }
    try await p.waitForList { cancelled.inspection == first.inspection }
    cancelled.clearReading()
    gate.continuation.yield()
    await blocker.value
    await pending.value
    await other.value
    #expect(row.preview == nil && row.item == nil && !row.failed)
    #expect(cancelled.preview == nil && cancelled.item == nil && !cancelled.failed)
    let wait = AsyncStream<Void>.makeStream()
    defer { wait.continuation.finish() }
    let held = list.schedulePreview(for: .link(first)) { for await _ in wait.stream { return } }
    let stale = Task { await row.inspectVisible(.link(first), in: list) }
    try await p.waitForList { row.inspection == first.inspection }
    p.welcome.session.lock()
    wait.continuation.yield()
    await held.value
    await stale.value
    #expect(row.preview == nil && row.item == nil && !row.failed && row.inspection == nil)
    #expect(p.server.requests.count == 2)
}

/// Pause the cover worker only. The store and the main actor must remain
/// free to revoke access before the worker can return its result.
private final class PreviewGate: Sendable {
    private let drawn = DispatchSemaphore(value: 0)
    private let resume = DispatchGroup()
    private let cancelled = OSAllocatedUnfairLock(initialState: false)
    var workerWasCancelled: Bool { cancelled.withLock { $0 } }

    func observe(_ event: StorageCheckpoint) {
        guard event == .didDrawPreview else { return }
        drawn.signal()
        #expect(resume.wait(timeout: .now() + 10) == .success)
        cancelled.withLock { $0 = Task.isCancelled }
    }

    @MainActor func inspect(
        _ entry: RecentDocument, in list: WindowLibrary,
        whileHeld change: (LibraryDownload) async throws -> Void
    ) async throws -> LibraryDownload {
        let row = LibraryDownload()
        resume.enter()
        async let pending: Void = row.inspectVisible(entry, in: list)
        do {
            defer { resume.leave() }
            let reached = await withCheckedContinuation { result in
                DispatchQueue.global().async { [drawn] in
                    result.resume(returning: drawn.wait(timeout: .now() + 5) == .success)
                }
            }
            try #require(reached)
            try #require(row.inspection == entry.inspection && row.preview == nil && row.item == nil)
            try await change(row)
        }
        await pending
        return row
    }
}

@Test(.readerFixture, arguments: [false, true]) @MainActor
func linkedListReportsExpiredPinsWithoutWaitingForArtwork(sameWindow: Bool) async throws {
    let gate = PreviewGate()
    let reads = OSAllocatedUnfairLock(initialState: 0)
    let p = try await ListProfile(
        .ordinary, policy: "max-age=120, must-revalidate",
        additionalReplies: [
            .init(200, headers: ["Cache-Control": "public"], body: ReferenceManual.pdf(.original))
        ],
        checkpoint: { event in
            if event == .willReadPreview || event == .queuedPreview { reads.withLock { $0 += 1 } }
            gate.observe(event)
        })
    defer { p.close() }
    let limited = try await p.link(0)
    _ = try await p.store.pin(limited, enabled: true, permit: p.reader.session.permit())
    let eligible = try await p.link(1)
    await p.welcome.checkLibrary()
    await p.reader.checkLibrary()
    let listing = sameWindow ? p.welcome.library : p.reader.library
    let pin = try #require(listing.pinnedLinks.first)
    let active = try #require(p.welcome.library.otherLinks.first)
    try #require(pin.id == limited && active.id == eligible)
    let drawn = try await gate.inspect(.link(active), in: p.welcome.library) { _ in
        let prior = reads.withLock { $0 }
        p.clock.withLock { $0.addTimeInterval(120) }
        let paused = LibraryDownload()
        let inspect = Task { await paused.inspectVisible(.link(pin), in: listing) }
        defer { inspect.cancel() }
        try await p.waitForList { paused.item?.reuse == .connectionRequired }
        await inspect.value
        #expect(paused.item?.pinRequested == true && paused.item?.isPinned == false)
        #expect(paused.preview == nil && !paused.failed)
        #expect(reads.withLock { $0 } == prior)
    }
    #expect(drawn.preview?.image != nil && p.server.requests.count == 2)
}

@Test(.readerFixture) @MainActor
func linkedListRejectsInFlightPreviewAfterForget() async throws {
    let gate = PreviewGate()
    let p = try await ListProfile(.ordinary, checkpoint: gate.observe)
    defer { p.close() }
    _ = try await p.link(0)
    p.reader.close()
    await p.welcome.checkLibrary()
    let list = p.welcome.library
    let entry = try #require(list.linkedItems.first)
    let owner = p.welcome.session
    let removal = try await owner.reviewRemoval(.link, of: entry, in: p.store)
    let row = try await gate.inspect(.link(entry), in: list) { _ in
        try await owner.confirmRemoval(removal)
        #expect(list.linkedItems.isEmpty && !entry.lifetime.isCurrent)
    }
    #expect(row.preview == nil && row.item == nil && !row.failed)
    #expect(p.server.requests.count == 1)
}

@Test(.readerFixture) @MainActor
func linkedListRejectsInFlightPreviewAfterRevisionChange() async throws {
    let gate = PreviewGate()
    let p = try await ListProfile(
        .ordinary, additionalReplies: [.init(200, body: ReferenceManual.pdf(.inserted))],
        checkpoint: gate.observe)
    defer { p.close() }
    let id = try await p.link(0)
    let owner = p.reader.session
    _ = try await p.client.check(id, permit: owner.permit())
    let update = try #require(try await owner.revisionChoices(in: p.store).first)
    await p.welcome.checkLibrary()
    let list = p.welcome.library
    let entry = try #require(list.linkedItems.first)
    try #require(entry.hasUpdate && entry.revision != update.id)
    let row = try await gate.inspect(.link(entry), in: list) { _ in
        let result = try await owner.activate(update, in: p.store, resolution: .beginning)
        try #require(result == .displayed(update.id))
        #expect(!list.contains(entry))
    }
    #expect(row.preview == nil && row.item == nil && !row.failed)
    await p.welcome.checkLibrary()
    let current = try #require(list.linkedItems.first)
    try #require(current.revision == update.id && current.id == id)
    await row.inspectVisible(.link(current), in: list)
    #expect(row.item?.revision == update.id && row.preview?.pageCount == 5 && row.preview?.image != nil)
    #expect(p.server.requests.count == 2)
}

@Test(.readerFixture) @MainActor
func linkedListRejectsInFlightPreviewAcrossPrivateRelock() async throws {
    let gate = PreviewGate()
    let p = try await ListProfile(.protected, checkpoint: gate.observe)
    defer { p.close() }
    _ = try await p.link(0)
    let owner = p.welcome.session
    try await owner.unlock()
    await p.welcome.checkLibrary()
    let list = p.welcome.library
    let entry = try #require(list.linkedItems.first)
    let row = try await gate.inspect(.link(entry), in: list) { pending in
        owner.lock()
        #expect(pending.inspection == nil && pending.item == nil && pending.preview == nil)
        #expect(list.recents.isEmpty && entry.host == nil)
        try await owner.unlock()
        await p.welcome.checkLibrary()
    }
    #expect(gate.workerWasCancelled)
    #expect(row.inspection == nil && row.preview == nil && row.item == nil && !row.failed)
    let fresh = try #require(list.linkedItems.first)
    await row.inspectVisible(.link(fresh), in: list)
    #expect(row.preview?.image != nil && row.item?.id == entry.id && entry.host == nil)
    #expect(p.server.requests.count == 1)
}

@Test(.readerFixture) @MainActor
func linkedListRejectsInFlightPreviewWhenTheRowIsReused() async throws {
    let gate = PreviewGate()
    let p = try await ListProfile(.ordinary, count: 2, checkpoint: gate.observe)
    defer { p.close() }
    _ = try await p.link(0)
    _ = try await p.link(1)
    await p.welcome.checkLibrary()
    let list = p.welcome.library
    let entry = try #require(list.linkedItems.first)
    let other = try #require(list.linkedItems.last)
    try #require(entry.id != other.id)
    let row = try await gate.inspect(.link(entry), in: list) { pending in
        await pending.inspect(other, in: list)
        #expect(pending.item?.id == other.id && pending.preview == nil)
    }
    #expect(gate.workerWasCancelled)
    #expect(row.inspection == other.inspection && row.item?.id == other.id)
    #expect(row.preview == nil && !row.failed && p.server.requests.count == 2)
}

@Test(.readerFixture) @MainActor
func libraryRejectsInFlightPreviewAfterReopeningTheSameLocalRevision() async throws {
    let gate = PreviewGate()
    let p = try await ListProfile(.ordinary, checkpoint: gate.observe)
    defer { p.close() }
    let reader = p.reader
    try FileManager.default.createDirectory(at: p.root, withIntermediateDirectories: true)
    let file = p.root.appending(component: "Chart.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    await reader.openFile(file).value
    await reader.remember()?.value
    let entry = try #require(reader.library.localItems.first)
    let opening = try reader.session.localOpening().id
    let row = try await gate.inspect(.file(entry), in: reader.library) { _ in
        await reader.reopenLocal(entry.id).value
        try #require(try reader.session.localOpening().id != opening)
        try #require(reader.display.reading?.revision == entry.revision && reader.library.contains(entry))
    }
    #expect(row.preview == nil && !row.failed)
    await row.inspectVisible(.file(entry), in: reader.library)
    #expect(row.preview?.pageCount == 4 && row.preview?.image != nil && p.server.requests.isEmpty)
}

@Test(.readerFixture) @MainActor
func linkedListInvalidatesAReusedDownloadRowAndHandlesDiskErrors() async throws {
    let p = try await ListProfile(.ordinary)
    defer { p.close() }
    _ = try await p.link(0)
    let list = p.welcome.library
    await p.welcome.checkLibrary()
    let original = try #require(list.linkedItems.first)
    let status = LibraryDownload()
    await status.inspect(original, in: list)
    try #require(status.item?.canPin == true)
    await p.welcome.loadRecentFiles()
    let current = try #require(list.linkedItems.first)
    await status.inspect(original, in: list)
    #expect(status.item == nil && !status.failed)
    let root = p.root.appending(component: "Ordinary.noindex")
    let backup = p.root.appending(component: "backup")
    try FileManager.default.moveItem(at: root, to: backup)
    try Data([0]).write(to: root)
    await status.inspect(current, in: list)
    #expect(status.item == nil && status.failed)
    await status.inspectVisible(.link(current), in: list)
    #expect(status.item == nil && status.preview == nil && status.failed)
    try FileManager.default.removeItem(at: root)
    try FileManager.default.moveItem(at: backup, to: root)
    await status.inspect(current, in: list)
    #expect(status.item?.canPin == true && !status.failed)
    status.clearReading()
    #expect(status.item == nil && !status.failed)
    #expect(p.server.requests.count == 1)
}

private enum ManageStage: CaseIterable, Sendable {
    case reviewing, confirming, changed, removing
}

@Test(.readerFixture, arguments: ManageStage.allCases) @MainActor
private func privateLibraryWithholdsManagementBeforeTheIdleAlarm(_ stage: ManageStage) async throws {
    let profile = DownloadProfile(.protected)
    defer { try? FileManager.default.removeItem(at: profile.root) }
    let session = WindowSession(scope: .protected, authenticator: ListOwner())
    defer { session.close() }
    let clock = FixtureWindowClock()
    let controller = WindowProtection(session: session, clock: clock, visible: { true }, cover: {})
    let protection = try #require(controller)
    await protection.unlock()?.value
    try await profile.pin("public", using: session)
    let reader = ReaderWindow(session: session, store: profile.store)
    await reader.checkLibrary()
    reader.showLibrary()
    let panel = try #require(reader.libraryID)
    let entry = try #require(reader.library.pinnedLinks.first)
    let token = try #require(reader.manageLink(entry, from: panel))
    let manage = reader.management
    clock.advance(.seconds(299), deliver: false)
    try #require(manage.id == token && manage.entry?.pinRequested == true)
    try #require(manage.entry?.lastChecked != nil && manage.entry?.updates == .manualOnly)

    // Keep queued work on the main actor until after the synchronous checks.
    let review = try #require(manage.review(.download, from: token))
    var removal: Task<Void, Never>?
    if stage != .reviewing { await review.value }
    let question = manage.prompt?.id
    switch stage {
    case .reviewing: try #require(manage.isReviewing)
    case .confirming: try #require(question != nil && manage.prompt?.downloadCount == 1)
    case .changed:
        manage.changed(entry.id, removed: nil)
        try #require(manage.problem == .changed)
    case .removing:
        let id = try #require(question)
        removal = manage.confirm(id)
        try #require(removal != nil && manage.isRemoving)
    }

    clock.advance(.seconds(1), deliver: false)
    let hiddenEntry = manage.entry == nil
    let hiddenPanel = manage.id == nil
    let hiddenQuestion = manage.prompt == nil
    let hiddenProblem = manage.problem == nil
    let reviewing = manage.isReviewing
    let removing = manage.isRemoving
    try #require(!session.canPresentMetadata && protection.state == .unlocked)
    #expect(hiddenEntry)
    #expect(hiddenPanel)
    #expect(hiddenQuestion)
    #expect(hiddenProblem)
    #expect(!reviewing)
    #expect(!removing)

    if stage == .removing {
        // The queued command still has to run its authorization check.
        #expect(reader.hasPendingWrites)
        try #require(await reader.finishWrites())
        try #require(protection.state == .locked())
        #expect(!reader.hasPendingWrites)
    } else {
        #expect(!manage.back(token))
        if let question { #expect(!manage.cancel(question)) }
        protection.lock()
    }
    await protection.unlock()?.value
    await review.value
    await removal?.value
    await reader.checkLibrary()
    #expect(manage.id == nil && manage.entry == nil && manage.prompt == nil && manage.problem == nil)
    #expect(!manage.isReviewing && !manage.isRemoving)
    #expect(reader.library.pinnedLinks.first?.hasDownloads == true)
    #expect(!manage.back(token) && manage.review(.link, from: token) == nil)
    if let question { #expect(manage.confirm(question) == nil) }
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func linkManagementRequiresTheCurrentPanelRowChoiceAndGrant(scope: Protection) async throws {
    let p = try await ListProfile(scope)
    defer { p.close() }
    let id = try await p.link(0)
    if scope == .protected { try await p.welcome.session.unlock() }
    let reader = p.welcome
    let manage = reader.management
    await reader.checkLibrary()
    reader.showLibrary()
    let panel = try #require(reader.libraryID)
    let old = try #require(reader.library.linkedItems.first)
    await reader.loadRecentFiles()
    #expect(reader.manageLink(old, from: panel) == nil)
    let row = try #require(reader.library.linkedItems.first)
    #expect(reader.manageLink(row, from: UUID()) == nil)
    let token = try #require(reader.manageLink(row, from: panel))
    #expect(manage.entry?.id == id && manage.entry?.hasDownloads == true)
    #expect(!reader.dismissLibrary(panel))
    #expect(reader.openEntry(row, from: panel) == nil)
    #expect(manage.review(.download, from: UUID()) == nil)
    await manage.review(.download, from: token)?.value
    let cancelled = try #require(manage.prompt)
    #expect(cancelled.action == .download)
    #expect(manage.confirm(UUID()) == nil)
    #expect(!manage.back(UUID()))
    #expect(manage.cancel(cancelled.id))
    #expect(manage.confirm(cancelled.id) == nil)
    #expect(manage.back(token))
    #expect(manage.review(.link, from: token) == nil)
    let current = try #require(reader.manageLink(row, from: panel))
    await manage.review(.link, from: current)?.value
    let pending = try #require(manage.prompt)
    if scope == .protected {
        reader.session.lock()
        #expect(reader.libraryID == nil && pending.host == nil && pending.title == nil)
        #expect(manage.prompt == nil && manage.entry == nil && manage.id == nil)
        try await reader.session.unlock()
        #expect(manage.confirm(pending.id) == nil)
        await reader.checkLibrary()
        reader.showLibrary()
        #expect(reader.manageLink(row, from: panel) == nil)
        #expect(reader.library.linkedItems.count == 1)
    } else {
        _ = try await p.store.pin(id, enabled: true, permit: p.reader.session.permit())
        #expect(manage.prompt == nil && manage.problem == .changed)
        #expect(manage.confirm(pending.id) == nil)
        try await p.waitForList { manage.entry?.pinRequested == true }
    }
    #expect(p.server.requests.count == 1)
}

@Test(.readerFixture) @MainActor
func linkManagementKeepsOpenRevisionsAndConfirmsTheTwoIndependentActions() async throws {
    let p = try await ListProfile(.ordinary)
    defer { p.close() }
    let id = try await p.link(0)
    let reader = p.welcome
    let manage = reader.management
    await reader.checkLibrary()
    reader.showLibrary()
    let panel = try #require(reader.libraryID)
    let row = try #require(reader.library.linkedItems.first)
    let token = try #require(reader.manageLink(row, from: panel))
    await manage.review(.download, from: token)?.value
    let busy = try #require(manage.prompt)
    await manage.confirm(busy.id)?.value
    #expect(manage.problem == .inUse && manage.prompt == nil && !manage.isRemoving)
    #expect(manage.confirm(busy.id) == nil)
    #expect(p.reader.display.reading?.document == id)
    p.reader.close()
    await manage.review(.download, from: token)?.value
    let request = try #require(manage.prompt)
    let removal = try #require(manage.confirm(request.id))
    #expect(manage.isRemoving && reader.hasPendingWrites)
    #expect(manage.confirm(request.id) == nil)
    #expect(!manage.back(token) && !manage.cancel(request.id))
    #expect(await reader.finishWrites())
    await removal.value
    #expect(manage.id == nil && !reader.hasPendingWrites)
    let kept = try #require(reader.library.linkedItems.first)
    #expect(!kept.hasDownloads && kept.id == id)
    #expect(try await reader.library.inspect(kept).reuse == .connectionRequired)
    let forget = try #require(reader.manageLink(kept, from: panel))
    #expect(manage.review(.download, from: forget) == nil)
    await manage.review(.link, from: forget)?.value
    let link = try #require(manage.prompt)
    #expect(link.action == .link && link.downloadCount == 0)
    await manage.confirm(link.id)?.value
    #expect(manage.id == nil && reader.library.linkedItems.isEmpty)
    #expect(reader.library.recents.isEmpty && reader.dismissLibrary(panel))
    #expect(p.server.requests.count == 1)
}

@Test(.readerFixture) @MainActor
func linkManagementCancelsInspectionAndWithdrawsAConfirmationInOtherWindows() async throws {
    let p = try await ListProfile(.ordinary)
    defer { p.close() }
    _ = try await p.link(0)
    p.reader.close()
    let reader = p.welcome
    let manage = reader.management
    await reader.checkLibrary()
    reader.showLibrary()
    let panel = try #require(reader.libraryID)
    let row = try #require(reader.library.linkedItems.first)
    let first = try #require(reader.manageLink(row, from: panel))
    let work = try #require(manage.review(.download, from: first))
    #expect(manage.back(first))
    let second = try #require(reader.manageLink(row, from: panel))
    await work.value
    #expect(manage.id == second && manage.prompt == nil && !manage.isReviewing)
    await manage.review(.link, from: second)?.value
    let pending = try #require(manage.prompt)
    let peer = WindowSession(scope: .ordinary)
    defer { peer.close() }
    let target = try #require(try await p.store.linkedItems(permit: peer.permit()).first)
    try await peer.confirmRemoval(peer.reviewRemoval(.link, of: target, in: p.store))
    #expect(manage.id == nil && manage.entry == nil && manage.prompt == nil)
    #expect(manage.confirm(pending.id) == nil)
    #expect(reader.library.linkedItems.isEmpty)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func libraryStorageMeasuresOnDemandAndTracksAnotherWindowsLimitWithoutOpeningThePublisher(scope: Protection)
    async throws
{
    let p = try await ListProfile(scope)
    defer { p.close() }
    let id = try await p.link(0)
    if scope == .protected { try await p.welcome.session.unlock() }
    let first = p.welcome
    let next = p.reader
    await first.checkLibrary()
    #expect(first.storage.usage == nil)
    first.showLibrary()
    next.showLibrary()
    #expect(!first.storage.isChecking && first.storage.usage == nil)
    #expect(!next.storage.isChecking && next.storage.usage == nil)
    let panel = try #require(first.libraryID)
    let otherPanel = try #require(next.libraryID)
    #expect(first.manageStorage(from: UUID()) == nil)
    let ticket = try #require(first.manageStorage(from: panel))
    let peer = try #require(next.manageStorage(from: otherPanel))
    try await p.waitForList { first.storage.usage != nil && next.storage.usage != nil }
    let usage = try #require(first.storage.usage)
    #expect(usage.bytes == usage.bytes(for: id) && usage.count == 1 && usage.limit == .standard)
    #expect(!first.dismissLibrary(panel))
    let entry = try #require(first.library.linkedItems.first)
    #expect(first.manageLink(entry, from: panel) == nil)
    #expect(first.openEntry(entry, from: panel) == nil)
    let small = try #require(DownloadLimit.presets.first)
    #expect(first.storage.review(small, from: UUID()) == nil)
    #expect(first.storage.review(.standard, from: ticket) == nil)
    let discard = try #require(first.storage.review(small, from: ticket))
    #expect(!first.storage.cancel(UUID()) && first.storage.cancel(discard))
    #expect(first.storage.confirm(discard) == nil && first.storage.prompt == nil)
    let pending = try #require(first.storage.review(small, from: ticket))
    let second = try #require(next.storage.review(small, from: peer))
    let task = try #require(next.storage.confirm(second))
    #expect(!next.storage.back(peer) && next.hasPendingWrites)
    #expect(next.storage.confirm(second) == nil)
    #expect(await next.finishWrites())
    await task.value
    #expect(!next.hasPendingWrites && next.storage.usage?.limit == small)
    try await p.waitForList { first.storage.usage?.limit == small }
    #expect(first.storage.problem == .changed && first.storage.confirm(pending) == nil)
    #expect(first.storage.back(ticket) && first.dismissLibrary(panel))
    #expect(first.storage.usage == nil && first.storage.id == nil)
    #expect(p.server.requests.count == 1)
    if scope == .protected {
        let prompt = try #require(next.storage.review(.standard, from: peer))
        let previous = try #require(next.storage.usage)
        next.session.lock()
        #expect(next.storage.id == nil && next.storage.prompt == nil && next.storage.usage == nil)
        #expect(previous.bytes == nil && previous.limit == nil)
        try await next.session.unlock()
        #expect(next.storage.confirm(prompt) == nil)
    }
}

@Test(.readerFixture) @MainActor
func libraryStorageExplainsPressureAndRecoversFromUnreadableStorageWithoutLosingTheLimit() async throws {
    let p = try await ListProfile(.ordinary)
    defer { p.close() }
    let id = try await p.link(0)
    let reader = p.welcome
    reader.showLibrary()
    let panel = try #require(reader.libraryID)
    let ticket = try #require(reader.manageStorage(from: panel))
    try await p.waitForList { reader.storage.usage != nil }
    let tiny = try #require(DownloadLimit(bytes: 1))
    let confirm = try #require(reader.storage.review(tiny, from: ticket))
    #expect(reader.storage.prompt?.willReclaim == true)
    await reader.storage.confirm(confirm)?.value
    #expect(reader.storage.problem == .insufficient && reader.storage.usage?.limit == .standard)
    #expect(reader.storage.id == ticket && reader.storage.prompt == nil)
    #expect(try await p.store.item(id, permit: reader.session.permit()).reuse == .offline)
    let root = p.root.appending(component: "Ordinary.noindex")
    let backup = p.root.appending(component: "backup")
    try FileManager.default.moveItem(at: root, to: backup)
    try Data([0]).write(to: root)
    await reader.storage.retry(ticket)?.value
    #expect(reader.storage.problem == .unavailable && reader.storage.usage == nil)
    try FileManager.default.removeItem(at: root)
    try FileManager.default.moveItem(at: backup, to: root)
    await reader.storage.retry(ticket)?.value
    #expect(reader.storage.usage?.limit == .standard && reader.storage.problem == nil)
    #expect(reader.storage.back(ticket))
    #expect(reader.storage.retry(ticket) == nil && reader.storage.review(tiny, from: ticket) == nil)
    #expect(p.server.requests.count == 1)
}

@Test(.readerFixture) @MainActor
func privatePressureActionCannotCarryOverToTheSameFailureAfterFreshAuthentication() async throws {
    let p = try await ListProfile(.protected, count: 2)
    defer { p.close() }
    let reader = p.reader
    let tiny = try #require(DownloadLimit(bytes: 1))
    let previous = try await p.store.downloadUsage(permit: reader.session.permit())
    try await reader.session.setDownloadLimit(tiny, reviewing: previous)
    func attempt() async throws {
        let draft = try #require(reader.enterLink("https://manuals.example.com/current"))
        try draft.choose(.manualOnly)
        await reader.submitLink(draft)?.value
        #expect(reader.problem == .publisher(.downloadLimit))
    }
    try await attempt()
    let old = try #require(reader.openingStorageAction)
    reader.session.lock()
    old()
    #expect(reader.storage.id == nil && reader.storage.usage == nil)
    try await reader.session.unlock()
    try await attempt()
    old()
    #expect(reader.libraryID == nil)
    let current = try #require(reader.openingStorageAction)
    current()
    try await p.waitForList { reader.storage.usage?.limit == tiny }
    #expect(reader.storage.id != nil && p.server.requests.count == 2)
}

@Test(.readerFixture) @MainActor
func libraryReportsFailureWhenLocalRefreshSupersedesAColdListing() async throws {
    let p = try await ListProfile(.ordinary)
    defer { p.close() }
    let linked = try await p.link(0)
    let reader = ReaderWindow(session: WindowSession(scope: .ordinary), client: p.client)
    defer { reader.close() }
    let list = reader.library
    let files = await p.store.files
    let grant = try reader.session.permit()
    let fault = UUID()
    try await list.loadRecentFiles {
        try CatalogDatabase.transaction(files, .write, permit: grant) {
            try $0.put(Data([0]), id: fault, kind: .local)
        }
        await #expect(throws: StorageFailure.corrupt) { try await list.refreshFiles() }
    }
    #expect(!list.isLoading && list.filesUnavailable)
    #expect(list.count(.local) == nil && list.count(.all) == nil)
    #expect(list.results.map(\.id) == [linked])
    try CatalogDatabase.transaction(files, .write, permit: grant) { try $0.remove(fault, kind: .local) }
    try await list.refreshFiles()
    #expect(list.count(.all) == 1 && !list.filesUnavailable)
    #expect(p.server.requests.count == 1)
}

@Test(.readerFixture, arguments: [LibrarySource.all, .local, .linked]) @MainActor
func libraryWaitsForTheWinningColdListings(first: LibrarySource) async throws {
    let p = try await ListProfile(.protected)
    defer { p.close() }
    let linked = try await p.link(0)
    let file = p.root.appending(component: "Chart.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    await p.reader.openFile(file).value
    await p.reader.remember()?.value
    let local = try #require(p.reader.rememberedDocument)
    try await p.welcome.session.unlock()
    let list = p.welcome.library
    var pending: Task<Void, any Error>?
    var ready = false
    var release = false
    defer { release = true }
    try await list.loadRecentFiles {
        pending = Task {
            try await list.loadRecentFiles(preservingInspections: true) {
                ready = true
                try await p.waitForList { release }
            }
        }
        try await p.waitForList { ready }
        // A separate read can also take over either half of the newer listing.
        if first == .local { try await list.refreshFiles() }
        if first == .linked { await list.reloadLinks()?.value }
    }
    #expect(list.isLoading)
    #expect(list.results.isEmpty)
    for source in LibrarySource.allCases { #expect(list.count(source) == nil) }
    release = true
    try await pending?.value
    #expect(!list.isLoading && list.count(.all) == 2)
    #expect(list.localItems.map(\.id) == [local])
    #expect(list.linkedItems.map(\.id) == [linked])
    #expect(p.server.requests.count == 1)
}

@Test(.readerFixture, arguments: [false, true], [false, true]) @MainActor
func libraryKeepsFocusedMovesThatFinishDuringAListing(local: Bool, explicit: Bool) async throws {
    let p = try await ListProfile(.protected)
    defer { p.close() }
    _ = try await p.link(0)
    if local {
        p.clock.withLock { $0.addTimeInterval(60) }
        let file = p.root.appending(component: "Chart.pdf")
        try ReferenceManual.pdf(.original).write(to: file)
        await p.reader.openFile(file).value
        await p.reader.remember()?.value
    }
    p.reader.checkFocus { true }
    let leading = try #require(p.reader.display.reading?.document)
    try await p.welcome.session.unlock()
    await p.welcome.checkLibrary()
    let list = p.welcome.library
    let link = try #require(list.linkedItems.first)
    try #require(list.recents.first?.id == leading && list.recents.first?.position?.page != 3)
    p.clock.withLock { $0.addTimeInterval(60) }
    try await list.loadRecentFiles(preservingInspections: !explicit) {
        try await p.reader.display.go(to: 2)
        try #require(await p.reader.finishWrites())
        try await p.waitForList { list.recents.first?.position?.page == 3 }
    }
    #expect(list.recents.first?.id == leading && list.recents.first?.position?.page == 3)
    #expect(list.recents.first?.lastRead == p.clock.withLock { $0 })
    #expect(list.contains(link) == !explicit)
    #expect(p.server.requests.count == 1)
}

@Test(.readerFixture, arguments: [Protection.ordinary, .protected]) @MainActor
func navigationUpdatesMixedRecentsAcrossWindowsOnlyAfterIntentionalMovement(scope: Protection) async throws {
    let p = try await ListProfile(scope)
    defer { p.close() }
    let linked = p.reader
    let local = p.welcome
    if scope == .protected { try await local.session.unlock() }
    let first = try await p.link(1)
    p.clock.withLock { $0.addTimeInterval(60) }
    let file = p.root.appending(component: "Local.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    await local.openFile(file).value
    await linked.loadRecentFiles()
    let beforeRemember = try #require(linked.library.linkedItems.first)
    await local.remember()?.value
    let second = try #require(local.display.reading?.document)
    try await p.waitForList { linked.library.localItems.first?.id == second }
    #expect(linked.library.contains(beforeRemember))
    await linked.loadRecentFiles()
    #expect(!linked.library.contains(beforeRemember))
    await local.loadRecentFiles()
    #expect(local.library.recents.map(\.id) == [second, first])
    #expect(linked.library.recents.map(\.id) == [second, first])
    p.clock.withLock { $0.addTimeInterval(60) }
    linked.checkFocus { false }
    try await linked.display.go(to: 1)
    #expect(await linked.finishWrites())
    linked.checkFocus { true }
    try await linked.display.setMode(.original)
    #expect(await linked.finishWrites())
    #expect(local.library.recents.map(\.id) == [second, first])
    p.clock.withLock { $0.addTimeInterval(60) }
    try await linked.display.go(to: 2)
    #expect(await linked.finishWrites())
    let persisted = try #require(try await p.store.linkedItems(permit: local.session.permit()).first)
    #expect(persisted.lastRead == p.clock.withLock { $0 })
    try await p.waitForList {
        linked.library.recents.first?.id == first && local.library.recents.first?.id == first
    }
    let inspection = try #require(local.library.linkedItems.first?.inspection)
    try await linked.display.go(to: 3)
    #expect(await linked.finishWrites())
    #expect(local.library.linkedItems.first?.inspection == inspection)
    try await p.waitForList {
        local.library.linkedItems.first?.position?.page == 4
            && linked.library.linkedItems.first?.position?.page == 4
    }
    #expect(local.library.linkedItems.first?.inspection == inspection)
    p.clock.withLock { $0.addTimeInterval(60) }
    local.checkFocus { true }
    try await local.display.go(to: 1)
    #expect(await local.finishWrites())
    try await p.waitForList {
        local.library.recents.first?.id == second && linked.library.recents.first?.id == second
    }
    #expect(local.library.linkedItems.first?.inspection == inspection)
    p.clock.withLock { $0.addTimeInterval(60) }
    try await local.display.go(to: 2)
    #expect(await local.finishWrites())
    try await p.waitForList {
        linked.localItems.first?.position?.page == 3 && local.localItems.first?.position?.page == 3
            && linked.localItems.first?.lastRead == p.clock.withLock { $0 }
    }
    if scope == .protected {
        local.session.lock()
        p.clock.withLock { $0.addTimeInterval(60) }
        try await linked.display.go(to: 0)
        #expect(await linked.finishWrites())
        try await p.waitForList { linked.library.recents.first?.id == first }
        #expect(local.library.recents.isEmpty)
    }
    #expect(p.server.requests.count == 1)
}

@Test(.readerFixture) @MainActor
func recentMenuCombinesLinksAndFilesBeyondWelcomeAndReopensWithoutAnExtraRequest() async throws {
    let p = try await ListProfile(.ordinary, count: 4)
    defer { p.close() }
    let first = try await p.link(0)
    let reader = p.reader
    p.clock.withLock { $0.addTimeInterval(60) }
    let file = p.root.appending(component: "Unique.pdf")
    try ReferenceManual.pdf(.original).write(to: file)
    await reader.openFile(file).value
    await reader.remember()?.value
    let local = try #require(reader.display.reading?.document)
    let b = try await p.link(1)
    let c = try await p.link(2)
    let d = try await p.link(3)
    await reader.loadRecentFiles()
    #expect(reader.library.recents.map(\.id) == [d, c, b, local])
    #expect(reader.menuRecents.map(\.id) == [d, c, b, local, first])
    let previous = try #require(reader.menuRecents.last)
    await p.welcome.loadRecentFiles()
    #expect(p.welcome.openRecent(previous) == nil)
    reader.showLibrary()
    #expect(reader.openRecent(previous) == nil)
    let token = try #require(reader.libraryID)
    try #require(reader.dismissLibrary(token))
    await reader.loadRecentFiles()
    #expect(reader.openRecent(previous) == nil)
    let link = try #require(reader.menuRecents.first { $0.id == first })
    let open = try #require(reader.openRecent(link))
    await open.value
    #expect(reader.display.reading?.document == first && reader.problem == nil)
    let manual = try #require(reader.menuRecents.first { $0.id == local })
    try await #require(reader.openRecent(manual)).value
    #expect(reader.display.reading?.document == local && reader.problem == nil)
    #expect(p.server.requests.count == 4)
    reader.close()
    #expect(reader.menuRecents.isEmpty && reader.openRecent(link) == nil)
}

@Test(.readerFixture) @MainActor
func recentMenuRejectsAnAuthorizedPrivateRowEvenWhileTheReaderIsUnlocked() async throws {
    let p = try await ListProfile(.protected)
    defer { p.close() }
    _ = try await p.link(0)
    let reader = p.reader
    await reader.loadRecentFiles()
    let item = try #require(reader.library.recents.first)
    #expect(reader.menuRecents.isEmpty && reader.openRecent(item) == nil)
    reader.session.lock()
    #expect(reader.menuRecents.isEmpty && reader.openRecent(item) == nil)
}

@Test(.readerFixture) @MainActor
func librarySearchUsesOnlyAuthorizedNamesAndHostsAndStaysInItsWindow() async throws {
    let p = try await ListProfile(.protected, count: 2)
    defer { p.close() }
    let one = try await p.link(1)
    let two = try await p.link(2)
    let reader = p.welcome
    let list = reader.library
    try await reader.session.unlock()
    #expect(list.isLoading)
    let url = p.root.appending(component: "Årets café 10.pdf")
    try ReferenceManual.pdf(.original).write(to: url)
    p.clock.withLock { $0.addTimeInterval(60) }
    await p.reader.openFile(url).value
    await p.reader.remember()?.value
    let local = try #require(p.reader.rememberedDocument)
    _ = try await p.store.pin(one, enabled: true, permit: p.reader.session.permit())
    await reader.checkLibrary()
    #expect(!list.isLoading && list.results.map(\.id) == [local, two, one])
    #expect(list.count(.all) == 3 && list.count(.pinned) == 1)
    #expect(list.count(.local) == 1 && list.count(.linked) == 2)
    reader.showLibrary()
    let panel = try #require(reader.libraryID)
    #expect(!reader.browse(.search("stale"), from: UUID()))
    #expect(list.query.isEmpty && list.source == .all && list.order == .lastRead)
    reader.browse(.search("   ÅRETS Café   "), from: panel)
    #expect(list.results.map(\.id) == [local])
    reader.browse(.search("v=2"), from: panel)
    #expect(list.results.isEmpty)
    reader.browse(.search("manuals.EXAMPLE"), from: panel)
    #expect(list.results.map(\.id) == [two, one])
    reader.browse(.filter(.local), from: panel)
    #expect(list.results.isEmpty)
    reader.browse(.filter(.pinned), from: panel)
    #expect(list.results.map(\.id) == [one])
    reader.browse(.search("Field Guide"), from: panel)
    reader.browse(.filter(.linked), from: panel)
    reader.browse(.sort(.title), from: panel)
    #expect(list.results.map(\.id) == [two, one])
    #expect(reader.browse(.select(one), from: panel))
    #expect(!reader.browse(.select(local), from: panel))
    #expect(list.selected(in: list.results) == one)
    #expect(p.reader.library.query.isEmpty && p.reader.library.source == .all)
    #expect(reader.dismissLibrary(panel))
    reader.showLibrary()
    #expect(!reader.browse(.search("stale"), from: panel))
    #expect(list.query == "Field Guide" && list.source == .linked && list.order == .title)
    #expect(list.selected(in: list.results) == one)
    let last = try #require(reader.libraryID)
    reader.session.lock()
    #expect(list.query.isEmpty && list.source == .all && list.order == .lastRead)
    #expect(!list.hasSelection && list.results.isEmpty)
    try await reader.session.unlock()
    reader.showLibrary()
    #expect(!reader.browse(.search("stale"), from: last))
    #expect(list.query.isEmpty && p.server.requests.count == 2)
}

@Test(.readerFixture, arguments: [false, true]) @MainActor
func librarySelectionFollowsIdentityAndNearestSurvivingMatchAcrossPresentations(
    removeReturnedDocument: Bool
) async throws {
    let p = try await ListProfile(.ordinary)
    defer { p.close() }
    let reader = p.welcome
    let list = reader.library
    await reader.checkLibrary()
    #expect(!list.isLoading && list.results.isEmpty && list.count(.all) == 0)
    var ids = [UUID]()
    for name in ["Log 10", "Log 2", "Log 4", "Log 1"] {
        p.clock.withLock { $0.addTimeInterval(60) }
        let url = p.root.appending(component: name + ".pdf")
        try ReferenceManual.pdf(.original).write(to: url)
        await p.reader.openFile(url).value
        await p.reader.remember()?.value
        ids.append(try #require(p.reader.rememberedDocument))
    }
    await reader.checkLibrary()
    reader.showLibrary()
    let token = try #require(reader.libraryID)
    reader.browse(.search("log"), from: token)
    reader.browse(.filter(.local), from: token)
    reader.browse(.sort(.title), from: token)
    #expect(list.results.map(\.id) == [ids[3], ids[1], ids[2], ids[0]])
    #expect(!list.hasSelection)
    reader.browse(.next, from: token)
    reader.browse(.previous, from: token)
    #expect(list.selected(in: list.results) == ids[3])
    reader.browse(.next, from: token)
    #expect(list.selected(in: list.results) == ids[1])
    reader.browse(.sort(.lastRead), from: token)
    #expect(list.selected(in: list.results) == ids[1])
    let chosen = try #require(list.results.last { $0.id == ids[1] })
    try await #require(reader.openDocument(chosen, from: token)).value
    #expect(reader.libraryID == nil && reader.rememberedDocument == ids[1])
    reader.checkFocus { true }
    p.clock.withLock { $0.addTimeInterval(60) }
    try await reader.display.go(to: 2)
    #expect(await reader.finishWrites())
    try await p.waitForList { list.results.first?.id == ids[1] }
    reader.showLibrary()
    let fresh = try #require(reader.libraryID)
    #expect(list.selected(in: list.results) == ids[1])
    #expect(list.query == "log" && list.source == .local && list.order == .lastRead)
    #expect(reader.openDocument(chosen, from: token) == nil)
    if removeReturnedDocument {
        #expect(list.results.map(\.id) == [ids[1], ids[3], ids[2], ids[0]])
        try await p.reader.session.confirmRemoval(p.reader.session.reviewLocalRemoval(ids[1], in: p.store))
        try await p.waitForList { list.results.count == 3 }
        #expect(list.selected(in: list.results) == ids[3])
        #expect(reader.libraryID == fresh && p.server.requests.isEmpty)
        return
    }
    #expect(reader.browse(.select(ids[3]), from: fresh))
    #expect(reader.dismissLibrary(fresh))
    try await p.reader.session.confirmRemoval(p.reader.session.reviewLocalRemoval(ids[3], in: p.store))
    reader.showLibrary()
    try await p.waitForList { list.results.count == 3 }
    #expect(list.selected(in: list.results) == ids[2])
    for id in [ids[2], ids[1], ids[0]] {
        try await p.reader.session.confirmRemoval(p.reader.session.reviewLocalRemoval(id, in: p.store))
    }
    try await p.waitForList { list.results.isEmpty }
    #expect(list.hasSelection && list.selected(in: list.results) == nil)
    #expect(p.server.requests.isEmpty)
}
