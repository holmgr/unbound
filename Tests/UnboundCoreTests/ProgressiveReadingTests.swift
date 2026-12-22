import Foundation
import Testing
import UnboundCore
import UnboundFixtures

@Test @MainActor
func firstProgressiveFrameUsesTheVisiblePageAndNeighborWorkCannotMoveIt() async throws {
    let owner = WindowSession(scope: .ordinary)
    defer { owner.close() }
    let initial = try await owner.open(
        OpenPDF(
            data: ScaleManual.text(),
            position: SourcePosition(page: 141, offset: 0)))
    var frames: [ReadingSlice] = []
    try await owner.progressiveReading(for: initial.revision) { frame in
        let live = try owner.perform(.read)
        #expect(live.anchor == initial.anchor)
        let flow = try owner.read(frame)
        #expect(flow.items.first?.page == frame.pages.lowerBound)
        #expect(flow.items.last?.page == frame.pages.upperBound - 1)
        #expect(flow.items.contains { $0.block?.text == "Station 142" })
        frames.append(frame)
    }
    #expect(frames.map(\.pages) == [141..<142, 140..<143, 138..<145])
    let previous = try #require(frames.last)
    try await owner.showPage(144)
    frames.removeAll()
    try await owner.progressiveReading(for: initial.revision, keeping: previous) { frames.append($0) }
    #expect(frames.map(\.pages) == [141..<148])
    try await owner.showPage(299)
    frames.removeAll()
    try await owner.progressiveReading(for: initial.revision, keeping: previous) { frames.append($0) }
    #expect(frames.map(\.pages) == [299..<300, 298..<300, 296..<300])
}

@Test @MainActor
func progressionStopsOnReplacementNavigationLockOrCancellation() async throws {
    let owner = WindowSession(scope: .protected, authenticator: StorageOwner())
    defer { owner.close() }
    let request = OpenPDF(data: ReferenceManual.pdf(.original))
    try await owner.unlock()
    try await owner.open(request)
    var pages: [Range<Int>] = []
    await #expect(throws: ReadingError.stale) {
        try await owner.progressiveReading(for: request.revision) { frame in
            pages.append(frame.pages)
            try await owner.open(request)
        }
    }
    #expect(pages == [0..<1])
    pages.removeAll()
    await #expect(throws: ReadingError.stale) {
        try await owner.progressiveReading(for: request.revision) { frame in
            pages.append(frame.pages)
            try await owner.showPage(2)
        }
    }
    #expect(pages == [0..<1])
    pages.removeAll()
    let child = Task { @MainActor in
        try await owner.progressiveReading(for: request.revision) { frame in
            pages.append(frame.pages)
            withUnsafeCurrentTask { $0?.cancel() }
        }
    }
    await #expect(throws: CancellationError.self) { try await child.value }
    #expect(pages == [2..<3])
    pages.removeAll()
    await #expect(throws: ReadingError.locked) {
        try await owner.progressiveReading(for: request.revision) { frame in
            pages.append(frame.pages)
            owner.lock()
        }
    }
    #expect(pages == [2..<3])
    await #expect(throws: ReadingError.locked) {
        try await owner.progressiveReading(for: request.revision) { _ in Issue.record("Published after lock")
        }
    }
}
