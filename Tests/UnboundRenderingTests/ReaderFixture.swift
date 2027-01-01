import Foundation
import Testing
import UnboundFixtures

/// Bound unrelated multi-window and loopback fixtures per test process.
/// Windows, transfers and interrupts within each case still run concurrently.
struct ReaderFixture: TestTrait, TestScoping {
    @TaskLocal private static var isActive = false
    private static let readers = Readers()

    static func publisher(_ replies: [LocalPublisher.Reply]) async throws -> LocalPublisher {
        try #require(isActive, "Use .readerFixture for loopback tests")
        return try await LocalPublisher.start(replies)
    }

    func scopeProvider(for test: Test, testCase: Test.Case?) -> Self? {
        testCase == nil ? nil : self
    }

    func provideScope(
        for test: Test, testCase: Test.Case?, performing body: @Sendable () async throws -> Void
    ) async throws {
        let location = test.sourceLocation
        try await LocalPublisher.observingConflicts(file: location.fileName, line: location.line) {
            try await Self.readers.run(body)
        }
    }

    private actor Readers {
        private var available = min(8, ProcessInfo.processInfo.activeProcessorCount)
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
            try await ReaderFixture.$isActive.withValue(true) { try await body() }
        }
    }
}

extension Trait where Self == ReaderFixture {
    static var readerFixture: Self { Self() }
}
