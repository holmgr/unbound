import Darwin

/// A self-sent SIGKILL can return to this thread briefly on macOS. Never
/// advance to the next storage operation or run deferred cleanup while the
/// kernel delivers it. The parent still requires termination by SIGKILL.
package func stopFixtureProcess() -> Never {
    guard kill(getpid(), SIGKILL) == 0 else { _exit(EXIT_FAILURE) }
    while true { _ = pause() }
}
