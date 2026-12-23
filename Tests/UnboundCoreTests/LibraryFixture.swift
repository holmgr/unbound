import Testing

/// Each temporary library can require many consecutive durable writes
/// on the same serial executor. Bound the number of unrelated profiles in
/// flight. Each case still runs all its readers, stores and requests together.
struct LibraryFixture: TestTrait, TestScoping {
    @TaskLocal static var isActive = false
    private static let profiles = Profiles()

    func scopeProvider(for test: Test, testCase: Test.Case?) -> Self? {
        testCase == nil ? nil : self
    }

    func provideScope(
        for test: Test, testCase: Test.Case?, performing body: @Sendable () async throws -> Void
    ) async throws {
        try await Self.profiles.run(body)
    }

    private actor Profiles {
        private var available = 12
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func run(_ body: @Sendable () async throws -> Void) async throws {
            if available == 0 {
                await withCheckedContinuation { waiting.append($0) }
            } else {
                available -= 1
            }
            defer {
                if waiting.isEmpty {
                    available += 1
                } else {
                    waiting.removeFirst().resume()
                }
            }
            try Task.checkCancellation()
            try await LibraryFixture.$isActive.withValue(true) { try await body() }
        }
    }
}

extension Trait where Self == LibraryFixture {
    static var libraryFixture: Self { Self() }
}
