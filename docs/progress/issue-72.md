# Issue 72 · When can I remove the download?

29 December 2026 · [P1](https://github.com/holmgr/unbound/issues/72) under [research](https://github.com/holmgr/unbound/issues/64) and the [roadmap](https://github.com/holmgr/unbound/issues/62) · M4 in progress · source `d5630c8` · [study cards and protocol](../testing/save-study.md) `7f3dd18`

**Defer the wording decision.** Preparation only. No participants, observations of readers, invitations, file removal or captures. The text exercise can identify unsafe expectations. It cannot verify storage, share delivery, authentication or native accessibility. Keep #72 open.

## Source observations

- [File → Remember This PDF…](../../App/FileOpening.swift) binds ⌘S on an eligible temporary local file. The [alert](../../App/ReaderScene.swift) requests read-only access. The [record](../../Sources/UnboundCore/Local/RememberedFile.swift) keeps a file bookmark, revision digest and reading state. Reopening reads the original. [The storage test](../../Tests/UnboundCoreTests/RememberedFileTests.swift) asserts that no PDF body is retained and [the recovery test](../../UITests/RememberedReadingTests.swift) exercises Locate PDF.
- [Add Bookmark](../../App/ContentsPanel.swift) (⌘D) first offers [Remember and Add Bookmark](https://github.com/holmgr/unbound/blob/d5630c8c674067f2e8c11a30d790f8c61c83e8b2/App/BookmarksPanel.swift) or Cancel. [Consent precedes the write](../../Sources/UnboundCore/WindowBookmarks.swift). Success loads the list. A later quick add can announce “Bookmark saved”. [Cancellation](../../Tests/UnboundCoreTests/WindowBookmarksTests.swift) and [both scopes](../../Tests/UnboundRenderingTests/ReaderBookmarkTests.swift) have existing test cases.
- [Reading Position Saved](../../App/RememberFile.swift) refers to progress. [On This Mac](../../App/SavedPDF.swift) labels a local source. [Offline ready and Pinned offline](../../App/LinkStatusBar.swift) concern publisher reuse. None confirms an independent import. Whether readers infer otherwise remains unknown.

Keep ⌘S as the reference control and ask about it before revealing the menu. Compare explicit copy and reference choices at the first bookmark. A queued delivery may still recover. Reserve “Saved on this device” for a verified copy, including when only the bookmark failed. Separating those outcomes tests whether a reader would retry the right operation.

## Documentation checks

- `python3 scripts/check-markdown.py` passed with 386 local links in 55 files. `python3 Tests/Checks/markdown.py` passed four tests. All six distinct issue links match the GitHub records read for this study.
- `git grep -n -E 'Remember This PDF|Remember and Add Bookmark|Reading Position Saved|On This Mac|Bookmark saved|Offline ready|Locate PDF…|Save to Library|Queued for Unbound|Saved on this device' -- App` located the current labels. Compared both consent messages verbatim with source. Checked the page order and marked sentence against [ReferenceManual](../../Sources/UnboundFixtures/ReferenceManual.swift).
- Static walkthrough passed. Across 25 distinct text blocks and seven outcome rows, only copy confirmation and bookmark failure after a confirmed copy say “Saved on this device”. The 35-word opening prompt names no storage choice. Reviewed the staged diff and ran `git diff --cached --check`. No Swift builds, app launches or desktop checks for this documentation-only task. Existing tests above were read only.

## Scope and next decision

The GitHub queue showed independent preparation alongside #73 and #74. The branch list and open PRs #59 and #60 showed no competing #72 change. [Import](https://github.com/holmgr/unbound/issues/81) still needs #72 and #80. [First bookmark integration](https://github.com/holmgr/unbound/issues/82) follows import. Host support and export safety need their own evidence. No [#111](https://github.com/holmgr/unbound/issues/111) trial started. Its Mac, mobile and sync evidence depends on #106, #107 and #110 respectively.

**Pending human evidence.** With owner approval, observe new long-form and reference readers including keyboard-only and VoiceOver use. Record anonymous predictions for each acquisition in both sections. Decide whether the shortcut, copy confirmation and pending or failed states communicate when the original is still needed. Revise any unsafe wording and retest before recommending adoption. Separately prove exact bytes, bookmark recovery and offline restart without the source on an isolated implementation.

29 December 2026 · Integrated the unchanged study cards as `d73240e`. Compared them with the research branch, checked 433 local links and passed four Markdown controls. The human study is pending.

## 30 December 2026 · Resume from a saved position

The owner withdrew reader-created bookmarks in M4. The [study](../testing/save-study.md) now asks how to return to a sentence after closing the PDF. At `00f10c9` the local control remains Remember This PDF. Compare that reference with an explicit future independent copy. Keep the deletion prediction, 30-second observation, signed-in and locked conditions, confirmation, share failures and recovery checks. A successful copy and persisted reading progress have separate outcomes. No participant results were collected. The earlier bookmark prompt above is historical. Check instructions with `python3 scripts/check-markdown.py` and `python3 Tests/Checks/markdown.py`.
