# Unbound

Unbound is a native Mac app for reading PDFs from local files and public HTTPS links. Open a file directly, adjust the text in Reader, or switch to Original to inspect a diagram on the page.

Use **File → Open URL…** to open a linked PDF. **Offline ready** means you can reopen the saved copy without a connection. Some publishers require you to reconnect. When a new revision arrives, you choose when to switch. Select **Later** to keep reading your current copy.

Choose **Remember This PDF…** (⌘S) to keep a local file in **Continue Reading** and **Library**. You can read a file without remembering it. **Resume** returns to the saved copy. If you see **Pin paused**, reconnect to the named publisher before relying on that copy offline.

Press **⌥⌘L** to open Library. Search by title, filename or publisher, then use the arrow keys and Return to open a result. Press **⌥⌘L** again while reading to return to the same search in that window. Escape takes you back to reading.

**Unreleased.** There is no Developer ID–signed or notarized build. The default verification archive uses ad hoc signing for testing only.

## Build and test

The app targets macOS 14 or newer. To build and test on an Apple silicon Mac, install Xcode 27.3 (27C47) and run the standard suite from the repository root.

```sh
scripts/test
```

This builds the Debug app and runs isolated Swift and driver checks without launching Unbound or taking the desktop. PRs run the same command. See [verification](TESTING.md#ci-lanes) for native UI labels, the temporary hosted gates and the complete `scripts/verify nightly` run on an available desktop.

## Use Unbound while developing

Keep the installed **Unbound** for reading. In Xcode, use the shared **Unbound** scheme on a feature branch or another worktree. Run (⌘R) and Profile (⌘I) both use **Unbound Dev**. Its Dock badge says DEV. Quit an existing development copy before switching worktrees or profiling. The installed reader can stay open.

| Action | Configuration | Bundle ID | Library |
| --- | --- | --- | --- |
| Run | Debug | `com.holmgr.Unbound.Development` | Development |
| Profile | DevRelease | `com.holmgr.Unbound.Development` | Same development library, optimized build |
| Test | UITest | `com.holmgr.Unbound.UIFixture` | Disposable test library |
| Archive | Release | `com.holmgr.Unbound` | Personal when launched |

### Prepare a personal copy

From the repository root on clean `main`, fetch and fast-forward to the latest revision. Run both checks and stop if either fails. Choose one signing mode.

```sh
git fetch origin main
git merge --ff-only origin/main
scripts/verify core
scripts/verify app
scripts/build-personal --sign "your local Apple signing identity"
```

For a temporary local evaluation without a certificate, replace the last command with `scripts/build-personal --ad-hoc`. Keep the same signing identity across personal upgrades. [macOS uses the signature to associate an app with its container](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox). Ad hoc builds can prompt for container access after a rebuild. The helper does not provision private windows. Leave sensitive documents out until the [authentication and Keychain checks](docs/testing/storage.md#device-authentication) pass.

The helper requires HEAD to match the locally fetched `origin/main`. It builds tracked sources and checks the Release archive, signing mode and build number. The signed option requires a team identifier. Each run prints the commit, build number and a fresh path under `.build/Personal/`. In Finder use Go → Go to Folder (⇧⌘G) and paste the printed folder path, then copy **Unbound.app** into Applications. Launch that copy. Never launch an archive directly. Any Release build can access the personal library, even from a feature branch.

To update, quit the installed reader, confirm you have a current backup of your Mac and retain the previous archive outside the build folder. Repeat the steps above and replace the installed app in Finder. An older app may be unable to open a migrated library. The helper never installs an app, changes your default PDF viewer or copies reading data.

## Project guide

- [PLAN.md](PLAN.md) describes the reading experience and planned milestones.
- [ARCHITECTURE.md](ARCHITECTURE.md) maps the app’s components and design decisions.
- [TESTING.md](TESTING.md) covers setup, focused tests and window checks on a logged-in Mac.
- [PROGRESS.md](PROGRESS.md) tracks milestone status and outstanding release checks.
- [docs/](docs/) contains design decisions, experiments and verification records.
- [AGENTS.md](AGENTS.md) explains how to work on an issue, verify changes and commit them.

## License

Unbound uses the [GNU General Public License, version 3 only](LICENSE) (`GPL-3.0-only`). This covers the code, artwork, documentation, tests and fixtures to the extent the project holds the rights.
