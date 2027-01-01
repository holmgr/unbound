# #78 · Reading position and window restoration

## 1 January 2027 · Library-first A2

Based on `c2e36e9` and the [imported manual](../imported-documents.md). Follow
[decision 001](../decisions/001-document-lifecycle.md) for focus and return behavior.
The existing app and its scene keys remain in use until cutover.

- `f332d69` characterized a delayed passive save after a peer's focused jump. Reopening
  a disposable store restored each window's own passage. A new window followed the
  focused jump, with the deferred edition still pending. Seven focused tests passed.
- `14eb2f6` separated passage capture from local file details. Eleven tests passed
  including existing file, ordering and protected interruption cases.
- `747eafc` bound progress to the presenting grant, opening, document and revision.
  Failed saves, cancellation and intervening navigation preserved the reader. A retry
  cleared bound Contents and Reader state. Reopening the same bytes did not revive the
  previous action. Lock during save cleared the display and retired the grant.
  Nine focused tests passed.
- `120920b` added a versioned opaque window handle. Bare UUIDs, unknown versions and
  other windows failed before lookup. A locked session made no lookup. A relock and
  fresh unlock rejected old results. Rebuilt a session with the saved window ID and
  resumed the same passage in Original from synthetic bytes. A new wrong-document
  test initially failed because checking the revision alone allowed a mismatched
  position. Matched the position's scope, window, document and revision against the
  authorized result. All eleven focused tests passed on replay.

### Local replay

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift --filter 'LibraryPositionTests|ImportedManualTests'
scripts/test-swift --filter 'LibraryPositionTests|ImportedManualTests|localProgress|focusedNavigationWins|interruptedProtectedProgress'
xcrun swift-format lint --strict Sources/UnboundCore/Storage/{ReadingHistory,LibraryRestoration}.swift Sources/UnboundCore/WindowSession.swift Tests/UnboundCoreTests/LibraryPositionTests.swift
git diff c2e36e9 --check
```

[Position tests](../../Tests/UnboundCoreTests/LibraryPositionTests.swift) use synthetic
PDFs, temporary profiles and injected authorization. Strict lint and cumulative whitespace
checks passed. No private captures or personal profile access.

### Integration boundary

The new core entry points use injected save and lookup operations. They add no writer,
legacy decoder or migration. The existing store exercises baseline behavior only.
After #79, #80 must verify owned bytes, enforce collection identity and live authority
at commit, coordinate leases and commit return destination and progress atomically.
A new session in one process does not prove process death recovery. Repeat interrupted
writes and restoration across processes with the new store. Native scene wiring, row
focus, explicit return after a failed save, real authentication and desktop checks
remain for integration. No production view or driver command changed.

### Standard verification

Local `scripts/test` passed on `120920b` with 9 scene, 349 rendering and 659 core
tests plus 26 driver contracts. Sanitized output is in ignored `.build/78-standard.log`.
After adding this log, `python3 scripts/check-markdown.py` checked 764 links and
`python3 Tests/Checks/markdown.py` passed four tests. Reviewed the cumulative diff
against `c2e36e9`. No hosted checks or native input trials were run.

### Independent review · 1 January 2027

Review of `d11d0b4` found two races. The delayed jump test failed both input order
and focused passage assertions. At `5c047ab` the new path accepts the original
submission order, so a late jump updates its own window without displacing a
newer focused jump. The late restoration test then reproduced an unwanted lookup
and invalidated the explicit open ticket. Restoration now starts only in an empty
idle session. A finished installation retires only its own ticket.

Replayed `scripts/test-swift --filter 'LibraryPositionTests|ImportedManualTests'`.
Twelve tests passed after the first fix and thirteen after both. Strict Swift
lint passed. Independent recheck found no remaining #78 blockers. The separate
storage review still requires ownership and lease validation through publication.
