import Testing

/// Bound unrelated multi-window and loopback fixtures per test process.
/// Windows, transfers and interrupts within each case still run concurrently.
struct ReaderFixture: TestTrait, TestScoping {
    private static let readers = Readers()

    func scopeProvider(for test: Test, testCase: Test.Case?) -> Self? {
        testCase == nil ? nil : self
    }

    func provideScope(
        for test: Test, testCase: Test.Case?, performing body: @Sendable () async throws -> Void
    ) async throws {
        try await Self.readers.run(body)
    }

    private actor Readers {
        private var available = 8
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
            try await body()
        }
    }
}

extension Trait where Self == ReaderFixture {
    static var readerFixture: Self { Self() }
}
