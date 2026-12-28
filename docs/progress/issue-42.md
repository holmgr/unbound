# Issue 42 · Library and Continue Reading

## 28 December 2026 · M4 baseline · da01d08

Started on clean main at the same revision as the remote and the design packet.
Created local branch `work/issue-42`. Read the issue, cases, all 12 current and
12 target images, project guidance and decisions 001–004. The GitHub CLI showed
no open PRs, no competing branch and no assignments on #42 or #32, #35, #36,
#37. Retain the confirmation and storage actions for #32, distinguish partial
listings for #35, leave passage history (#36) and explicit bulk checks (#37)
separate. No milestone gates changed.

On macOS 27.3 (26C62), arm64, Xcode 27.3 (27C47), from the repository root
with synthetic isolated profiles only, run these separately.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneContinueReading|ordinarySceneContinuesLinked|ordinarySceneLinkedLibrary|ordinarySceneLibrary|ordinarySceneSavedLink'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'RememberedLinkTests|LinkedListTests|LibraryChangesTests|privateLinkedLibrary|privateLibraryManages'
```

The first sandboxed attempt produced no completed test results. With Xcode
build access the ordinary command passed 13 tests and the second passed 23
(2 + 18 + 3). The 12 matching fresh ordinary files in `.build/OrdinaryScene/`
were byte-identical to the inspected before images. Preserved a separate
ordinary copy outside the checkout for comparison. No protected captures.
Native, integration, manual and independent checks pending. Next verify
the saved page and preview authority against the default revision.

## 28 December 2026 · M4 · default revision positions

The commit containing this entry derives one-based pages and optional sections
from the same focused record as a fresh open. It adds no stored fields or body
reads. A newer window restoration, deferred candidate or old open revision is
independent. The row drops names and locations when a permit expires. Permission
to retain coordinates alone never supplies a chapter.

The new declarations first failed to compile, then a nil-only implementation
failed seven location checks. A separate deadline case failed at the fresh
position. Corrected the expected heading at offset 334 using the existing
passage fixture. The following passed, including 40 focused tests.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'RememberedLinkTests|RememberedFileTests|RememberedReplacementTests|LinkedListTests|LibraryChangesTests|WindowProgressTests|RevisionActivationTests'
for replay in local-restart cold-restart offline-version linked-refresh private-lock; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
```

Next verify live leading-row progress and bounded inspection. UI and manual
checks remain pending.

## 28 December 2026 · M4 · live positions and the mixed collection

`ce1a1c3` supplies the default locations. `b7bce4c` refreshes the leading
document without replacing its inspection identity. The extended cross-window
test timed out under both protection scopes before the change. The focused
replay then passed, as did these 52 tests and three driver scenarios.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'RememberedLinkTests|RememberedFileTests|LinkedListTests|LibraryChangesTests|WindowProgressTests|ReaderReconnectTests'
for replay in local-restart linked-refresh private-lock; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
```

`2f8dd5d` integrates the separately tested scene fixture. Before the host
parameter the duplicate-title case failed its host assertion. The production URL
gate rejects .example, so the synthetic host labels end in .example.com and only
the controlled loopback route receives requests. All five supplied resources
belong to the test target alone. The fixture branch based on the original
baseline passed all 685 Swift tests. The integrated checkout passed the following
six including exact passage restoration and the unchanged request count.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'libraryCollectionReopens|ordinarySceneContinuesLinked|ordinarySceneLinkedLibrary|ordinarySceneOfflineStatus'
```

Next inspect only authorized, visible copies. Native and manual checks pending.

## 28 December 2026 · M4 · first-page authority

The commit carrying this entry adds an in-memory, aspect-preserving Core Graphics
render on a serial utility queue. The maximum edge is 512 pixels. A local row
must match the current remembered opening and permit. No bookmark resolution
occurs. A link reuses a single authenticated read of its eligible default, then
rechecks the catalog, policy and body identity after rendering. No new files,
publisher contact or persisted image. A missing or corrupt body cannot qualify.

The fallback implementation failed six assertions. All 27 tests and six
scenarios below passed after the change. Private checks were capture-free.
Next bind inspection to visible rows, cancellation and expiry.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryPreviewTests|RememberedLinkTests|OfflineLibraryTests|PolicyRevocationTests|RememberedReplacementTests|LibraryChangesTests'
for replay in local-restart cold-restart policy-restart offline-version linked-refresh private-lock; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
```
