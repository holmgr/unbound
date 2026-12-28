# Issue 44 · macOS design review

## 2026-12-28 · M4 review at `39e88f2`

[Issue #44](https://github.com/holmgr/unbound-pages/issues/44) records the findings and suggested order. Reviewed the app views, command handlers and Reader surfaces on macOS 27.3 (26C62), Xcode 27.3 (27C47). No implementation or gate changes.

### Ordinary offscreen checks

The initial sandboxed preview attempts stopped before tests ran. All five commands passed with Swift build cache access, producing 48 Light and Dark previews under `.build/OrdinaryScene/`. The additional filter passed 26 tests covering update, recovery, storage and removal states.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/ui preview reader
scripts/ui preview library
scripts/ui preview open-url
scripts/ui preview bookmarks
scripts/ui preview find
UNBOUND_ORDINARY_PREVIEWS=1 UNBOUND_PREVIEW_RUN="$(uuidgen)" scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinaryScene(LinkManagement|LibraryExplains|LibraryNames|LibraryStorage|DownloadPressure|LinkUpdate|PreviousVersions|SavedLink|SavedChange|Update|Online|OfflineRecovery|Removal|LibraryKeepsTheSavedCopy)'
```

### Temporary probes

In a disposable source export, `scripts/test-swift --filter auditFindDuringPrevious` failed all three preservation assertions with Find pending. Using the ordinary ReadingPair fixture in ReaderRevisionTests, accept the inserted revision, go to the first page, finish writes and start a search for a later passage. Call `showPreviousVersions()` before awaiting the search. The page and focus changed and the review token disappeared. Dismissing Find before presentation preserved all three.

A second probe started Find on the original fixture and called `pages.show()` before awaiting the match. The page changed while Contents remained presented. At 480 × 420 the ordinary window toolbar kept Open, Contents and Bookmarks visible in both modes while page and mode controls were hidden. Retested with an isolated store attached.

```sh
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift --filter 'auditFindDuringPrevious|auditWindowAndContents|readerPaletteOverridesSurviveReflowAndDimmingLeavesOriginalBytesAndPageIntact|ordinarySceneCollectionLayoutInBothDirectionsAndIncreasedContrast'
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift --filter 'auditWindowAndContents|auditFindDuringPrevious'
```

Both runs confirmed the observed behavior, including the unwanted navigation. The two audit functions existed only in the export. Next, add permanent failing regressions and cancel pending navigation when entering these panels, following Library and Bookmarks. Native keyboard delivery, VoiceOver, hardware authentication and private flows remain unverified. No private captures.

## 2026-12-28 · M4 implementation through `7907b81`

- `ec137ce` cancels Find when Contents or Previous Versions successfully opens. The new probe failed for both panels before the change. The ten focused checks then passed, including a new search after dismissal.
- `c8b16e4` keeps the controls below the toolbar in narrow windows and adds View → Reading Appearance. The 480 pt case first failed on hidden page controls. The native menu test passed. Offscreen toolbar images can show inactive selection or incomplete Original drawing, so these checks assert control geometry and mode, not live pixel fidelity.
- `83cce7e` groups bookmark confirmation actions and shares the safe default with file, link and private removal. Missing consequences and same-page identifiers failed first. Native Delete after cancellation and Tab → Space failed during iteration. Waiting for the replacement table to take focus and explicitly handling keyboard activation resolved both. The private checks used synthetic data without capture.
- `f16bea9` adds drop and paste guidance and opens the file sheet or URL form from an empty Library. Both missing controls failed first and passed in the native test in Light and Dark. Kept distinct file and link row buttons to preserve the direct keyboard paths to their different actions.
- `7907b81` adds a file picker beside retry, moves deferred local updates to the footer and points readers to Link Details. The first longer publisher message crowded the status, and giving status priority hid retry on deferred copies. The compact date fallback preserves verification time and leaves room for both actions. The native update test passed.

Focused commands, with the Xcode developer directory set as above, included

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'pendingFindCannotMove|readerPreviousVersions|contentsPanel|openingLibraryCancelsFind|ordinaryScenePreviousVersions|ordinarySceneFindNavigates'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneBookmarks|windowBookmark|personalBookmark|privateReaderBookmarksDisappear|privateGateCanCancelRemoval|privateLibraryManages|privateWindowsCancel|ordinarySceneRemoval|ordinarySceneLinkManagementSeparates'
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneExplainsOptIn|ordinarySceneLibraryRetriesStorage|ordinarySceneBookmarksRequireConsent|ordinarySceneCollectionLayoutInBothDirectionsAndIncreasedContrast'
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneUpdateKeeps|ordinarySceneRecoveryMoves|ordinarySceneSavedLinkDefers|ordinaryScenePublisherCheckAllows|ordinarySceneLinkManagementSeparates|ordinarySceneLibraryExplains'
scripts/verify ui LocalReadingTests/testReadingAppearanceFromTheViewMenu
scripts/verify ui BookmarkTests/testBookmarkRoundTripByKeyboard
scripts/verify ui LibraryTests/testEmptyLibraryExplainsHowToSaveInBothAppearances
scripts/verify ui LocalUpdateTests/testDeferAndAcceptAReplacementFromTheKeyboard
```

All four focused native runs passed on retry or first attempt. Ordinary results stay under `.build/WindowTests/Runs/`. Full validation and independent review pending. No release gate changes.

### Prompts and resize follow-up through `a013f37`

`405131e` keeps URL entry and saved decisions in the window, under its existing lock and accessibility cover. Always scrolling hid controls from the hosted accessibility navigation tree. Using a fallback for long prompts and keeping the URL editor and actions outside the scrolling options passed the 250 pt standalone form test. Shrinking the whole host below its fixed minimum had only cropped the window.

The first Library preview failed at `LibraryWindowTests.swift` on return. Splitting the assertions reproduced the page change from 3 to 6 while resizing the covered reader. `3ebb588` preserves the compact controls under the disabled cover and checks that they remain inaccessible. `a013f37` verifies the position and availability of Lock Now at minimum width before opening the bookmark confirmation and locking.

```sh
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneWelcomesBothFiles|emptyLinkPanel|ordinarySceneSavedLink|ordinarySceneSavedChange|ordinarySceneOfflineRecovery|readingControlsStayVisible|ordinarySceneLinkUpdate|ordinaryScenePublisherCheckAllows|ordinarySceneLibraryExplains|ordinarySceneRemoval|ordinarySceneLinkManagement|ordinarySceneUpdate|ordinarySceneRecoveryMoves|ordinarySceneLibraryNames|ordinarySceneBookmarksRequireConsent'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'linkEntryScrollsLongOptions|ordinarySceneWelcomesBothFiles|emptyLinkPanel'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'privateReaderBookmarksDisappear|privateLinkedLibraryClearsSaved|privateLinkManagementCovers|linkEntryErasesPrivateControls|privateGateCanCancelRemoval'
scripts/ui preview reader
scripts/ui preview library
scripts/ui preview open-url
scripts/ui preview bookmarks
scripts/ui preview find
```

All three filters passed (24, 3 and 5 tests). All five preview sets passed after the Library fix. Inspected 48 ordinary images in both appearances and compared long-title controls at 480, 880 and 1200 pt, including increased contrast with right-to-left layout. Private checks were capture-free. Live VoiceOver, Full Keyboard Access, hardware authentication and translated strings remain manual.

### Independent review and local verification · 2026-12-28 · M4

Reviewed the cumulative diff against `39e88f2`. The independent reviewer found no blocking defect at `78aa11c` and requested stronger evidence for compact controls and cancellation from a noninitial row. `e1c819d` exercises page, mode, Find and the appearance presentation request in a 480 pt host. `4d70e83` verifies that the second bookmark remains selected after Return and Escape. Independent re-review of both changes, including the final bookmark test blob, found no remaining actionable issues.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'compactControlsRouteInput|readingControlsStayVisible'
scripts/verify core
scripts/verify app
scripts/verify ui
scripts/verify ui BookmarkTests/testQuickAddsKeepReadingAndTheToolbarOpensTheList
scripts/verify ui LibraryTests/testLibraryCoversCurrentReadingAndReopensTheSavedPDF
git diff --check origin/main HEAD
python3 scripts/check-markdown.py
```

All passed locally. The final core run counted 756 Swift tests plus the driver and repository checks. The app lane passed the isolated launch, archive and exclusion checks on the final code. The unfiltered UI run on `405131e` passed 35 ordinary cases and four accessibility audits. After the covered-layout correction and review additions, both affected native cases passed again on the final code. The entire native suite was not repeated after those changes. Local logs are under `.build/44-*.log`. The manual checks above and GitHub verification are separate. No signed installation or distribution.
