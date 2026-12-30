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

## 29 December 2026 · M4 rehearsal and owner handoff

At `cb45159` on Mac14,9, macOS 27.3 (26C62), Xcode 27.3 (27C47). The [rehearsal](../testing/library-rehearsal.md) is a standalone Debug executable using the actual ordinary scene, isolated synthetic PDFs and loopback HTTP. It seeds exactly one bad record after both listings load. Restore Source repairs only that record. The real Try Again action must then reload the missing rows. This avoids corrupting an installed profile or introducing a fault switch in the reader.

- **Passed** at each integration step. `d85ed35`, `58e83e9`, `5458bc8`, `1c725fb` and `df84e5c` provide the isolated executable, entry restrictions, desktop lease for manual runs, accessible counts and the initial guide. No app, Swift package or driver target references the host.
- **Review and retest.** The independent reviewer found a route to the file picker when the final row disappeared and missing checks of the spoken positions after recovery. In the isolated worktree the removal control failed with `externalEntry` and the recovered row check initially timed out. `9f06e8e` and `6d7bf79` end out-of-scope flows and require the restored values. A second review found the Continue Reading link still depended on a model page and an accessible pin alone. In a disposable copy of the checker remove “Page 3 of 5” only from the `resume.link.0` value when both items are restored. This still passed at `6d7bf79`. The same mutation timed out at the restored-value check after `8e8bfe2`. The unchanged app values passed.
- **Appearance**. Requiring both effective appearances failed before the host set an override. `cb45159` sets only the offscreen window’s appearance. The eight trials passed for local-only and linked-only failures in Continue Reading and Library, in Light and Dark. Six isolation cases and two additional focused scene tests passed. Each recovery used exactly one setup GET. The standalone command does not acquire the desktop lease for these checks.
- **Pending**. No live VoiceOver or keyboard observations, real-window focus, installed recovery or signed private removal result. [Owner trial register](issue-22.md) and [focus, removal and private checks](../testing/library-rehearsal.md#check-focus-after-retry) prepared at `7912115`. Use both appearances and record assisted trials separately. The rehearsal cannot clear the signed release gate.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/rehearse-library --check
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibrarySeparatesPartialListingsFromNoSearchResultsAndRetries|ordinarySceneLibraryKeyboardRetriesPartialListingsAndRefocusesResults'
xcrun swift-format lint --strict Tests/Rehearsal/Library/*.swift
python3 scripts/check-markdown.py
python3 Tests/Checks/markdown.py
git diff --cached --check
```

Local sanitized logs under ignored `.build/M4/` include `host-e0d968c.log`, `rehearse-accessible-page.log`, `rehearsal-appearance-red.log`, `rehearsal-appearance-green.log` and `host-scenes.log`.

## 30 December 2026 · VoiceOver scope at the integration checkpoint

The personal bookmark trials above are retired by the owner’s scope decision at `00f10c9`. On `a508edc` use the [updated rehearsal](../testing/library-rehearsal.md) for Library failure, automatic position recovery, focus after cancellation, removal and private lock. The [four native resume tests](issue-5.md#30-december-2026--automation-reached-the-native-resume-cases) on the earlier revision did not assess speech. Keep manual VoiceOver checks pending.
