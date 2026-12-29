import Foundation
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering
import os

/// Synthetic vector, prose and image-only PDFs supplied for issue 42.
/// Only this test bundle carries them. Bookmark a disposable copy, never the resource.
enum LibrarySample: String {
    case almanac = "Harbor Almanac"
    case survey = "Headland Survey"
    case pier = "Pier Log"
    case east = "East"
    case west = "West"

    var data: Data {
        get throws {
            let file = try #require(
                Bundle.module.url(forResource: rawValue, withExtension: "pdf", subdirectory: "LibrarySamples")
            )
            return try Data(contentsOf: file)
        }
    }
}

/// Prepare the six documents without hosting a window. Only the test's own scenes need layout.
@MainActor struct LibraryCollection {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_798_015_320))
    let server: LocalPublisher
    let store: LibraryStore
    let client: LinkedLibrary

    init(additionalReplies: [LocalPublisher.Reply] = []) async throws {
        let fresh = ["Cache-Control": "max-age=2592000"]
        server = try await LocalPublisher.start(
            [
                .init(
                    200, headers: ["Cache-Control": "must-revalidate, max-age=60", "ETag": "\"lab\""],
                    body: ReferenceManual.pdf(.original)),
                .init(200, headers: fresh, body: try LibrarySample.east.data),
                .init(200, headers: fresh, body: try LibrarySample.west.data),
                .init(200, headers: fresh, body: try LibrarySample.almanac.data),
            ] + additionalReplies)
        store = LibraryStore(root: root, scope: .ordinary, now: { [clock] in clock.withLock { $0 } })
        client = LinkedLibrary(store: store, route: server.route)
        do {
            try await prepareCollection()
        } catch {
            close()
            throw error
        }
    }

    func close() {
        server.stop()
        try? FileManager.default.removeItem(at: root)
    }

    private func prepareCollection() async throws {
        let reader = ReaderWindow(session: WindowSession(scope: .ordinary), client: client)
        defer { reader.close() }
        func nextDay() { clock.withLock { $0.addTimeInterval(86_400) } }
        try await saveLinked("lab.example.com", page: 2, pinned: true, in: reader)
        nextDay()
        try await remember(.pier, page: 2, mode: .original, in: reader)
        nextDay()
        try await saveLinked("east.example.com", page: 3, pinned: false, in: reader)
        nextDay()
        try await saveLinked("west.example.com", page: 2, pinned: true, in: reader)
        nextDay()
        try await remember(.survey, page: 3, mode: .reader, in: reader)
        nextDay()
        try await saveLinked(
            "almanacs.example.com", page: 412, pinned: true,
            passage: "Count the ripples beneath the eastern pier.", in: reader)
    }

    private func saveLinked(
        _ host: String, page: Int, pinned: Bool, passage: String? = nil, in reader: ReaderWindow
    ) async throws {
        // FixtureRoute directs each host to this collection's loopback publisher.
        let draft = try #require(reader.enterLink("https://\(host)/book?private=0"))
        try draft.choose(.manualOnly)
        let task = try #require(reader.submitLink(draft))
        await task.value
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while reader.link.status != .ready && reader.link.status != .temporary {
            try await Task.sleep(for: .milliseconds(16))
            try #require(ContinuousClock.now < deadline)
        }
        #expect(await reader.finishWrites())
        reader.checkFocus { true }
        try await reader.display.go(to: page - 1, mode: .reader)
        if let passage {
            let hit = try #require(try await reader.session.find(passage))
            try #require(hit.position.page == page - 1)
            try await reader.display.visit(hit)
        }
        try #require(await reader.finishWrites())
        if pinned {
            let id = try #require(reader.display.reading?.document)
            let result = try await store.pin(id, enabled: true, permit: reader.session.permit())
            try #require(result.isPinned)
        }
    }

    private func remember(_ sample: LibrarySample, page: Int, mode: ReadingMode, in reader: ReaderWindow)
        async throws
    {
        let url = root.appending(component: sample.rawValue + ".pdf")
        try sample.data.write(to: url)
        await reader.openFile(url).value
        try await reader.display.go(to: page - 1, mode: mode)
        let task = try #require(reader.remember())
        await task.value
        try #require(reader.rememberedDocument != nil)
        try #require(await reader.finishWrites())
    }
}

@Test(.hostedScene) @MainActor
func libraryCollectionReopensTheSavedAlmanacPassageWithoutPublisherContact() async throws {
    let fixture = try await LibraryCollection()
    defer { fixture.close() }
    let scene = OrdinaryScene(dark: false, width: 880, height: 720, client: fixture.client)
    defer { scene.close() }
    let reader = scene.reader
    let library = reader.library
    try await scene.settle { library.linkedItems.count == 4 && library.localItems.count == 2 }
    let links = library.linkedItems
    #expect(
        links.compactMap(\.host) == [
            "almanacs.example.com", "west.example.com", "east.example.com", "lab.example.com",
        ])
    #expect(links.prefix(3).compactMap(\.title) == ["Harbor Almanac", "Station Manual", "Station Manual"])
    #expect(links.allSatisfy { $0.updates == .manualOnly })
    #expect(links.map { $0.position?.page } == [412, 2, 3, nil])
    #expect(library.pinnedLinks.map(\.id) == [links[0].id, links[1].id, links[3].id])
    let paused = try await library.inspect(links[3])
    #expect(!paused.isPinned && paused.reuse == .connectionRequired)
    #expect(library.localItems.map(\.name) == ["Headland Survey.pdf", "Pier Log.pdf"])
    #expect(library.localItems.map { $0.position?.page } == [3, 2])
    #expect(library.recents.map(\.id) == [links[0].id, library.localItems[0].id, links[1].id, links[2].id])
    #expect(fixture.server.requests.count == 4)
    let open = try #require(reader.openEntry(links[0]))
    await open.value
    let reading = try #require(reader.display.reading)
    #expect(reading.revision == links[0].revision && reading.summary.pageCount == 700)
    let passage = try #require(try await reader.session.find("Count the ripples beneath the eastern pier."))
    #expect(reading.anchor.page == 411 && reading.anchor == passage.position)
    #expect(fixture.server.requests.count == 4)
}
