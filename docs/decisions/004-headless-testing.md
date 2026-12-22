# 004 · Headless testing

**Accepted.** Make the app operable through its application layer from day one. Share typed commands, authorization checks and observable state between SwiftUI and a separate development-only Swift executable. Keep AppKit, window lifecycle, rendering and authentication prompts behind adapters. Use the real extraction, refresh and persistence paths. Inject a fixture clock, controlled transport, isolated store and scripted authentication only in tests.

Proposed clean-checkout interface for M0, to be implemented and documented with the first slice

```sh
swift run unbound-driver list --json
swift run unbound-driver run reader-smoke --json
swift run unbound-driver run private-lock --json
swift test
```

- Accept versioned JSON scenario files with ordered commands, state assertions, event waits and bounded timeouts. Provide discovery, schema help and stable command identifiers. Return structured JSON on stdout with schema version, outcome, step, error code and safe state. Use stderr for redacted diagnostics and nonzero exit codes on failures. Reject unknown commands and incompatible schema versions.
- Run in a fresh temporary profile per invocation, with fixture IDs and a loopback test server only. Persist across simulated restarts within a scenario. Support parallel runs, deterministic seeds, virtual time and cleanup. Never attach to a live user session or expose a remote control port.
- Add scenarios incrementally. First open a fixture, switch theme, change type size and verify the anchor. Then lock, assert denied access, cancel authentication and resume with the fixture identity. For linked PDFs, simulate 304, outage, restart, changed bytes, deferral, acceptance and interrupted refresh. Verify command results and observable state, without sleeps or pixel coordinates.
- On failure, return a replay command, scenario ID, seed and sanitized event trace. Test the driver contract itself, including malformed input, deterministic replay, timeout, isolation and redaction. Keep fixture authorization and the executable out of release products.
- Use separate macOS UI runners for actual layout, keyboard focus, menus, visual transitions, accessibility and system prompts. A passing headless scenario cannot establish those properties.

## Real restart contract

One scenario owns one disposable profile. A parent harness creates that profile and can launch successive child processes against it within the same scenario. Terminate the first process after staging and separately after pointer commit. Launch a new process with transport disabled and verify recovered bytes, displayed state, offline label and anchor. Then test a real signed app restart. In-memory reset remains useful for fast tests.

Separate transport routing in tests from the production policy for public destinations. Use a test-only adapter for loopback HTTPS and never alter production trust evaluation. The standalone driver cannot open arbitrary local paths or control a running app. Keep schema, commands and examples under version control. Test the same reducer and persistence code that the app ships.
