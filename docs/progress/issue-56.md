# Issue 56 · Bookmark accessibility

## 29 December 2026 · M4 bookmarks from other versions

Mac14,9, arm64, macOS 27.3 (26C62), Xcode 27.3 (27C47). The bookmark panel and tests at `4a11fef` matched `d5630c8`. Used an ordinary temporary library, the loopback publisher and its fixed clock.

**Failed before the fix.** Save the same position in two revisions and open the list from a third. In Light and Dark the two visit labels, trash labels and removal targets were identical. The initial focused test reported six failures. Requiring the same bookmark number on all three surfaces added six failures before implementation.

**Passed at `7174cb3`.** The panel numbers bookmarks sharing a position on other versions. It knows only whether a bookmark belongs to the displayed version, so the numbers describe bookmarks without claiming a revision order. They stay with each bookmark until the panel closes. No PDF text, publisher or record identifier is needed in the label. The scene cancels from the second row, removes the first and checks the surviving actions and confirmation after the row moves.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter ordinarySceneBookmarksDistinguishOlderVersionsAtTheSamePosition --jobs 3
scripts/ui preview bookmarks
run=$(uuidgen | tr '[:upper:]' '[:lower:]')
UNBOUND_ORDINARY_PREVIEWS=1 UNBOUND_PREVIEW_RUN="$run" scripts/test-swift -Xswiftc -warnings-as-errors --filter ordinarySceneBookmarksDistinguishOlderVersionsAtTheSamePosition --jobs 3
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'BookmarkSceneTests|privateReaderBookmarks|WindowBookmarksTests|PersonalBookmarkTests|BookmarkVisitTests|ReaderBookmarkTests' --jobs 3
swift build -Xswiftc -warnings-as-errors --product unbound-driver --jobs 3
python3 Tests/Driver/contract.py .build/debug/unbound-driver DriverContract.test_discovery_and_locked_access
xcrun swift-format lint --strict App/BookmarksPanel.swift Tests/UnboundSceneTests/BookmarkSceneTests.swift
python3 scripts/check-markdown.py
git diff --cached --check
```

The focused case passed in both appearances. All 11 scene, six rendering and 16 core tests passed, including same-page removal and capture-free lock checks. Driver discovery and all 13 scenarios passed. Reviewed 10 ordinary previews in `.build/OrdinaryScene/be843dd0-d51c-479b-9735-54f037732824/` and four in `.build/OrdinaryScene/1ae5ded2-8a8d-40f7-a809-4e71d0dc9aac/`. At 480 × 420 the list and confirmation showed distinct numbers with legible dates and controls in both appearances. The standard set included Increase Contrast.

**Pending for [the integrated candidate](issue-63.md).** Run `scripts/test` at integration and request `ui: library` and `ui: accessibility`. Repeat the [bookmark walkthrough](../testing/app.md#personal-bookmarks) with physical keyboard input and live VoiceOver, including these two older bookmarks and lock during confirmation on a provisioned account. No desktop automation or private captures here.
