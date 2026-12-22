import CryptoKit
import Testing
import UnboundCore

@MainActor
private final class Prompt: SessionAuthenticating {
    var duringPrompt: () -> Void = {}
    var cancelled = false
    var denied = false

    func authenticate() async throws -> SymmetricKey {
        duringPrompt()
        if cancelled { throw CancellationError() }
        if denied { throw ReadingError.authenticationFailed }
        return SymmetricKey(size: .bits256)
    }

    func cancel() {}
}

@MainActor
@Test func failureAndCancellationLeaveNoAuthorityAndAllowRetry() async throws {
    let absent = WindowSession(scope: .protected)
    await #expect(throws: ReadingError.authenticationFailed) { try await absent.unlock() }
    let prompt = Prompt()
    let window = WindowSession(scope: .protected, authenticator: prompt)
    prompt.cancelled = true
    await #expect(throws: ReadingError.cancelled) { try await window.unlock() }
    #expect(throws: ReadingError.locked) { try window.permit() }
    prompt.cancelled = false
    prompt.denied = true
    await #expect(throws: ReadingError.authenticationFailed) { try await window.unlock() }
    #expect(throws: ReadingError.locked) { try window.perform(.inspect) }
    prompt.denied = false
    try await window.unlock()
    #expect(throws: ReadingError.empty) { try window.perform(.inspect) }
}

@MainActor
@Test func lateAuthenticationCannotSurviveRevocation() async throws {
    for close in [true, false] {
        let prompt = Prompt()
        let window = WindowSession(scope: .protected, authenticator: prompt)
        prompt.duringPrompt = { [weak window] in
            if close { window?.close() } else { window?.lock() }
        }
        await #expect(throws: ReadingError.stale) { try await window.unlock() }
        #expect(window.isLocked)
        #expect(throws: close ? ReadingError.closed : ReadingError.locked) { try window.permit() }
    }
}

@MainActor
@Test func permitsAreWindowSpecificAndNeverRevive() async throws {
    let a = WindowSession(scope: .protected, authenticator: Prompt())
    let b = WindowSession(scope: .protected, authenticator: Prompt())
    let ordinary = WindowSession(scope: .ordinary)
    try await a.unlock()
    let old = try a.permit()
    #expect(b.isLocked)
    try await b.unlock()
    let other = try b.permit()
    #expect(throws: ReadingError.stale) { try b.validate(old) }
    #expect(throws: ReadingError.stale) { try ordinary.validate(old) }
    a.lock()
    #expect(throws: ReadingError.stale) { try old.check() }
    #expect(throws: ReadingError.locked) { try a.validate(old) }
    try b.validate(other)
    try ordinary.permit().check()
    try await a.unlock()
    #expect(throws: ReadingError.stale) { try a.validate(old) }
    try a.permit().check()
    b.close()
    #expect(throws: ReadingError.stale) { try other.check() }
}
