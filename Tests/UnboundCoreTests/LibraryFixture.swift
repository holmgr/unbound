import Testing
import UnboundFixtures

/// Each temporary library can require many consecutive durable writes
/// on the same serial executor. Bound the number of unrelated profiles in
/// flight. Each case still runs all its readers, stores and requests together.
struct LibraryFixture: TestTrait, TestScoping {
    @TaskLocal static var isActive = false
    private static let profiles = Profiles()
    let exclusive: Bool

    func scopeProvider(for test: Test, testCase: Test.Case?) -> Self? {
        testCase == nil ? nil : self
    }

    func provideScope(
        for test: Test, testCase: Test.Case?, performing body: @Sendable () async throws -> Void
    ) async throws {
        let location = test.sourceLocation
        try await LocalPublisher.observingConflicts(file: location.fileName, line: location.line) {
            try await Self.profiles.run(exclusive: exclusive, body)
        }
    }

    private actor Profiles {
        private static let capacity = 12
        private var available = capacity
        private var waiting: [(slots: Int, ready: CheckedContinuation<Void, Never>)] = []

        func run(exclusive: Bool, _ body: @Sendable () async throws -> Void) async throws {
            let slots = exclusive ? Self.capacity : 1
            if !waiting.isEmpty || available < slots {
                await withCheckedContinuation { waiting.append((slots, $0)) }
            } else {
                available -= slots
            }
            defer {
                available += slots
                while let next = waiting.first, available >= next.slots {
                    available -= next.slots
                    waiting.removeFirst().ready.resume()
                }
            }
            try Task.checkCancellation()
            try await LibraryFixture.$isActive.withValue(true) { try await body() }
        }
    }
}

extension Trait where Self == LibraryFixture {
    static var libraryFixture: Self { Self(exclusive: false) }
    static var isolatedLibraryFixture: Self { Self(exclusive: true) }
}
