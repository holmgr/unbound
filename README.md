# ![Unbound icon](Branding/Unbound.xcassets/AppIcon.appiconset/app-64.png) Unbound

Unbound is a native Mac PDF reader. Open a file or a public HTTPS link, adjust the text for comfortable reading, and pick up where you left off.

![Continue Reading shows the sample Harbor Almanac pinned offline, ready to resume on page 412, above three recent PDFs.](docs/continue-reading.png)

- **Read at your own pace.** Adjust type size and spacing in Reader. Switch to Original to check a diagram or see the page as printed.
- **Save your place.** Open a local PDF without importing it. Choose **Remember This PDF…** (⌘S) to keep it in Continue Reading and Library (⌥⌘L).
- **Read offline.** Use **File → Open URL…** (⇧⌘O) and pin a linked PDF. Check its offline status before disconnecting. If you see **Pin paused**, reconnect to the publisher first.
- **Choose when to switch revisions.** When an update arrives, choose **Later** to keep reading your current copy.

## Try the development build

**Unreleased.** There is no Developer ID–signed or notarized build for distribution. Use non-sensitive PDFs only while [device authentication and Keychain checks](docs/testing/storage.md#device-authentication) are pending.

Unbound targets macOS 14 or newer. On an Apple silicon Mac with Xcode 27.3 (27C47), open `Unbound.xcodeproj`, select the **Unbound** scheme and press ⌘R. This launches **Unbound Dev** with a separate development library.

To build and test without launching the app, run this from the repository root.

```sh
scripts/test
```

See [build profiles and personal installation](docs/testing/app.md#use-unbound-while-developing), [verification](TESTING.md) and [project status](PROGRESS.md).

## About the project

Viktor Holmgren develops Unbound independently and used OpenAI Codex to create the code and artwork.

Only collaborators can open issues and pull requests. Please [report security vulnerabilities privately](SECURITY.md).

## License

Unbound uses the [GNU General Public License, version 3 only](LICENSE) (`GPL-3.0-only`). This covers the code, artwork, documentation, tests and fixtures to the extent the project holds the rights.
