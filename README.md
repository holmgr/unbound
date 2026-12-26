# Unbound

Unbound is a native Mac app for reading PDFs from local files and public HTTPS links. Open a file directly, adjust the text in Reader, or switch to Original to inspect a diagram on the page.

Use **File → Open URL…** to open a linked PDF. **Offline ready** means you can reopen the saved copy without a connection. Some publishers require you to reconnect. When a new revision arrives, you choose when to switch. Select **Later** to keep reading your current copy.

**Unreleased.** There is no Developer ID–signed or notarized build. Local archives use ad hoc signing for testing only.

## Build and test

The app targets macOS 14 or newer. To build and test on an Apple silicon Mac, install Xcode 27.3 (27C47) and run these checks from the repository root.

```sh
scripts/verify core
scripts/verify app
```

The first command builds and tests the Swift package. The second builds the Mac app, checks that it launches, and inspects a local Release archive.

## Project guide

- [PLAN.md](PLAN.md) describes the reading experience and planned milestones.
- [ARCHITECTURE.md](ARCHITECTURE.md) maps the app’s components and design decisions.
- [TESTING.md](TESTING.md) covers setup, focused tests and window checks on a logged-in Mac.
- [PROGRESS.md](PROGRESS.md) tracks milestone status and outstanding release checks.
- [docs/](docs/) contains design decisions, experiments and verification records.
- [AGENTS.md](AGENTS.md) explains how to work on an issue, verify changes and commit them.
