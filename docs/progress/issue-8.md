# M4 · Add, find and remove personal bookmarks

26 December 2026 · [Issue 8](https://github.com/holmgr/unbound-pages/issues/8). Started at `028cf76` with [issue 7](issue-7.md) in place.

## Decisions and regression evidence

- `8972bd7` shares the hosted test helper that locates a native list only while its panel is visible. `8700a85` covers the reading surface inside the same window and presents consent, progress, the list, confirmation, passage choices and recovery. Rows give page, position, version and date. The panel never asks for excerpts. Missing and ambiguous passages require an explicit choice and preserve the original bookmark.
- The first hosted runs could not find consent, recovery or a private row. A separate failure reproduced a blocked open that stayed stuck after Discard. Both Retry and Discard now continue the requested open. Only Retry attempts to save the pending change again. The lock test checks immediate shielding, revoked entry access and the absence of all bookmark identifiers from the window accessibility tree without capturing the private window.
- `94c9959` adds Go → Add Bookmark (⌘D), Go → Show Bookmarks (⇧⌘B) and a toolbar button. Quick saves announce success briefly without changing the viewport. The hosted test failed before that feedback existed.
- Independent review found that Find could move the page under the consent prompt. Both commands reproduced the wrong saved position. `92842d5` dismisses Find when entering the panel. The regression checks the saved anchor and restored text responder.
- A revalidated linked PDF could lose storage permission with the panel open. `6e9395a` checks the displayed revision for both commands and for Add inside the panel. A different online-only update leaves an eligible current revision usable. Requiring a completed integrity scan broke two immediate bookmark tests. The corrected check uses the displayed document’s active progress record during inspection. Withdrawal clears that record. Storage still checks policy in the write transaction.

## Local verification

Used the full Xcode toolchain with isolated synthetic files, injected authentication and loopback publishers.

- Through `6e9395a`, `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'BookmarkSceneTests|privateReaderBookmarks|ordinarySceneLinkedLibrary|[Bb]ookmark|ordinarySceneFind'` passed 43 tests. Strict Swift formatting checks passed for all changed Swift files.
- `UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneBookmarks|ordinarySceneLinkedLibraryFinds'` passed seven tests through `94c9959`. Inspected ordinary previews of the list in Light, Dark and both high-contrast AppKit appearances at 480 × 420. Also checked consent, confirmation, empty, missing and ambiguous choices, recovery and quick feedback.
- Integrated core, app and ordinary UI checks are tracked separately. Manual VoiceOver, Full Keyboard Access, system Increase Contrast and signed private-window checks remain pending. No machine settings were changed.
