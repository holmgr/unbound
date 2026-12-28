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
