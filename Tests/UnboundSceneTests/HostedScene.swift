import Testing

/// Hosted AppKit scenes share one application, event loop and field editor.
/// Give each test case the application for its full lifetime, including
/// suspension points. A case may drive multiple windows concurrently.
struct HostedScene: TestTrait, TestScoping {
    @TaskLocal static var isActive = false
    private static let application = Application()

    func scopeProvider(for test: Test, testCase: Test.Case?) -> Self? {
        testCase == nil ? nil : self
    }

    func provideScope(
        for test: Test, testCase: Test.Case?, performing body: @Sendable () async throws -> Void
    ) async throws {
        try await Self.application.run(body)
    }

    private actor Application {
        private var busy = false
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func run(_ body: @Sendable () async throws -> Void) async throws {
            if busy {
                await withCheckedContinuation { waiting.append($0) }
            } else {
                busy = true
            }
            defer {
                if waiting.isEmpty {
                    busy = false
                } else {
                    waiting.removeFirst().resume()
                }
            }
            try Task.checkCancellation()
            try await HostedScene.$isActive.withValue(true) { try await body() }
        }
    }
}

extension Trait where Self == HostedScene {
    static var hostedScene: Self { Self() }
}
