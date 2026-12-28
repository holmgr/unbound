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

## 28 December 2026 · M4 · visible inspections and explicit actions

`509d8de` supplies the first page. In `df20171` each visible row owns its
cancellable work. The window serializes reads and the permit, inspection identity
and deadline govern publication. Missing API, delayed reuse, removal and expiry
checks led to 28 passing tests (5 + 20 + 3) on the integrated branch.

On a separate checkout at `b7bce4c` the Find regression first failed three
assertions when a covered reader moved. Cancelling Find on presentation
(`4975b31` here) passed 15 focused tests. Two connection-required cases
initially failed eight assertions. `c94f8cc` now waits for an explicit Reconnect
after host disclosure and preserves the pin and passage through a 404 and 304.
The isolated checkout passed 54 focused and all 688 Swift tests.

Opening the list alone also started a full download-usage inventory in each
window. Four new assertions failed across both scopes. The change recorded
here starts measurement for Storage or link management only. All 60 integrated
tests (16 + 42 + 2), strict formatting and these driver replays passed.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LinkedListTests|LibraryPreviewTests|LibraryChangesTests|ordinarySceneLinkedLibrary|privateLinkedLibrary|libraryCollectionReopens'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'openingLibraryCancelsFind|WindowFindTests|ReaderWindowTests|LibraryChangesTests|FindSceneTests|PrivateFindTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderReconnectTests|LinkedListTests|LinkedLibrarySceneTests|SavedLinkSceneTests|ReaderWindowTests|WindowFindTests|privateLinkedLibrary'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderReconnectTests|LinkedListTests|LinkedLibrarySceneTests|SavedLinkSceneTests|ReaderWindowTests|WindowFindTests|privateLinkedLibrary|LibraryStorageSceneTests|privateLibraryStorage|LinkManagementSceneTests'
for replay in local-restart linked-refresh linked-online linked-storage offline-version private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
```

Next verify transient search, sort, filtering and selection with independent
window grants. Native and manual checks remain pending.

## 28 December 2026 · M4 · listing and window context

`79271b0` defers the storage inventory. In `7e8ede9`, a synthetic invalid
local record after a successful startup reproduced a partial listing. Five
assertions initially failed. Exclude stale files and menu actions, retain a
healthy independent source, and suppress both sources when cold recovery
fails. Reverse the fault to the link listing and retry both. The integrated
check passed 34 tests (13 + 21). No catalog recovery safeguards changed.

The commit with this entry adds authorized search, source counts, numeric
title order, selection and guarded activation. Match only visible names and
hosts. Keep prior row identities for nearest-neighbor restoration, never body
data, and clear the query and identities on lock. The initial test build lacked
the new APIs. The first local fixture needed to prepare its empty directory
before writing. Both focused cases and all 63 related tests (11 + 49 + 3)
passed, including protected isolation, a stale panel, duplicate names, an
accented filename, hidden URL query, movement and removal. Strict formatting
and all five scenarios passed.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryChangesTests|LinkedListTests|SaveRecoveryTests|ResumeSceneTests|LinkedLibrarySceneTests|privateLinkedLibrary|privateLibraryManages'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'librarySearchUses|librarySelectionFollows'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LinkedListTests|LibraryChangesTests|RememberedFileTests|ReaderReconnectTests|LibraryCollection|LinkedLibrarySceneTests|ResumeSceneTests|privateLinkedLibrary|privateLibraryManages|ReaderWindowTests'
for replay in local-restart linked-refresh linked-online offline-version private-lock; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
```

Next render both surfaces. Native focus, pixels and manual review pending.

## 28 December 2026 · M4 · Continue Reading

`897ff15` supplies window search and activation. This checkpoint replaces
the repeated welcome rows with a single featured action, up to three recent
PDFs, the opt-in explanation, View Library and a compact recovery layout.
The embedded host places Open PDF and Open URL in the header. Window groups
use native toolbar items. Both paths use the same commands. A cold local row
shows a symbol and saved page until a matching authorized reader is open.
The almanac has no candidate, so it says Resume without an update label.

Before the change all three new scene tests failed. The first render showed
a muted primary action, small inline hit areas, a clipped recovery filename and
a duplicate local chapter. After correction the 11 ordinary checks passed.
Inspected fresh Light and Dark mixed, empty, local, interrupted and relink
renders at 480 × 420, 880 × 720 and 1200 × 900 as applicable. The fourth action
and all recovery controls fit. The synthetic almanac opens at the exact page 412
anchor and the two manuals have distinct hosts. Relinking an identical replacement
restored the survey at page 3. The four controlled publisher requests stayed fixed.

A separate toolbar check exposed Open URL overflowing at 480 points even as
two separate items. Use icon labels with accessible names and keyboard help
at narrow widths. Both native actions then fit in the actual hosted window,
and the URL panel hid the underlying actions. All 88 tests (41 + 44 + 3),
strict formatting and seven replays passed. The desktop guard returned 75
for both native classes below. These are pending, not passes.

```sh
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ContinueReadingTests|ResumeSceneTests|ordinarySceneContinuesLinked|ordinarySceneWelcomesBoth|ordinarySceneSaveRecovery'
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneContinueReadingWindowToolbar|ordinarySceneKeepsTheEntireMixedList|ordinarySceneContinueReadingShowsRelink'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ContinueReadingTests|ResumeSceneTests|ordinarySceneContinuesLinked|ordinarySceneWelcomesBoth|SaveRecoveryTests|ReaderControlsTests|RemovalSceneTests|SavedChangeSceneTests|SavedLinkSceneTests|ReaderReconnectTests|LinkedListTests|PrivateReaderTests|RestorationTests|LibraryCollection|LibraryPreviewTests'
for replay in local-restart cold-restart linked-refresh linked-online offline-version private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
scripts/verify ui WelcomeTests
scripts/verify ui RememberedReadingTests
```

The embedded captures omit system title bars. Next use the same rows and
availability logic in Library and verify keyboard behavior and revocation.

## 28 December 2026 · M4 · Library list and search

`1871dc8` completes the first Continue Reading pass. Before adding another
field, `1982de4` characterized the shared AppKit editor. `62b90bd` extracted
the existing transient text treatment. All five field checks passed before
and after, along with reader-smoke and private-lock. Inspected both appearances
from Find, Open URL and Reader, including the contrast variants (18 renders).

The initial list failed five checks in three new tests. The replacement uses a
native list, NSSearchField and sort picker, with a source sidebar or compact
buttons. Search uses the current window grant. The capture-free test verified
immediate editor and undo clearance on lock, including rejection of late edits.
Keep the existing source-specific action identifiers and the confirmation
panels. Hidden source counts are unknown when their listing fails.

A fourth visible row was stuck checking after resizing. A second failure
occurred after scrolling to the last row of 24. Use one coordinate space for
the viewport and rows and set the native estimated minimum row height. The
instrumented test verifies actual body reads at both ends and no new publisher
requests. The eight ordinary tests passed. Compared both appearances with the
references at 480, 880 and 1200 points wide. Inspected empty, zero matches,
failure, expiry, long and accented names and the landscape cover. The
first integrated run caught a sub-22-point Storage action in both appearances.
A larger label hit area passed the focused retest, including limit review,
cancellation and management. The desktop guard blocked LibraryTests (75).

The integrated rerun passed 64 tests (41 + 23), strict formatting and all
seven scenarios. Native toolbar focus, result selection, scroll restoration,
partial-listing visuals and manual acceptance remain to check.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'clearingAnInactiveField|privateFindErases|linkEntryIsLocalUntilConfirmed|linkEntryErasesPrivateControls|addressUsesOneEditable'
scripts/ui preview find
scripts/ui preview open-url
scripts/ui preview reader
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibraryDisplaysTheMixed|ordinarySceneLibrarySearchMatches|ordinarySceneLinkedLibrary|ordinarySceneLibraryOffers|ordinarySceneLibraryRetries|ordinarySceneLibraryReadsOnlyBodies'
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibraryStorageAdaptsToTheLimit|ordinarySceneLibraryDisplaysTheMixed'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryBrowsingTests|ordinarySceneLibraryDisplaysTheMixed|ordinarySceneLibraryReadsOnlyBodies|ordinarySceneLibrarySearchMatches|privateLibraryClearsTheNative|LinkedListTests|LibraryChangesTests|ResumeSceneTests|ContinueReadingTests|LinkedLibrarySceneTests|LibraryStorageSceneTests|LinkManagementSceneTests|PrivateReaderTests|SavedLinkSceneTests|ReaderControlsTests|RemovalSceneTests'
for replay in local-restart linked-refresh linked-online linked-storage offline-version private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
scripts/verify ui LibraryTests
```

## 28 December 2026 · M4 · Keyboard return

`fcdd810` introduced the new listing. In this step the hosted keyboard
round trip initially failed at the first Down Arrow. A SwiftUI toolbar
button also failed to take focus or activate with Space. A native NSButton
now joins the window's responder chain. The first arrow moves focus from
NSSearchField into the native table. Subsequent arrows, Return and Escape
were delivered as key events to the window. Keep selection by document ID
and scroll on a change of rank. The long-list test initially failed when Up
Arrow targeted the last row outside the viewport. It now restores the 13th
of 14 files in title order, follows the next neighbor on removal and focuses
the field after removal of all results in another window.

The five targeted cases passed. Compared both appearances with the focused
return reference. East reopened at page 3 and moved above West after
intentional navigation, with four requests throughout. Verified Space and
Escape on Done, escape from a list and a populated editor, Storage return,
toolbar accessibility and unobscured button frames at 480 points.

A broad invocation exited 1 after reporting 65 passes without a location
or second report. The remaining filter passed all 23 separately. The same
combined invocation then passed all 88 (65 + 23). Cause unconfirmed. Keep
watch through integration. Strict formatting, seven scenarios and the native
test build passed. The native shortcut test below is pending (desktop guard
75). The offscreen test exercises the same command directly for presentation.

```sh
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibraryReturnsToTheSame|ordinarySceneLibraryToolbarHides|ordinarySceneLibraryRestoresTheScrolled|ordinarySceneLibraryDisplaysTheMixed|ordinarySceneLibraryReadsOnlyBodies'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LinkedListTests|LibraryChangesTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryBrowsingTests|ordinarySceneLibraryDisplaysTheMixed|ordinarySceneLibraryReadsOnlyBodies|ordinarySceneLibrarySearchMatches|privateLibraryClearsTheNative|LinkedListTests|LibraryChangesTests|ResumeSceneTests|ContinueReadingTests|LinkedLibrarySceneTests|LibraryStorageSceneTests|LinkManagementSceneTests|PrivateReaderTests|SavedLinkSceneTests|ReaderControlsTests|RemovalSceneTests|ordinarySceneLibraryReturnsToTheSame|ordinarySceneLibraryToolbarHides|ordinarySceneLibraryRestoresTheScrolled|FindSceneTests|BookmarkSceneTests|PrivateWindowsTests'
for replay in local-restart linked-refresh linked-online linked-storage offline-version private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
xcodebuild -project Unbound.xcodeproj -scheme Unbound -destination platform=macOS,arch=arm64 -derivedDataPath .build/DerivedData build-for-testing -testPlan Ordinary
scripts/verify ui LibraryTests/testLibraryKeyboardReturnFollowsTheDocumentAcrossReadingAndSorting
```

## 28 December 2026 · M4 · Revision choice

Following `97a4425`, exercised actual paired updates in two windows. Wait
for pin verification before the fixture requests its manual check. Four
assertions initially failed because accessibility values omitted which
revision would open. The first 880-point render also truncated the guide
title beside the update text. Move the update under availability. Identify
the saved copy for VoiceOver only after it has been checked.

In both appearances at 480 and 880 points the first guide shows page 2 of 4.
Resume and Later keep the exact saved position through a new session and
store. View Update alone moves the passage to page 3 of 5. The other window
keeps the original, with two requests total. Inspected both sizes and the
mixed collection again. Three focused and 88 related tests (23 + 52 + 13),
strict formatting and seven replays passed. LibraryTests remains blocked (75).

```sh
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibraryKeepsTheDeferred|ordinarySceneFeaturesTheSaved|ordinarySceneLibraryDisplaysTheMixed'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibraryKeepsTheDeferred|ReaderRevisionTests|ReaderReconnectTests|LinkUpdateTests|SavedLinkSceneTests|LinkedLibrarySceneTests|ContinueReadingTests|LibraryPreviewTests|LinkedListTests|SavedUpdateTests|SavedActivationTests|privateLinkedLibrary'
for replay in local-restart linked-refresh linked-online linked-storage offline-version private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
scripts/verify ui LibraryTests
```

## 28 December 2026 · M4 · Partial and empty listings

`6f4b065` covers revision choice. A held first listing presented loading,
then the genuine empty state after both listings completed. The partial
listing case initially failed eight assertions. With an unreadable local
record after successful startup, the other four links remain usable and
the count describes shown rows. Selecting the affected source now offers
recovery without claiming zero results. Reverse the fault to linked rows,
retain the healthy files and retry the original filter. Cold catalog
authentication remains unchanged.

Inspected ordinary Light and Dark at minimum size, including a paused pin,
all four welcome actions beside recovery and the unavailable source title
with a 4.5:1 ink check. The two focused cases and all 48 related tests
(25 + 23), strict formatting and five scenarios passed. WelcomeTests
still requires an awake desktop (75).

```sh
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibrarySeparatesPartial|ordinarySceneLibraryRetries'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibrarySeparatesPartial|libraryWaitsForBothListings|ordinarySceneLibraryReturnsToTheSame|ordinarySceneLibraryToolbarHides|ordinarySceneLibraryRestoresTheScrolled|ordinarySceneLibrary|LinkedListTests|LibraryChangesTests|SaveRecoveryTests|ResumeSceneTests|ContinueReadingTests|privateLinkedLibrary|privateLibraryManages|privateLibraryClearsTheNative|ordinarySceneWelcomesBoth'
for replay in local-restart linked-refresh linked-storage private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
scripts/verify ui WelcomeTests
```

## 28 December 2026 · M4 · Direction, increased contrast and scanned PDFs

`415964b` resolved the partial listing. At 480 and 880 points the first
RTL renders put a dot outside the page and publisher. Separate the three
text runs so the dot remains between them in either direction. A second
visual issue affected AppKit's separately hosted cells, which kept the
standard status colors under Increase Contrast. Twelve ink checks failed
at the stricter 9:1 test threshold. Pass through the window's contrast
value. All existing ink checks still use 4.5:1.

The three focused and 42 related tests (40 + 2), strict formatting and
seven scenarios passed. Inspected 20 ordinary images, including recovery
and the open image-only scan. It shows the full first page and Page 2 of 2
without a heading or completion claim. The unopened local file has no total.
These RTL checks use mirrored layout with English strings. Live display
appearance changes and VoiceOver are pending. LibraryTests returned 75.

```sh
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneCollectionLayout|ordinarySceneLibraryShowsTheAuthorizedScan|ordinarySceneKeepsTheEntireMixedList'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneCollectionLayout|ordinarySceneLibraryShowsTheAuthorizedScan|ordinarySceneLibrary|ordinarySceneLinkedLibrary|ContinueReadingTests|LinkStatusTests|LibraryStorageSceneTests|LinkManagementSceneTests|LinkEntrySceneTests|LinkUpdateTests|ResumeSceneTests|privateLinkedLibrary|privateLibraryManages|privateLibraryClearsTheNative'
for replay in local-restart linked-refresh linked-online linked-storage offline-version private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
scripts/verify ui LibraryTests
```

## 28 December 2026 · M4 · independent review of 994773e

At `994773e`, 25 ordinary preview cases produced 47 Light and Dark pairs.
Three independent agents received the issue, references, implementation
and captures. They reviewed visual design, accessibility and keyboard
navigation, and reading workflows and authorization separately.
Findings to retest include ambiguous Resume during reconnect, missing
visible refresh failure, false zero counts, stale neighbor selection,
resizing, keyboard traversal and two authorization lifetime cases.

The first integration run passed core (714 Swift cases across four runs,
24 driver contract tests and 40 support checks) and app (Debug, DevRelease,
test build, profile and isolated launch checks, raster fallback and Release
archive inspection). Full native UI stopped at the desktop guard (75).


```sh
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibrary|ordinarySceneCollectionLayout|ordinarySceneFeaturesTheSaved|ordinarySceneKeepsTheEntireMixedList|ordinarySceneExplainsOptIn|ordinarySceneContinueReading|ordinarySceneContinuesLinked|ordinarySceneLinkedLibrary|ordinarySceneSavedLinkNames|ordinarySceneLinkManagementSeparates'
scripts/verify core
scripts/verify app
scripts/verify ui
```

## 28 December 2026 · M4 · revoke existing previews

Reproduced the reading review finding with both matching 304 policies
(no-cache and no-store), replacement, Remove Download, Forget and a visible
row before reload. Also reproduced a cross-store lookup and a retained
local cover after switching to another PDF. The database is still checked
before and after work. A store-scoped, data-free generation now withdraws
old results immediately on the change signal. Local previews also bind
to the exact opening. The unrelated open local PDF survives removal of
a different download. Forget still clears that matching reader as before.
All 64 related tests (16 + 24 + 24), strict formatting and seven scenarios
passed. New private coverage is capture-free. Timed coordinates when
a body is missing are checked separately.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryPreviewTests|LinkedListTests|LibraryChangesTests|Remembered(File|Link)Tests|LinkRemovalTests|ForgetLocalTests|NetworkRefreshTests|LibraryRevisionTests|LinkedLibrarySceneTests|LinkManagementSceneTests|ContinueReadingTests|privateLinkedLibrary|privateLibraryManages|privateLibraryClearsTheNative|LibraryBrowsingTests'
for replay in local-restart linked-refresh linked-online linked-storage offline-version private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
```

## 28 December 2026 · M4 · mounted expiry

The reading reviewer’s missing-body case reproduced in a mounted Library.
A synthetic link with a one-second revalidation interval kept announcing
its page both before and after the clock advanced. A restricted position
now needs a verified inspection of the same revision and deadline. This
also covers failed inspections and pending work. A second intact row
retains its position until its timer fires. Neither wake nor a clock
notification drives the test. The two initial opens are the only requests.

Atop `5adfbd5`, all 47 tests (16 + 20 + 11), three preview cases, strict
formatting and seven scenarios passed. Inspected both appearances, including
effective and paused pins and compact recovery. The desktop became available
for the LibraryTests retry. Its native results follow separately.

```sh
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLinkedLibraryRechecksExpiry|ordinarySceneKeepsTheEntireMixedList|ordinarySceneFeaturesTheSaved'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryAvailabilityTests|LinkedLibrarySceneTests|RememberedLinkTests|LibraryPreviewTests|LinkedListTests|ContinueReadingTests|LinkStatusTests|LibraryRevisionTests|privateLinkedLibrary|privateLibraryManages'
for replay in local-restart linked-refresh linked-online linked-storage offline-version private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
scripts/verify ui LibraryTests
```

## 28 December 2026 · M4 · accurate sidebar values

The visual and accessibility reviewers found premature zero counts. The
wide delayed-load assertions failed for all four sources. The sidebar
now omits numbers during loading and announces Loading. Each count becomes
zero only after a successful empty listing. Verified Unavailable after a
global failure, partial listings and retry. Both appearances inspected.
All 45 related tests (21 + 24), two preview cases, strict formatting and
five scenarios passed.

The LibraryTests attempt after `5adfbd5` built successfully but returned
an incomplete inventory. The inventory and independent focused keyboard
retry both reported XCTest timing out while enabling automation mode. No
test body ran. Native interaction remains pending. Left system permissions
unchanged.

```sh
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibrarySeparatesPartial|ordinarySceneLibraryRetriesStorage'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryAvailabilityTests|ResumeSceneTests|LibraryBrowsingTests|LibraryLayoutTests|LibraryKeyboardTests|LinkedListTests|LibraryChangesTests|SaveRecoveryTests|privateLinkedLibrary|privateLibraryManages|privateLibraryClearsTheNative'
for replay in local-restart linked-refresh linked-storage private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
scripts/verify ui LibraryTests/testLibraryKeyboardReturnFollowsTheDocumentAcrossReadingAndSorting
```

## 28 December 2026 · M4 · selection after a move

At `a670dda` the new reading-order removal variant selected the last PDF
after the first was forgotten. Refresh the identity ordering when a complete
listing changes. Do not treat a failed half of a listing as a deletion.
A second case verifies that the original selection returns after retry.
The old explicit reselection and empty-list path still runs.

All 36 checks (12 + 24), both focused cases on the final tests, strict
formatting and five scenarios passed. Covered the 14-row keyboard round
trip and the duplicate-title rank change in a hosted window. The separate
native keyboard case remains pending automation access.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LinkedListTests|LibraryChangesTests|LibraryBrowsingTests|LibraryKeyboardTests|ordinarySceneLibraryReturnsToTheSame|ordinarySceneLibraryToolbarHides|ordinarySceneLibraryRestoresTheScrolled|LibraryAvailabilityTests|privateLinkedLibrary|privateLibraryManages|privateLibraryClearsTheNative'
for replay in local-restart linked-refresh linked-storage private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'linkedListFailuresKeepOnly|librarySelectionFollowsIdentity'
```

## 28 December 2026 · M4 · resize and scroll

The visual review discrepancy was visible in the first frame after resize.
Asserting the measured native table rows before capture confirmed that
they settle at 60 and 72 points, in both directions. Re-inspected the
Light and Dark images at 480, 880 and 1200 points and the pending update
at both smaller sizes. The compact mixed list shows five rows.

Extending this test to a long list found a separate defect at `7baa595`.
The keyboard-selected thirteenth PDF stayed selected and focused but slipped
under the footer. Synchronous scrolling ran before row measurement. A
cancellable resize task now yields to layout before minimally scrolling
a focused selection into view. Retained the native list and cell lifecycle.
The 14-row check passed five consecutive runs. All 42 related checks
(18 + 24), strict formatting and five scenarios passed. Live keyboard
automation remains pending.

```sh
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibraryDisplaysTheMixedCollection|ordinarySceneLibraryKeepsTheDeferredPassage'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibrary|LibraryAvailabilityTests|privateLinkedLibrary|privateLibraryManages|privateLibraryClearsTheNative|LibraryLayoutTests|LinkedListTests|LibraryChangesTests'
for replay in local-restart linked-refresh linked-storage private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
set -e
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibraryRestoresTheScrolledSelection'
for run in 2 3 4 5; do scripts/test-swift --skip-build --filter 'ordinarySceneLibraryRestoresTheScrolledSelection'; done
```

## 28 December 2026 · M4 · publisher recovery

The two reconnect findings at `994773e` reproduced. A blocked featured
action, expired row and same-host recent entry all lacked a clear next
step. Reconnect… and Open Online… now disclose the publisher locally. Only
the existing banner action may make a request. While it is visible the
matching blocked row offers Manage…, keyed by the specific document.
Dismissing the banner restores the initial action. Management preserves
the pending choice, and a different eligible PDF from the same host still
resumes offline. Gave the two-link fixture distinct last-read times and
waited for verified results in the mixed comparison.

Inspected fresh Light and Dark previews, including Increase Contrast, RTL,
no-cache, no-store, a paused pin, recovery with all four actions and retry
after a 404. The six-row case kept the counter at four before consent,
five on failure and six after retry, returning pinned on the original
page 2. All 84 related checks (36 + 46 + 2), nine preview cases plus the
two revised fixture cases, strict formatting and seven scenarios passed.
The native runner timeout precedes any test. Xcode first launch status
passed on 27.3 (27C47), macOS 27.3 (26C62). No desktop settings changed.
The trusted TLS fixture is unconfigured.

```sh
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLinkedLibraryRechecksExpiry|ordinarySceneContinuesLinked|ordinarySceneSavedLinkNames|ordinarySceneOnlineWithdrawal|ordinarySceneLibraryReconnectsAnExpiredPin|ordinarySceneLibraryDisplaysTheMixedCollection|ordinarySceneLinkedLibraryShowsPins|ordinarySceneKeepsTheEntireMixedList|ordinarySceneCollectionLayout'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderReconnectTests|LinkedListTests|LibraryChangesTests|ordinarySceneLibrary|LinkedLibrarySceneTests|SavedLinkSceneTests|ContinueReadingTests|LinkManagementSceneTests|LinkStatusTests|ResumeSceneTests|privateLinkedLibrary|privateLibraryManages|privateLibraryClearsTheNative'
for replay in local-restart linked-refresh linked-online linked-storage offline-version private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
xcodebuild -checkFirstLaunchStatus
```

## 28 December 2026 · M4 · no-store accuracy

Inspection of the two online recovery renders at `248ec5e` caught duplicate
Online only and Online-only update labels after a same-revision withdrawal.
The listing disagreed with the checked item. The identical 200 and matching
304 cases failed. Retain the update label when a separate online revision
exists. Otherwise report only the actual access restriction. The other
window can still choose the saved revision before accepting an online change.
Both Light and Dark previews, 86 related tests (13 + 42 + 31), strict
formatting and five scenarios passed with no added publisher traffic.

```sh
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneOnlineWithdrawal|ordinarySceneOnlineUpdateTakesNoAction'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'OnlineCheckTests|OnlineOpeningTests|PolicyRevocationTests|RememberedLinkTests|SavedLinkSceneTests|ReaderReconnectTests|LibraryPreviewTests|LinkedLibrarySceneTests|LibraryRevisionTests|LinkedListTests|WindowLinkTests|ReturningPublisherTests'
for replay in linked-refresh linked-online linked-storage offline-version private-lock; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
```

## 28 December 2026 · M4 · failed check versus ordinary staleness

At `86f9b6c`, both surfaces omitted visible failure details and the new
Manage assertion found no last attempt. Explicitly label the failed check
when there is no competing update, retain the successful verification date
or deadline, and include the reason and attempt time in Manage. The row
description always includes any failure. A synthetic 404 an hour after
verification left the prior PDF readable at page 2 without a third request.
The four focused previews and 79 related tests (32 + 42 + 5), strict format
and seven scenarios passed. Inspected both appearances, including removal,
the open-document refusal and the separate Forget action at 480 × 420.

```sh
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibraryExplainsAFailedCheck|ordinarySceneLinkManagementSeparates|ordinarySceneContinuesLinked|ordinarySceneLibraryReconnectsAnExpiredPin'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LinkManagementSceneTests|LinkStatusTests|LibraryRevisionTests|LinkedLibrarySceneTests|LinkUpdateTests|SavedLinkSceneTests|LibraryAvailabilityTests|ContinueReadingTests|LinkedListTests|NetworkRefreshTests|ReaderReconnectTests|privateLinkedLibrary|privateLibraryManages'
for replay in local-restart linked-refresh linked-online linked-storage offline-version private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
```

## 28 December 2026 · M4 · keyboard-only browsing

Followed up the independent accessibility review at `4651899`. A hosted
Tab from the toolbar stayed on Done. Focus stopped at the first filter
and cancelling Forget left the action focused. Keep a consistent order
when filters move between sidebar and header. Let the field editor handle
composition and AppKit handle the boundaries. A focused filter or action
now has a distinct outline independent of document and source selection.

The three focused scenes, 55 related tests (31 + 24), strict formatting,
seven replays and Ordinary build-for-testing passed. Inspected both
appearances at both widths with focus on a different source, on Manage and
after return. The hosted route used real NSWindow key events and the
native field editor, including reverse traversal, Space, Back via Escape,
a Forget request, cancellation through the model, and Return. The
XCUITest now selects a source and cancels Forget through the keyboard.
Its run remains pending with exit 75 on the blocked desktop. Full Keyboard
Access, VoiceOver and the native sheet transition still need live review.

```sh
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibraryKeyboard|ordinarySceneLibraryReturnsToTheSameManual'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryKeyboardTests|LibraryBrowsingTests|LibraryAvailabilityTests|FieldEditorTests|LinkedLibrarySceneTests|privateLinkedLibrary|privateLibraryManages|privateLibrarySearch|RemovalSceneTests|LibraryRevisionTests|LinkedListTests|LibraryChangesTests'
for replay in local-restart linked-refresh linked-online linked-storage offline-version private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
scripts/verify ui LibraryTests/testLibraryKeyboardReturnFollowsTheDocumentAcrossReadingAndSorting
xcodebuild -project Unbound.xcodeproj -scheme Unbound -destination platform=macOS,arch=arm64 -derivedDataPath .build/DerivedData build-for-testing -testPlan Ordinary
```

## 28 December 2026 · M4 · live local replacement

The second independent workflow review found an invalidated local row
after accepting an external replacement at `853b095`. Reproduced three
failures before another page turn. The accepting window still listed
the old revision, could not show the replacement preview and rejected
activation. Since the store omits the writer from peer notifications,
refresh that window after a live replacement of a remembered file, as
after an open-time review. Leave unremembered files temporary. The
new test rejected the old handle and reopened page 3 of 5 immediately.
The other window kept page 2 of the original. The regression, 64 related
tests (9 + 32 + 23), strict formatting and three driver scenarios passed.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LocalReviewTests|SavedReviewTests|LocalReplacementTests|RememberedReplacementTests|SavedReplacementTests|RememberedFileTests|LocalProgressTests|LibraryPreviewTests|LibraryChangesTests|LibraryKeyboardTests|LibraryBrowsingTests|ReaderRevisionTests|FileRemovalTests|ForgetLocalTests'
for replay in local-restart private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
```

## 28 December 2026 · M4 · metadata arriving after revocation

The workflow reviewer distinguished a concurrent refresh from a forced
suspension between reading the catalog and publishing the rows. An
internal optional observation at that boundary gets no payload. Tests
now complete a real peer Forget after both reads, then lock and unlock
during another read. The pending results do not restore a removed file,
a search, a count or a selected row. A fresh read sees the survivor and
rejects the old handle. No behavior change or private captures. The new
test and a 47-test set (5 + 37 + 5), strict format and five replays passed.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryChangesTests|LinkedListTests|LocalReviewTests|LibraryPreviewTests|FileRemovalTests|LibraryAvailabilityTests|privateLinkedLibrary|privateLibraryManages|privateLibrarySearch'
for replay in local-restart linked-refresh linked-storage private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
```

## 28 December 2026 · M4 · in-flight artwork

Reviewed and integrated the isolated worker change `caf872d` unchanged
at `32f530e`. The existing queue and retained-value checks did not pause
an active render. Five new tests hold the utility worker after drawing
and before publishing. The hold leaves the main actor and store free.
Forget Link, activation of the longer version, private relock, cell reuse
and reopening the identical local revision discard the pending result.
The next authorized inspection succeeds. A payload-free checkpoint has
no effect in production. No private captures.

The worker recorded five failures at the bounded rendezvous before
connecting the signal, then five passes, five repeat runs and 40 related
passes. Its separate core run predated two cancellation assertions.
Reviewed the patch, verified identical patch IDs and passed 54 tests
(6 + 39 + 9) and seven scenarios in the combined checkout.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'RejectsInFlightPreview|LibraryPreviewTests|LinkedListTests|LibraryChangesTests|RememberedLinkTests|privateLinkedLibrary|privateLibraryManages|LocalReviewTests|LibraryAvailabilityTests|ordinarySceneLibraryReadsOnlyBodies'
for replay in local-restart linked-refresh linked-online linked-storage offline-version private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
scripts/test-swift --skip-build --filter 'RejectsInFlightPreview'
```

## 28 December 2026 · M4 · single-item recovery

The expired and online-only samples at `279bcba` showed a status floating
at the opposite edge from the action in the absence of a saved page.
Both light and dark geometry and contrast probes failed. Keep the
explanation directly above Reconnect and View Library at the same
trailing edge regardless of the recent count. Inspected both appearances
after the change. Ten focused scenes, 31 related tests, strict formatting
and seven replays passed. The WelcomeTests desktop guard exited 75.

```sh
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLinkedLibraryRechecksExpiry|ordinarySceneContinuesLinked|ordinarySceneSavedLinkNames|ordinarySceneOnlineWithdrawal|ordinarySceneOnlineUpdateTakesNoAction|ordinarySceneLibraryReconnectsAnExpiredPin|ordinarySceneLibraryExplainsAFailedCheck|ordinarySceneKeepsTheEntireMixedList|ordinarySceneFeaturesTheSaved|ordinarySceneContinueReadingWindowToolbar'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ResumeSceneTests|ContinueReadingTests|LibraryRevisionTests|LibraryLayoutTests|LibraryAvailabilityTests|LinkedLibrarySceneTests|SavedLinkSceneTests|LinkManagementSceneTests|privateLinkedLibrary|privateLibraryManages|privateLibraryClears'
for replay in local-restart linked-refresh linked-online linked-storage offline-version private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
scripts/verify ui WelcomeTests
```

## 28 December 2026 · M4 · window title and toolbar

Added full offscreen frame previews restricted to the owned, hidden
ordinary fixture window. They include AppKit’s inactive toolbar and
window decoration. Sizes refer to the content below it. The bridge now
observes the SwiftUI title. All four title assertions failed on
`f1c6afa` with the previous PDF still named in Library. The ordinary
window now shows Unbound and restores the name when Library is dismissed.
Private windows keep their fixed title. Inspected both sizes and
appearances. The frame scene, 29 related tests (22 + 4 + 3), strict
formatting and five replays passed.

The desktop became available. At
`.build/WindowTests/Runs/tmpwvq1xe0g/ordinary.xcresult` the build,
inventory, empty-state contrast, File menu and covered-document tests
passed. The new keyboard case failed before reaching its second Library
presentation. The local source was selected but the search field was
empty after reverse traversal, so Return did not reopen the intended
row. Native keyboard behavior remains unverified pending correction.

```sh
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibraryAndContinueInTheWindow'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryWindowTests|LibraryKeyboardTests|ReaderControlsTests|ContinueReadingTests|LibraryBrowsingTests|PrivateSceneTests|privateLibraryClears|privateLibraryManages|privateLinkedLibrary|ReaderSceneTests|ReaderWindowTests|WindowDestinationTests|ResumeSceneTests'
for replay in local-restart linked-refresh linked-storage private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
scripts/verify ui LibraryTests
```

## 28 December 2026 · M4 · native keyboard round trip

The failed window case at `63f882f` showed a selected source, empty
search and no opened document. Reproduced the reverse traversal failure
in the hosted event test by sending AppKit's back-tab character instead
of a forward tab plus Shift. Handle either representation. The native
list exposes outline rows, so query those directly and require the
search value and each arrow-key selection as well as the final result.

The focused native retest passed in 52.6 s
(`.build/WindowTests/Runs/tmp85jj6y12/focused.xcresult`). The full
Library class passed four of four in 102.0 s
(`.build/WindowTests/Runs/tmpb86o20s2/ordinary.xcresult`). This includes
Escape from Forget, page preservation, focus after reordering, title
restoration and the sort menu. The native case uses saved local PDFs.
The controlled-publisher hosted case uses the duplicate linked manuals.
Also passed 52 tests (22 + 30), strict format and seven scenarios.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryKeyboardTests|LibraryWindowTests|LibraryBrowsingTests|LibraryLayoutTests|FieldEditorTests|privateLibraryClears|privateLinkedLibrary|LinkedListTests|LibraryChangesTests'
for replay in local-restart linked-refresh linked-online linked-storage offline-version private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
scripts/verify ui LibraryTests/testLibraryKeyboardReturnFollowsTheDocumentAcrossReadingAndSorting
scripts/verify ui LibraryTests
```

## 28 December 2026 · M4 · window toolbar labels

The first ordinary window check failed eight label-width assertions.
With icons and text on both Open controls AppKit moved a control into
overflow at 480 pt. Text alone fits in ordinary windows. The private
fixture also has Lock Now and a longer title. Its new noncapturing
check failed with both titles, so keep both icons, labels for assistive
technology and shortcut help there. Storage has its text and icon at
both sizes. Wait for AppKit's visible toolbar items to settle on entry.

Inspected both appearances of both windows at 480 and 880 pt. All
eight fresh captures matched the inspected final layout byte for byte.
Passed 44 tests (37 + 4 + 3), strict format and five scenarios. The
Welcome class passed including both audits before the label change.
Afterwards the focused Library and Welcome native checks passed
(`tmp_cqy5sv6` and `tmpe282g1nx` in the WindowTests runs).

```sh
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibraryAndContinueInTheWindow'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryWindowTests|LibraryKeyboardTests|ReaderControlsTests|ContinueReadingTests|LibraryBrowsingTests|PrivateSceneTests|privateLibraryClears|privateLibraryManages|privateLinkedLibrary|ReaderSceneTests|ReaderWindowTests|WindowDestinationTests|ResumeSceneTests|privateReader|PrivateWindowsTests'
for replay in local-restart linked-refresh linked-storage private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
scripts/verify ui WelcomeTests
scripts/verify ui LibraryTests/testLibraryCoversCurrentReadingAndReopensTheSavedPDF
scripts/verify ui WelcomeTests/testWelcomeInBothAppearances
```

## 28 December 2026 · M4 · accessible sort menu

The SwiftUI menu returned its name twice and failed the new exact
label assertion at all six sizes and appearances. Removing the
redundant label fixed the name, but a full native audit still reported
a missing action for the pop-up in Light and Dark. An AppKit pop-up
keeps the existing command and supplies the native menu actions.
The audit now accepts the menu.

An AppKit cell in a hidden window does not report focus as a SwiftUI
element does. The hosted check requires that the exact cell in the
accessibility tree belongs to the window's first responder in both
directions. The native keyboard case now opens the menu with Space,
closes it with Escape, returns to search using Shift-Tab and retains
the existing mouse and reorder checks. Passed in 54.7 s at
`tmptob44m6b/focused.xcresult`. Passed 50 related tests, seven
scenarios, strict format and the ordinary toolbar previews. Inspected
the menu in both appearances at 480 and 880 pt.

The new populated-screen audit remains under investigation. Its
Dark title and location-dependent text findings are separate from
the sort action. No audit exceptions have been made.

```sh
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibraryAndContinueInTheWindow'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneCollectionLayout|LibraryKeyboardTests|ordinarySceneLibrary|LibraryActionTests|LibraryBrowsingTests|LibraryLayoutTests|LinkedListTests|LibraryChangesTests|privateLinkedLibrary|privateLibraryClears'
for replay in local-restart linked-refresh linked-online linked-storage offline-version private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
scripts/verify ui LibraryTests/testLibraryKeyboardReturnFollowsTheDocumentAcrossReadingAndSorting
```

## 28 December 2026 · M4 · window comparisons

Kept the original inline tests. Also exercised the real, bridged
toolbar while locating a missing local file and returning to the
filtered duplicate manuals. Included a 1200 × 900 content area for
both screens. Asserted the actual action frames, settled row heights,
focused identity, saved pages and the paused pin in the wide list.
The two compact paths still finish at four controlled publisher requests.

Three preview tests and eight related checks passed. Inspected both
appearances at all three widths and the two compact states. All 20
final ordinary PNGs matched the inspected layouts. Strict format and
five scenarios passed. The visible UITest fixture also confirmed that
AppKit adds 52 pt above the 480 × 420 minimum content area on this
system. A later diagnostic resize missed the requested width by a few
points and one repeated diagnostic hit the one-minute XCTest limit.
Neither is counted as a pass. These experiments are separate from
the hidden synthetic window checks here.

```sh
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibraryAndContinueInTheWindow|ordinarySceneKeepsTheEntireMixedList|ordinarySceneLibraryReturnsToTheSameManual'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibraryAndContinueInTheWindow|ordinarySceneKeepsTheEntireMixedList|ordinarySceneLibraryReturnsToTheSameManual|ordinarySceneLinkedLibrary|ordinarySceneLibraryToolbarHides|ordinarySceneLibrarySearchMatchesHosts'
for replay in local-restart linked-refresh linked-storage private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
```

## 28 December 2026 · M4 · populated native accessibility audits

The new runner control first caught the missing audit stage. The
new audit used a real ordinary window, consent for two disposable
PDFs, a cold launch, both appearances and both populated screens.
It initially identified the sort action recorded above, transient
hover help, the Availability heading and the native toolbar title.
Moving only the UITest window changed some findings. The title still
failed at minimum and ordinary widths even though a tight sample
on the initial Dark screenshots measured at least 9.78:1. Alternate
AppKit toolbar styles and backgrounds did not fix that. The exact
cause of the mismatch is unconfirmed. Recorded the failed results
locally, including `tmpszcdmk3m`, `tmp69z3dx36` and `tmpfw18ohwt`.

On macOS 26+ the ordinary toolbar now groups the actual app icon
and a semibold text label, keeping one accessible title and its
window name. Use native spacing and retain the standard title on
earlier systems, private windows and in the Reader. Use body-size
column headings with header traits. The hosted runner's icon is a
placeholder. Inspected both appearances in the running app and
in compact ordinary previews.

Full audits passed twice (`tmpjy7ge23_`, then `tmpb8fsit79`
after removing diagnostic code, 32.1 s). No exclusions, audit
handlers, launch flags or placement changes were added to the app.
The test moves the pointer over blank space before auditing, checks
for one title and measures title, instruction and column contrast
directly. The separate hover audit stays in the inventory.
Passed 58 tests, three preview cases, five driver runs, five runner
controls, strict formatting and Markdown checks.

```sh
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibraryAndContinueInTheWindow|ordinarySceneKeepsTheEntireMixedList|ordinarySceneLibraryReturnsToTheSameManual'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryWindowTests|LibraryKeyboardTests|ReaderControlsTests|ContinueReadingTests|LibraryBrowsingTests|PrivateSceneTests|privateLibraryClears|privateLibraryManages|privateLinkedLibrary|ReaderSceneTests|ReaderWindowTests|WindowDestinationTests|ResumeSceneTests|privateReader|PrivateWindowsTests|ordinarySceneCollectionLayout|LibraryAvailabilityTests|ordinarySceneLibrary|LinkEntrySceneTests'
for replay in local-restart linked-refresh linked-storage private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
scripts/verify ui LibraryTests/testLibraryAndContinueReadingAccessibility
scripts/verify ui WelcomeTests/testWelcomeAccessibility
python3 Tests/Checks/window_tests.py
python3 scripts/check-markdown.py
```

## 28 December 2026 · M4 · superseding a slow open

The second keyboard review raised a retained interaction regression.
The Resume worker reproduced it for both a local choice and a
restricted link while an unrelated coordinated file read was held.
All four outcome assertions failed before the change. Route current,
authorized Welcome choices through the existing cancellation or
deferral logic in open. Preserve the Library guard. The protected
publisher decision remains explicit and the request count stays one.

Reviewed and integrated the isolated step `88d9e64`. Both arguments
and 101 affected tests passed in isolation with strict format and four
scenarios. Restricted sandbox runs of SwiftPM and local-restart needed
the isolated rerun. Passed 74 tests (4 + 70) and five scenarios on
this branch.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'continueReadingSupersedesASlowFileOpen|LinkedListTests|OpeningNavigationTests|ReaderWindowTests|ReaderReconnectTests|ReaderLinkTests|FileDropTests|ResumeSceneTests'
for replay in local-restart linked-refresh linked-storage private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'continueReadingSupersedesASlowFileOpenWithoutContactingThePublisher'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LinkedListTests|LibraryChangesTests|ReaderRequestTests|ReaderWindowTests|ReaderRestorationTests|ReaderRetentionTests|OpeningNavigationTests|ReaderLinkTests|ReaderReconnectTests|FileDropTests|LocalReviewTests|SavedReviewTests|continueReading|readerLibrary|readerRestore|abandonedOpens|libraryEntryDiscloses|stoppingAnOpeningTransfer'
```

## 28 December 2026 · M4 · Missing downloads after inspection

The second workflow review identified a stale offline claim after a previously verified body disappeared. Deleting and corrupting the synthetic download both reproduced retained artwork and a stale pinned label after Resume reached recovery. On a missing or corrupt reopen, invalidate the linked document under the current grant and let observers recheck it. Keep an already-open passage in place. Both hosted variants now show Connection required, Pin paused, the publisher and recovery controls, with no second publisher request or stale page coordinates. Inspected both 480 × 420 appearances. The affected 14 + 58 + 14 tests and seven replays passed.

```sh
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibraryDropsAnOfflineClaim'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryAvailabilityTests|ordinarySceneLibraryDropsAnOfflineClaim|libraryShowsTimeLimited|LibraryPreviewTests|LinkedListTests|LibraryChangesTests|RememberedLinkTests|privateLinkedLibrary|privateLibraryManages|ReaderReconnectTests|SavedReviewTests|SavedLinkSceneTests|ordinarySceneLibraryReconnects|opening.*Saved|OfflineTests|WindowLinkTests'
for replay in local-restart linked-refresh linked-online linked-storage offline-version private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
```

## 28 December 2026 · M4 · Keyboard retry

The second accessibility review found that keyboard traversal bypassed Try Again when one source failed. The isolated regression in `d5c52af` first showed skipped Tab and Shift-Tab stops, then missing Space activation and finally inadequate focus indication. The native hosted field and table now traverse Sort, Try Again and the remaining PDFs in order. Space restores the list and the previously selected local document after reordering, or the unchanged query in search if there are no matches. Checked all three focused states in Light and Dark at 480 and 880 points. The worker's broader 33 ordinary tests passed. The integrated branch passed both fresh preview tests, 13 affected hosted tests and seven replays. Native keyboard and full integration runs follow.

```sh
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibraryKeyboardRetriesPartialListingsAndRefocusesResults|ordinarySceneLibrarySeparatesPartialListingsFromNoSearchResultsAndRetries'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryKeyboardTests|LibraryAvailabilityTests|privateLibraryClearsTheNative|ordinarySceneLibraryKeeps|ordinarySceneLibraryKeyboard|ordinarySceneLibrarySeparatesPartial|ordinarySceneLibraryAndContinueInTheWindow|ordinarySceneLibraryReturnsToTheSameManual|ordinarySceneLibraryDropsAnOfflineClaim'
for replay in local-restart linked-refresh linked-online linked-storage offline-version private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
```

## 28 December 2026 · M4 · Rereading unaffected visible rows

The second workflow review prompted a counter check. Before the fix a peer pin reread every visible PDF. Local changes and reading-order notifications also discarded unrelated inspections. Preserve the inspection only under the same authorization, live store generation, body, policy, revision, freshness and matching metadata. Continue relisting the lightweight catalog. A newer pin racing an explicit reload originally reused the previous inspection, so the winning refresh now honors the pending full check. Expiry still withdraws the artwork. The isolated change `64c5bda` passed 91 affected tests. The identical integrated patch passed 36 + 49 + 9 tests and seven scenarios, including one body read for one visible pin, private reauthorization without capture and both missing-body failures.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibraryReadsOnlyBodiesInTheViewportAndFollowsScrolling|linkedListWithdrawsTheInspectedRowBeforeAnAsynchronousReload|linkedListRechecksAnExpiredRowWhenAnotherLinkChanges|navigationUpdatesMixedRecentsAcrossWindowsOnlyAfterIntentionalMovement|ordinarySceneLibraryDropsAnOfflineClaim|LibraryPreviewTests|RememberedLinkTests|LinkedListTests|LibraryChangesTests|privateLinkedLibrary|privateLibraryManages|LibraryAvailabilityTests|LibraryBrowsingTests|LibraryRevisionTests|LinkedLibrarySceneTests|LinkManagementSceneTests|LibraryStorageSceneTests|ContinueReadingTests|ResumeSceneTests|SavedLinkSceneTests|ordinarySceneLibrarySearchMatches|privateLibraryClearsTheNative|LocalReviewTests|ReaderRetentionTests'
for replay in local-restart linked-refresh linked-online linked-storage offline-version private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
```

## 28 December 2026 · M4 · Retention and failed verification

The second accessibility review found a pin conveyed only by a decorative icon when verifications were old or a later check failed. The new hosted test reproduced eight missing pin descriptions across the two screens, two appearances and two check outcomes. Use the same status title and detail for visible and spoken information. Keep the date, failure reason, schedule and paused pin distinction. Inspected both compact pairs with a failed check and verified live unpinning, with no unsolicited request. The focused case, 17 + 2 related tests and seven replays passed. The assertions cover accessible values. Spoken VoiceOver interaction remains manual.

```sh
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibraryNamesAStaleOrFailedOfflinePin'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibraryNamesAStaleOrFailedOfflinePin|ordinarySceneLibraryExplainsAFailedCheck|ordinarySceneLinkManagementSeparates|ordinarySceneLinkedLibrary|ordinarySceneContinuesLinked|ordinarySceneLibraryDropsAnOfflineClaim|libraryShowsTimeLimited|ordinarySceneFeaturesTheSaved|ordinarySceneLibraryReconnects|ordinarySceneOnlineUpdateTakesNoAction|ordinarySceneLibraryKeeps|privateLinkedLibrary|privateLibraryManages|LinkStatusTests'
for replay in local-restart linked-refresh linked-online linked-storage offline-version private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
```

## 28 December 2026 · M4 · Combined recovery and candidate at minimum height

The second visual review identified a narrow status line with an older offline copy, an online-only update and inline recovery. The first 480 × 420 renders showed an ellipsis in both the timestamp and update label even though the accessible value was complete. A separate pixel assertion failed in Light and Dark. Reserve the line below Resume saved copy for the update when the available height is short. Both complete labels, host, saved page, four documents, open commands and recovery controls now fit. Resume reopened the correct copy at page two without another request. Inspected both appearances, including ordinary recovery and the same update without a banner. The three preview tests, 19 + 27 related tests and seven scenarios passed.

```sh
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibraryKeepsTheSavedCopyAndOnlineUpdateLegibleDuringRecovery|ordinarySceneOnlineUpdateTakesNoAction|ordinarySceneKeepsTheEntireMixedList'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ContinueReadingTests|ResumeSceneTests|SavedLinkSceneTests|LibraryRevisionTests|ordinarySceneKeepsTheEntireMixedList|ordinarySceneLibraryKeepsTheSavedCopy|ordinarySceneOnlineUpdateTakesNoAction|ordinarySceneOnlineWithdrawal|privateLinkedLibrary|privateLibraryManages|ReaderReconnectTests|SavedReviewTests'
for replay in local-restart linked-refresh linked-online linked-storage offline-version private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
```

## 28 December 2026 · M4 · Duplicate titles at the sidebar threshold

The visual review highlighted a fixed-width date competing with publisher recognition. At 820 points the Station Manual pair with different middle host labels rendered identical text. A direct comparison of pixels on the two subtitle lines failed in both appearances. Ordinary tooltips also lacked the host on both surfaces. Drop the date in the visible subtitle when the complete pair no longer fits. Keep the date in the accessible description and add only the safe host below the ordinary document name in help. Private help stays disabled. Both hostnames now fit in the two threshold renders. Inspected mixed and compact screens too. The three preview tests, 17 + 27 + 5 related tests and seven scenarios passed.

```sh
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibraryKeepsThePublisherAheadOfTheDateForIdenticalManuals|ordinarySceneLibraryDisplaysTheMixedCollection|ordinarySceneFeaturesTheSavedAlmanac'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryBrowsingTests|ordinarySceneLibraryKeepsThePublisher|ordinarySceneLibraryAndContinueInTheWindow|ordinarySceneCollectionLayout|ordinarySceneKeepsTheEntireMixedList|ordinarySceneLibraryReturnsToTheSameManual|ordinarySceneContinuesLinked|ordinarySceneFeaturesTheSaved|ResumeSceneTests|privateLinkedLibrary|privateLibraryManages|privateLibraryClearsTheNative|ordinarySceneLibraryReadsOnlyBodiesInTheViewport|LinkedListTests|LibraryPreviewTests'
for replay in local-restart linked-refresh linked-online linked-storage offline-version private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
```

## 28 December 2026 · M4 · Keyboard recovery for every listing state

Further checks reproduced missed Shift-Tab from the unavailable state at 480 points, a missed forward stop from the sidebar at 880 points and skipped Show All PDFs at both widths. The follow-up in `db42be5` shares a focus and Space activation implementation across retry and reset. Only currently displayed actions take a stop. A successful retry focuses the remaining results or search. Reset clears the query and filter and leaves a concurrent listing warning intact. Combined both independently appended regression cases in LibraryAvailabilityTests. All six fresh hosted previews passed. Inspected both appearances, including storage unavailable and zero matches alongside partial recovery. The worker's broader run passed 35 tests. The integrated branch passed 13 + 32 tests and seven replays.

```sh
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibraryKeyboardRetriesUnavailableStorage|ordinarySceneLibraryKeyboardShowsAllPDFsAfterNoMatches|ordinarySceneLibraryKeyboardRetriesPartialListingsAndRefocusesResults|ordinarySceneLibrarySeparatesPartialListingsFromNoSearchResultsAndRetries|ordinarySceneLibraryRetriesStorageAndKeepsItsHeaderFixed|ordinarySceneLibrarySearchMatchesHostsAndKeepsNoMatchesDistinctFromEmpty'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibraryKeyboard|ordinarySceneLibraryReturnsToTheSameManual|ordinarySceneLibraryKeepsThePublisher|ordinarySceneLibraryDropsAnOfflineClaim|libraryWaitsForBothListings|ordinarySceneLibraryAndContinueInTheWindow|privateLibraryClearsTheNative|privateLibraryManages|privateLinkedLibrary|LibrarySearchTests|LinkedListTests|LibraryChangesTests'
for replay in local-restart linked-refresh linked-online linked-storage offline-version private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
```

## 28 December 2026 · M4 · Focused replay

The control for a new Library scene failed on the unknown command before registration. Both modes now use the same three ordinary hosted cases. Preview checks twenty fresh files in both appearances for both surfaces at 480 × 420, 880 × 720 and 1200 × 900 content sizes and for compact recovery and keyboard return. The frame images include the toolbar in addition to that size. All three Python controls passed, including suppressing the entire set when the Dark window return was missing. The real preview and assertion-only runs passed three tests each. Inspected all twenty images. The separate post-integration LibraryTests invocation returned 75 at the desktop guard before launch. The display was unavailable. The final native run remains pending.

```sh
python3 Tests/Checks/ui.py
scripts/ui preview library
scripts/ui test library
scripts/verify ui LibraryTests
```

## 28 December 2026 · M4 · Ordinary window frames

The first ordinary frames inherited the SwiftPM host's generic blue folder in both the title bar and empty state. The isolated test host now loads the project's raster fallback once from the checkout. The app still uses its own bundled icon. The dual-surface and empty previews passed, then all five focused commands passed (eight tests, 48 new images reviewed in both appearances). Local restart, reader and refresh scenarios passed. The inactive native toolbars remain dimmed in hosted frames. Keep the active ordinary app screenshots alongside them.

```sh
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibraryAndContinueInTheWindow|ordinarySceneExplainsOptIn'
for replay in local-restart reader-smoke linked-refresh; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
for scene in library reader open-url find bookmarks; do scripts/ui preview "$scene" || exit 1; done
```

## 28 December 2026 · M4 · Reader and verification guidance

Documented the Library shortcut and local consent, default revision and preview boundaries, and manual keyboard and accessibility checks. Updated the M4 scope without changing a release gate. All four Markdown controls and 332 local links passed. The ordinary review set at `fbe4ad1` passed 39 tests and emitted 170 images in a fresh directory, separate from private assertions. The independent review and broad integration lanes are in progress.

```sh
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibrary|ordinarySceneCollectionLayout|ordinarySceneFeaturesTheSaved|ordinarySceneKeepsTheEntireMixedList|ordinarySceneExplainsOptIn|ordinarySceneContinueReading|ordinarySceneContinuesLinked|ordinarySceneLinkedLibrary|ordinarySceneSavedLinkNames|ordinarySceneLinkManagementSeparates|ordinarySceneOnlineWithdrawal|ordinarySceneOnlineUpdateTakesNoAction'
python3 Tests/Checks/markdown.py
python3 scripts/check-markdown.py
```

## 28 December 2026 · M4 · Search prompt contrast

The complete core run for the code at `fbe4ad1` passed 156 + 147 + 433 + 3 Swift tests, 24 driver contract checks and 41 support checks. The final visual review found a Light search prompt below the text threshold in the active app. Rechecking the original ordinary screenshot with the project's profile-aware textContrast measured 3.949:1 in Light and 6.033:1 in Dark. Six hosted placeholder ink assertions also failed before the change. Use adaptive secondary text for the attributed placeholder and label color for Increase Contrast. Preserve the same search field, editor and accessible name. The new native check samples the text without the magnifier or bezel. The focused hosted pair and 23 related tests passed, including live field focus, lock, right-to-left layout and Increase Contrast. Reviewed both appearances. Four replays and build-for-testing passed. The focused native retry returned 75 at the desktop guard. Final active-window measurement remains pending.

```sh
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneCollectionLayoutInBothDirectionsAndIncreasedContrast|ordinarySceneLibraryAndContinueInTheWindow'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryLayoutTests|ordinarySceneLibraryAndContinueInTheWindow|ordinarySceneLibrarySearchMatches|privateLibraryClearsTheNative|ordinarySceneLibraryKeyboard|ordinarySceneLibraryReturnsToTheSameManual|ordinarySceneLibraryToolbarHides|privateLinkedLibrary|LibrarySearchTests|FieldEditorTests'
for replay in local-restart linked-refresh private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
scripts/verify ui LibraryTests/testLibraryAndContinueReadingAccessibility
xcodebuild -project Unbound.xcodeproj -scheme Unbound -destination platform=macOS,arch=arm64 -derivedDataPath .build/DerivedData build-for-testing -testPlan Ordinary
scripts/verify core
```

## 28 December 2026 · M4 · Primary control contrast

The independent visual review measured the standard Dark button below 3:1 against the active window. A leading-padding ink check reproduced this at all three hosted sizes. The control now uses an adaptive violet fill alongside the existing Increase Contrast outline. A profile-aware sample from the 480 × 420 Dark render changed from 2.407:1 to 3.531:1 across its edge and measured 4.721:1 for the white label. Light retained 6.927:1. Assertions check at least 3:1 for the fill and 4.5:1 for the content at all three sizes. Reviewed standard and compact recovery in Light and Dark. Three focused previews, 16 related tests and four scenarios passed. Active-window confirmation follows when available.

```sh
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneFeaturesTheSavedAlmanacAndDistinguishesIdenticalManuals|ordinarySceneCollectionLayoutInBothDirectionsAndIncreasedContrast|ordinarySceneKeepsTheEntireMixedList'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneFeaturesTheSavedAlmanac|ordinarySceneKeepsTheEntireMixedList|ordinarySceneLibraryAndContinueInTheWindow|ordinarySceneLibraryKeepsTheSavedCopy|ordinarySceneCollectionLayout|ordinarySceneContinueReadingWindow|ordinarySceneOnlineUpdateTakesNoAction|ordinarySceneLibraryKeepsTheDeferred|ordinarySceneLibraryReconnects|ordinarySceneLibraryNamesAStaleOrFailed|privateLinkedLibrary|privateLibraryManages|ResumeSceneTests'
for replay in local-restart linked-refresh private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
```

## 28 December 2026 · M4 · Rollback after a withdrawal

The final workflow review noted that a restricted publisher revision could become a spurious online-only update after rollback. Reproduced by accepting B, receiving an identical no-store response for B, then returning to A. Reader had no pending change, while the list inferred one from the publisher policy alone. Use the same stored update eligibility as Reader and the existing explicit online-change marker. Preserve the revision, offline passage, policy and Reader decisions. After a later change the legitimate online offer appears again. The new regression, 12 + 54 + 47 related tests and eight scenarios passed.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'RollbackTests|RememberedLinkTests|OnlineCheckTests|OnlineOpeningTests|PolicyRevocationTests|PolicyJournalTests|PublisherRefreshTests|RevisionActivationTests|SavedReviewTests|SavedLinkSceneTests|LibraryRevisionTests|ordinarySceneLibraryKeepsTheDeferred|ordinarySceneLibraryKeepsTheSavedCopy|ordinarySceneOnlineWithdrawal|ordinarySceneOnlineUpdateTakesNoAction|ordinarySceneSavedLinkNames|ordinaryScenePreviousVersions|WindowLinkTests|ReaderReconnectTests|LinkedListTests|LibraryPreviewTests'
for replay in local-restart linked-refresh linked-online linked-storage offline-version private-lock reader-smoke linked-schedule; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'rollbackAfterAnIdenticalWithdrawalKeepsTheListingInSyncWithReaderChoices'
```

## 28 December 2026 · M4 · Removal during a listing

The final workflow review identified loss of all local results on a concurrent removal. Reproduced under the existing publication pause with a real second window. The cold listing discarded both files and the renewed grant case retained an unusable old name. The isolated patch `5506e59` retains valid rows from the pending listing after Forget revokes the single affected lifetime. Superseding loads and session revocation still discard the entire stale result. The integrated patch passed 3 + 53 + 8 tests and seven replays including protected controls without capture.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryChangesTests|ReaderRetentionTests|LocalReviewTests|FileRemovalTests|RelinkTests|LibraryPreviewTests|LinkedListTests|libraryWaitsForBothListings|ordinarySceneLibrarySeparatesPartialListings|ordinarySceneLibraryReadsOnlyBodiesInTheViewportAndFollowsScrolling'
for replay in local-restart linked-refresh linked-online linked-storage offline-version private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
```

## 28 December 2026 · M4 · Focused progress racing publication

A leading-row refresh could publish a newer page before an older full listing completed. The old listing then replaced the saved page and last-read time. Reproduced eight incorrect values in the protected fixture, across local and linked PDFs and explicit and notification-driven reloads. The isolated patch `a415283` coalesces an overlapping move through a newer listing. It retains the one-row update when no older result can overwrite it. Check the listing identity and lifetime at publication. The integrated patch passed 23 + 54 + 19 tests and seven replays. The protected assertions ran without capture.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryChangesTests|ReaderRetentionTests|LocalReviewTests|FileRemovalTests|RelinkTests|LibraryPreviewTests|LinkedListTests|libraryWaitsForBothListings|ordinarySceneLibrarySeparatesPartialListings|ordinarySceneLibraryReadsOnlyBodiesInTheViewportAndFollowsScrolling|RememberedLinkTests|WindowProgressTests|LibraryRevisionTests|LibraryBrowsingTests|ContinueReadingTests|ResumeSceneTests|privateLinkedLibrary|privateLibraryManages|ReaderProgressTests|LinkedLibrarySceneTests'
for replay in local-restart linked-refresh linked-online linked-storage offline-version private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
```

## 28 December 2026 · M4 · Cancellation behind an active draw

The independent workflow review found a second window could take protected PDF bytes while the first was drawing. The new isolated regression observed all four premature reads and two late completions. Step `57e3725` admits one preview before opening the body. Local and linked waiters withdraw on task cancellation or permit revocation without waiting for Core Graphics. The active synchronous draw still runs to completion with existing authorization and cancellation checks before returning an image. An authorized successor reads once. No new storage or persistent cache.

Integrated run passed 20 + 51 + 16 tests and seven replays. The held-renderer cases for lock and cancellation ran without capture. The first command below is the original red replay.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryPreviewTests|LinkedListTests|LibraryChangesTests|RememberedLinkTests|privateLinkedLibrary|privateLibraryManages|privateLibraryClears|LocalReviewTests|LibraryAvailabilityTests|ordinarySceneLibraryReadsOnlyBodiesInTheViewportAndFollowsScrolling|LibraryRevisionTests|ContinueReadingTests|ResumeSceneTests|ReaderRetentionTests|SessionPermitTests|WindowProtectionTests'
for replay in local-restart linked-refresh linked-online linked-storage offline-version private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
scripts/test-swift -Xswiftc -warnings-as-errors --no-parallel --filter libraryPreviewAbandonsQueuedPrivateWorkBeforeTakingBytes
```

## 28 December 2026 · M4 · Announce restored results without background chatter

The accessibility reviewer reproduced a missing count after clearing the final filter. The new tests in `58b4c8f` first observed only “0 results” on both paths. Clearing the query or activating Show All PDFs now posts “6 PDFs” after that message. Reopening a window, changing a listing in the background or dismissing the panel during the feedback delay stays quiet. Only the localized count reaches the announcement callback. Live VoiceOver speech remains a manual gate. The integrated patch passed 13 + 34 tests and seven replays.

Correction to the preceding checkpoint — the original red renderer replay is its last command, the one using `--no-parallel`.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibraryAnnouncesTheRestoredCountAfterClearingFilters|ordinarySceneLibraryKeepsRestoredAndBackgroundCountsQuiet|ordinarySceneLibraryKeyboard|ordinarySceneLibraryReturnsToTheSameManual|ordinarySceneLibraryRestoresTheScrolledSelection|ordinarySceneLibrarySearchMatches|privateLibraryClearsTheNative|privateLibraryManages|privateLinkedLibrary|LinkedListTests|LibraryChangesTests'
for replay in local-restart linked-refresh linked-online linked-storage offline-version private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
```

## 28 December 2026 · M4 · Initial results, integrated review and visual comparison

At `4832579` the app lane passed Debug, DevRelease, Ordinary test build, the isolated UITest launch, raster build, local archive inspection and 4 + 3 + 10 checks. No Release launch. The synthetic review set `75335eb0-1e07-4616-a87e-c6d828857f99` passed 41 tests and produced 170 ordinary images. Independent visual review after the contrast and layout corrections found no new defects across Light, Dark, the compact recovery and keyboard return, narrow update labels, wide windows, RTL and Increase Contrast. Our window captures are inactive. The existing app minimum is 480 × 420 of content, with a 52 pt native toolbar above. Content-only captures also cover exactly 480 × 420. The Library and Welcome classes and unfiltered UI command each stopped at the display guard (75) after the app lane. Keep final native and spoken checks pending.

A separate integration reviewer identified an older cold listing clearing the loading state while a newer one still owned one or both sources. Three overlaps reproduced 15 premature counts or loading transitions. A failing local refresh also gave a false zero. Each source now records its own publication or failure and resets on lock. Healthy links stay available after a failed local refresh. Both regressions and the affected suites passed 25 + 56 + 19 tests with seven replays. Next exercise the review findings on paused rows behind active rendering and announcements on return from a failed source.

```sh
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibrary|ordinarySceneCollectionLayout|ordinarySceneFeaturesTheSaved|ordinarySceneKeepsTheEntireMixedList|ordinarySceneExplainsOptIn|ordinarySceneContinueReading|ordinarySceneContinuesLinked|ordinarySceneLinkedLibrary|ordinarySceneSavedLinkNames|ordinarySceneLinkManagementSeparates|ordinarySceneOnlineWithdrawal|ordinarySceneOnlineUpdateTakesNoAction'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LinkedListTests|LibraryChangesTests|LibraryAvailabilityTests|privateLinkedLibrary|privateLibraryManages|privateLibraryClears|LocalReviewTests|FileRemovalTests|RelinkTests|LibraryBrowsingTests|LibraryKeyboardTests|ReaderRetentionTests|WindowProtectionTests|ReaderProgressTests|ResumeSceneTests|RememberedFileTests|WindowProgressTests'
for replay in local-restart linked-refresh linked-online linked-storage offline-version private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
scripts/verify ui LibraryTests
scripts/verify ui WelcomeTests
scripts/verify app
scripts/verify ui
```

## 28 December 2026 · M4 · Paused pins during artwork rendering

The integration review identified a processing delay for a row that was never going to produce artwork. Holding an unrelated cover at the post-draw checkpoint first timed out both the same-window and second-window expired-pin checks. The listing can now suggest a status-only check outside both drawing queues. The store verifies the permit, current default and reuse policy as before. If the record is eligible at inspection, it still waits and rechecks before reading the body. Updated the architecture notes.

Passed 23 + 46 + 16 tests, including no queued draw or byte read for the paused row, and seven replays. The synthetic publishers recorded only the two authorized opens. The last command was the initial red replay.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LinkedListTests|LibraryPreviewTests|RememberedLinkTests|LibraryChangesTests|privateLinkedLibrary|privateLibraryManages|privateLibraryClears|LocalReviewTests|LibraryAvailabilityTests|ordinarySceneLibraryReadsOnlyBodiesInTheViewportAndFollowsScrolling|LibraryRevisionTests|LinkedLibrarySceneTests|ContinueReadingTests|SessionPermitTests|WindowProtectionTests'
for replay in local-restart linked-refresh linked-online linked-storage offline-version private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
scripts/test-swift -Xswiftc -warnings-as-errors --no-parallel --filter linkedListReportsExpiredPinsWithoutWaitingForArtwork
```

## 28 December 2026 · M4 · Return to a count after loading or failure

The integration reviewer found that observing filters only while the footer was visible lost requests. Reproduced both missing announcements after typing during cold loading and returning from an unavailable source. Listen on the persistent listing, debounce the pending request and actual result text together, then consume the request. The transient ID contains no search or document text. Initial and passive changes remain quiet.

The hosted callback now receives “2 results” and “4 results” once in the respective cases. Passed 23 + 37 tests, seven replays and three focused scenes. Inspected all 20 new Light and Dark previews in `93c1b9aa-d0eb-46d9-a6b7-86b0bb3128da`. All 20 matched the independent visual review byte for byte. LibraryTests again stopped at the display guard (75). Live VoiceOver and the final native suite remain pending.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryAvailabilityTests|LibraryKeyboardTests|LibraryBrowsingTests|LibraryWindowTests|privateLinkedLibrary|privateLibraryManages|privateLibraryClears|LinkedListTests|LibraryChangesTests|ordinarySceneLibrarySearchMatches|ordinarySceneLibraryReturnsToTheSameManual|ordinarySceneLibraryRestoresTheScrolledSelection'
for replay in local-restart linked-refresh linked-online linked-storage offline-version private-lock reader-smoke; do .build/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
scripts/verify ui LibraryTests
scripts/ui preview library
```

## 28 December 2026 · M4 · Integration at `faf21ba`

On macOS 27.3 (26C62), arm64, Xcode 27.3 (27C47), the core lane passed 749 Swift tests (159 + 152 + 435 + 3), 24 driver tests and 41 supporting checks. This includes strict format, warnings as errors, redaction controls, the 24-PDF visible-row check, duplicate-title keyboard return, failed and restored availability and protected tests without screenshots. The app lane passed Debug, DevRelease, Ordinary test build, profile isolation, 15 seconds of isolated UITest launch, raster fallback, Release archive inspection and 4 + 3 + 10 checks. The archived app excludes the driver, fixture adapters and all five new test PDFs. Only the UITest app launched. No installation or distribution signing.

The reviewed ordinary windows from `93c1b9aa-d0eb-46d9-a6b7-86b0bb3128da` match the full comparison set at `4832579`. Using the project's profile-aware `NSBitmapImageRep.textContrast()` on the prompt lettering inside the search field at 480 and 880 points yielded 7.570∶1 Light and 10.139∶1 Dark in both hosted windows. The corresponding pre-change renders measured 4.542∶1 and 6.754∶1. The original active Light reading was lower, so keep the new XCUITest measurement mandatory. The 480 pt Dark Resume control measured 3.531∶1 against the background and 4.721∶1 for the white content. In Light both samples measured 6.927∶1.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild -checkFirstLaunchStatus
scripts/verify core
scripts/verify app
python3 - <<'PY'
from pathlib import Path
root = Path('.build/Unbound.xcarchive/Products/Applications/Unbound.app/Contents')
samples = list(Path('Tests/UnboundSceneTests/LibrarySamples').glob('*.pdf'))
assert (root / 'MacOS/Unbound').is_file() and len(samples) == 5
excluded = [b'librarysamples', b'unboundscenetests', b'almanacs.example.com', b'count the ripples beneath the eastern pier']
excluded += [sample.name.lower().encode() for sample in samples]
art = [sample.read_bytes() for sample in samples]
for file in root.rglob('*'):
    assert all(term not in file.name.lower().encode() for term in excluded)
    if file.is_file():
        payload = file.read_bytes()
        lower = payload.lower()
        assert all(term not in lower for term in excluded)
        assert all(data not in payload for data in art)
print('All five synthetic PDFs and the scene fixture markers are absent from the archived app.')
PY
```

The optimized Swift package passed all 749 tests (159 + 152 + 435 + 3), all 24 driver tests and the ordinary reader-smoke allocation check with zero leaks. This runs the development driver and package tests, never the Release reader. The Xcode first-launch check passed. LibraryTests, WelcomeTests and the complete UI command each exited 75 before launch on the final code after the app lane. No audit markers or placement information exist for these guarded attempts. Earlier successful native checks are recorded separately above. Keep the final native suite, both sanitizers and manual checks open.

```sh
scripts/verify release
scripts/verify ui LibraryTests
scripts/verify ui WelcomeTests
scripts/verify ui
```

## 28 December 2026 · M4 · Reproduce all review images in a fresh checkout

Address Sanitizer passed all 749 tests (159 + 152 + 435 + 3) on the integrated code. In a separate detached checkout of `ae8ad9e` with no existing build products, the five test PDFs matched the handoff byte for byte. The 12 current and 12 target PNGs also matched the review packet. Strict lint and 332 local links passed.

The first clean set passed 42 tests. Of 170 ordinary captures, the two partial-Library images showed the Station Manuals still checking. A paused pin now resolves independently of artwork. Checking the page totals at the capture point failed four times, once for each manual and appearance. Wait for the actual status of all four visible links in both partial layouts and the filtered keyboard capture. Reuse the same collection check for native and embedded toolbar hosts. No sleep, weakened assertion or application change.

The complete corrected replay in `45b52f66-ed98-40af-b44d-d6d9e34fb2c8` passed 42 tests. All 170 images matched the independently reviewed set at `4832579` byte for byte. The five affected tests on the issue branch passed and their 38 ordinary images in `98f7c1b7-52cd-404f-9a1e-c92eb0f7f48a` matched those files. Inspected both appearances again, including partial recovery and keyboard focus. The isolated temporary checkout can now be removed.

```sh
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibrary|ordinarySceneCollectionLayout|ordinarySceneFeaturesTheSaved|ordinarySceneKeepsTheEntireMixedList|ordinarySceneExplainsOptIn|ordinarySceneContinueReading|ordinarySceneContinuesLinked|ordinarySceneLinkedLibrary|ordinarySceneSavedLinkNames|ordinarySceneLinkManagementSeparates|ordinarySceneOnlineWithdrawal|ordinarySceneOnlineUpdateTakesNoAction'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibrarySeparatesPartialListingsFromNoSearchResultsAndRetries'
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibrarySeparatesPartialListingsFromNoSearchResultsAndRetries|ordinarySceneLibraryKeyboardReachesFiltersSearchAndManagementFromDone|ordinarySceneLibraryDisplaysTheMixedCollectionAndTheOpenLandscapeCover|ordinarySceneCollectionLayoutInBothDirectionsAndIncreasedContrast|ordinarySceneLibraryShowsTheAuthorizedScanWithoutInventingASection'
scripts/verify address
```

## 28 December 2026 · M4 · Verification and handoff at `02f0a60`

Thread Sanitizer passed 749 Swift tests (159 + 152 + 435 + 3) on the integrated
code before the final test-only synchronization change. The five affected scene
tests at `02f0a60` passed again under optimization, Address Sanitizer and Thread
Sanitizer. The full core lane passed again with all 749 Swift tests, 24 driver
tests and 41 supporting checks. Strict format, warnings as errors, redaction
and 332 local links passed. The synthetic corpus reports are in
`.build/Quality/20261228T184312Z-thread-no0flvze.txt` and
`.build/Quality/20261228T184730Z-core-uv67nlxa.txt`.

Reviewed the cumulative history and diff against `da01d08`. Since the verified
app build at `faf21ba`, only three package scene test files and this log have
changed. The five synthetic PDFs remain test resources only. No added dependency,
persistent thumbnail store, schema change or relaxed gate. The renderer can
cancel queued jobs before obtaining PDF bytes. An active synchronous Core Graphics
draw must return before its result can be discarded. The post-draw checks for
revocation, replacement and cancellation remain required.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/verify thread
scripts/test-swift -c release -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibrarySeparatesPartialListingsFromNoSearchResultsAndRetries|ordinarySceneLibraryKeyboardReachesFiltersSearchAndManagementFromDone|ordinarySceneLibraryDisplaysTheMixedCollectionAndTheOpenLandscapeCover|ordinarySceneCollectionLayoutInBothDirectionsAndIncreasedContrast|ordinarySceneLibraryShowsTheAuthorizedScanWithoutInventingASection'
scripts/test-swift --scratch-path .build/sanitizer-address --sanitize address --filter 'ordinarySceneLibrarySeparatesPartialListingsFromNoSearchResultsAndRetries|ordinarySceneLibraryKeyboardReachesFiltersSearchAndManagementFromDone|ordinarySceneLibraryDisplaysTheMixedCollectionAndTheOpenLandscapeCover|ordinarySceneCollectionLayoutInBothDirectionsAndIncreasedContrast|ordinarySceneLibraryShowsTheAuthorizedScanWithoutInventingASection'
scripts/test-swift --scratch-path .build/sanitizer-thread --sanitize thread --filter 'ordinarySceneLibrarySeparatesPartialListingsFromNoSearchResultsAndRetries|ordinarySceneLibraryKeyboardReachesFiltersSearchAndManagementFromDone|ordinarySceneLibraryDisplaysTheMixedCollectionAndTheOpenLandscapeCover|ordinarySceneCollectionLayoutInBothDirectionsAndIncreasedContrast|ordinarySceneLibraryShowsTheAuthorizedScanWithoutInventingASection'
scripts/verify core
xcodebuild -checkFirstLaunchStatus
scripts/verify ui LibraryTests
scripts/verify ui WelcomeTests
scripts/verify ui
python3 scripts/check-markdown.py
git diff --stat faf21ba..HEAD
git diff --check da01d08..HEAD
git log --reverse --oneline da01d08..HEAD
```

Xcode first-launch configuration passed. All three native attempts at
`02f0a60` exited 75 before launch. The console was locked with the display
asleep and inactive. No first audit marker, placement or occlusion evidence
exists for these attempts. The earlier successful Welcome, Library keyboard
and two populated accessibility runs predate the final contrast changes.
On a free desktop rerun the two classes and full suite, including all four
audits and active-window contrast. Keep those checks pending.

The local `Unbound-Library-Review` gallery outside source control has 35 views.
The gallery check decoded all 200 images in WebKit, including 12 baseline and
12 target images, 170 final hosted renders and six earlier active-window images.
Inspected the gallery at 1370, 930 and 390 points. The active captures are
labeled separately. There are no private captures.

Next review the visuals and finish native and manual gates. Live VoiceOver,
Full Keyboard Access, physical Finder and Safari drops, desktop appearance and
lock changes, hardware authorization, macOS 14 and provisioned TLS remain
pending. No hosted CI, signing for distribution, personal profile access,
installation, upgrade, push, publication or GitHub changes.

## 28 December 2026 · M4 · Pre-merge review of `b16595f`

The independent PR review identified two actions that could override the state
shown by Library. The first fixture initially hit global recovery. Moved the
fault between a successful catalog check and the local listing to exercise the
partial failure. The first direct-open test then failed both count checks.
After `ef88a88`, opening an unrelated temporary document preserves the local
retry and the linked source until a successful listing. The 54 affected tests
(8 + 46) and three driver scenarios passed.

The second case failed for both local-first and linked-first cold listings.
The search delegate selected hidden rows on both arrow commands and opened
one on Return. The first corrected run passed the selection checks but exposed
a test racing the initial focus on Done. Wait for Done before editing and
assert both the query and the field editor survive publication. With the
loading guard removed the revised tests reproduced all six failures.
Restored the guard at `44bbc60`. Both affected groups passed (21 + 32).
Independent re-review found both findings resolved. No appearance changes.

The local app lane at `b16595f` passed again. The concurrent local core run
reported one failure in the unchanged synthetic private-removal test at
`DeviceAuthenticatorTests.swift` line 420. The other three test reports passed.
The test gives the initial drain 150 ms and waits at most two seconds to reach
the simulated key deletion. The filtered output does not identify which throw
occurred. Five separate focused runs passed with both arguments. An attempt to
specify repetitions on the Swift command line yielded no completed tests and
does not count. Keep the initial failure recorded. Rerun core separately from
the app build and verify both changed paths on the integrated revision.

The local UI guard returned 75 while locked and asleep. The
[manual Mac workflow](https://github.com/holmgr/unbound-pages/actions/runs/52363153638)
at `b16595f` selected UI. The core, app and UI jobs each received zero steps.
All three annotations attributed refusal to account billing or a spending limit.
No hosted test executed. Keep the full native suite pending for a free desktop.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift --scratch-path .build/pr42 -Xswiftc -warnings-as-errors --filter 'libraryKeepsLocalRetryAfterAnUnrelatedTemporaryOpen'
scripts/test-swift --scratch-path .build/pr42 -Xswiftc -warnings-as-errors --filter 'LinkedListTests|ReaderRetentionTests|LibraryChangesTests|ordinarySceneLibrarySeparatesPartialListingsFromNoSearchResultsAndRetries|SaveRecoveryTests|ResumeSceneTests'
scripts/test-swift --scratch-path .build/pr42 -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibraryAcceptsSearchButCannotOpenAnInvisibleResultDuringLoading|libraryWaitsForTheWinningColdListings'
scripts/test-swift --scratch-path .build/pr42 -Xswiftc -warnings-as-errors --filter 'LinkedListTests|LibraryKeyboardTests|LibraryAvailabilityTests|LibraryBrowsingTests|privateLibraryClearsTheNativeSearchImmediatelyAndRejectsLateEdits'
for replay in local-restart cold-restart private-lock; do .build/pr42/debug/unbound-driver run "$replay" --json >/dev/null || exit 1; done
for pass in 1 2 3 4 5; do scripts/test-swift --scratch-path .build/pr42 -Xswiftc -warnings-as-errors --filter 'privateRemovalFinishesCommittedCleanupWhenLockedDuringKeyDeletion' || exit 1; done
xcrun swift-format lint --strict Sources/UnboundRendering/ReaderWindow.swift Tests/UnboundRenderingTests/LinkedListTests.swift
xcrun swift-format lint --strict Sources/UnboundRendering/LibrarySearch.swift Tests/UnboundRenderingTests/LinkedListTests.swift Tests/UnboundSceneTests/LibraryKeyboardTests.swift
git diff --check da01d08..HEAD
scripts/verify app
scripts/verify core
scripts/verify ui
gh workflow run mac.yml --repo holmgr/unbound-pages --ref work/issue-42 -f ui=true -f extended=false
```

## 28 December 2026 · M4 · Integration for [PR 43](https://github.com/holmgr/unbound-pages/pull/43)

The PR head `d3e0847` contains the production and test code from `44bbc60`
plus the review log. GitHub's proposed merge `5db54bd` against `da01d08`
had the identical tree `baaea6a`. The two standard jobs in the
[automatic run](https://github.com/holmgr/unbound-pages/actions/runs/52364702659)
reported the same billing restriction as the earlier manual dispatch.
Both stopped before runner assignment and recorded zero steps.

On macOS 27.3 (26C62), arm64, Xcode 27.3 (27C47), the separate core run
on the corrected code passed 751 Swift tests (160 + 153 + 435 + 3),
24 driver tests and 41 supporting checks with strict lint, warnings as errors
and 332 local links. See `.build/Quality/20261228T190747Z-core-us82m92l.txt`.
The app lane passed the Debug, DevRelease, Ordinary test and raster builds,
the isolated UITest launch, the Release archive checks and 17 supporting tests.
Repeated the five-file and marker exclusion check recorded at `faf21ba`.
No test PDF or fixture marker appeared in the archive.

Seven focused tests including the new regressions and the synthetic
private-removal case passed under optimization and both sanitizers (3 + 3 + 1
in each configuration). The earlier concurrent failure did not reproduce.
Its cause remains unconfirmed. No production authorization or deletion change.

The full optimized, Address Sanitizer and Thread Sanitizer lanes each passed
all 751 tests. The optimized driver passed 24 checks. The ordinary reader-smoke
allocation check reported zero leaks. Reports are in `.build/Quality/` as
`20261228T192039Z-release-p7pgogv3.txt`, `20261228T192546Z-address-xh2mr4w_.txt`
and `20261228T193131Z-thread-4appalyu.txt`.

The 43-test ordinary replay in
`.build/OrdinaryScene/f60fcce9-46a8-433c-abc3-de80721d4055`
generated 170 PNGs. Compared the complete filename sets and file bytes against
the independently reviewed gallery. All matched. Reinspected both appearances
for the partial local listing and keyboard return to the east manual.
No protected window was captured.

Xcode first-launch configuration passed. After the app lane and again after
Thread Sanitizer, the unfiltered local UI command exited 75 before launch on
the locked console with the primary display asleep. No native test started.
There was no audit marker or placement evidence. The full native suite,
including all four audits, remains pending on an awake, unlocked test Mac.
The manual checks listed above remain open. No release gate has changed.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/verify core
scripts/verify app
scripts/test-swift -c release -Xswiftc -warnings-as-errors --filter 'libraryKeepsLocalRetryAfterAnUnrelatedTemporaryOpen|ordinarySceneLibraryAcceptsSearchButCannotOpenAnInvisibleResultDuringLoading|libraryWaitsForTheWinningColdListings|privateRemovalFinishesCommittedCleanupWhenLockedDuringKeyDeletion|readerRetentionDoesNotRequireWorkingStorageForAnOrdinarySelection|ordinarySceneLibrarySeparatesPartialListingsFromNoSearchResultsAndRetries|ordinarySceneLibraryReturnsToTheSameManualAfterReadingChangesItsRank'
scripts/test-swift --scratch-path .build/sanitizer-address --sanitize address --filter 'libraryKeepsLocalRetryAfterAnUnrelatedTemporaryOpen|ordinarySceneLibraryAcceptsSearchButCannotOpenAnInvisibleResultDuringLoading|libraryWaitsForTheWinningColdListings|privateRemovalFinishesCommittedCleanupWhenLockedDuringKeyDeletion|readerRetentionDoesNotRequireWorkingStorageForAnOrdinarySelection|ordinarySceneLibrarySeparatesPartialListingsFromNoSearchResultsAndRetries|ordinarySceneLibraryReturnsToTheSameManualAfterReadingChangesItsRank'
scripts/test-swift --scratch-path .build/sanitizer-thread --sanitize thread --filter 'libraryKeepsLocalRetryAfterAnUnrelatedTemporaryOpen|ordinarySceneLibraryAcceptsSearchButCannotOpenAnInvisibleResultDuringLoading|libraryWaitsForTheWinningColdListings|privateRemovalFinishesCommittedCleanupWhenLockedDuringKeyDeletion|readerRetentionDoesNotRequireWorkingStorageForAnOrdinarySelection|ordinarySceneLibrarySeparatesPartialListingsFromNoSearchResultsAndRetries|ordinarySceneLibraryReturnsToTheSameManualAfterReadingChangesItsRank'
UNBOUND_ORDINARY_PREVIEWS=1 UNBOUND_PREVIEW_RUN=f60fcce9-46a8-433c-abc3-de80721d4055 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLibrary|ordinarySceneCollectionLayout|ordinarySceneFeaturesTheSaved|ordinarySceneKeepsTheEntireMixedList|ordinarySceneExplainsOptIn|ordinarySceneContinueReading|ordinarySceneContinuesLinked|ordinarySceneLinkedLibrary|ordinarySceneSavedLinkNames|ordinarySceneLinkManagementSeparates|ordinarySceneOnlineWithdrawal|ordinarySceneOnlineUpdateTakesNoAction'
scripts/verify release
scripts/verify address
scripts/verify thread
xcodebuild -checkFirstLaunchStatus
scripts/verify ui
python3 scripts/check-markdown.py
git diff --check da01d08..HEAD
```

## 28 December 2026 · M4 · PR 43 native verification on `0cfff2b`

The owner requested an unlocked Mac and the complete native suite before
merge. On macOS 27.3 (26C62), arm64, Xcode 27.3 (27C47), the local display
was active and unlocked. Xcode first-launch setup passed. Developer mode
reported disabled. No permission settings, desktop preferences, gate or
test limits changed. Only the isolated ordinary test app was launched.

The first unfiltered run in `.build/WindowTests/Runs/tmpwfawrhai` passed
34 ordinary tests in 559.325 s. Its separate audit runner then failed
during startup with XCTest code 1000 while enabling automation. No audit
body ran and there was no first audit marker. This differs from audit
timeout −56. The Mac still reported an active unlocked console. The
isolated Welcome audit in `tmp0lc1qlfs` passed in 6.979 s. The separate
action probe printed Light start and finish and Dark start and finish and
returned success. Four probe runner checks passed. These diagnostics
do not establish a cause for the initial launch timeout.

The second unfiltered `scripts/verify ui` exited 0 on the same revision.
Both result bundles in `.build/WindowTests/Runs/tmpzl8mmgew` agreed with
the inventory. All 34 ordinary tests passed in 559.717 s. All four audits
passed in 64.068 s. No failures, skips or expected failures. The four Library
interactions included the keyboard round trip in 54.490 s. The populated
Continue Reading and Library audit passed in 31.664 s including both
appearances and the active search prompt contrast measurement. Open URL,
Welcome and Welcome with hover all passed in the same run.

Inspected the six named ordinary window captures in both appearances for
Welcome, Continue Reading and Library. Primary-display assertions passed.
No visible obstruction in those captures. Continuous occlusion outside the
named captures was not independently observed. No private captures or
result bundles were published.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/verify ui
xcodebuild -checkFirstLaunchStatus
DevToolsSecurity -status
python3 Tests/Checks/audit_probe.py
scripts/verify ui WelcomeTests/testWelcomeAccessibility
scripts/verify audit-probe action
scripts/verify ui
for stage in ordinary audits; do xcrun xcresulttool get test-results summary --path ".build/WindowTests/Runs/tmpzl8mmgew/$stage.xcresult" | python3 -c 'import json,sys;r=json.load(sys.stdin);print({k:r.get(k) for k in ("result","totalTestCount","failedTests","passedTests","skippedTests","expectedFailures")})'; done
python3 scripts/check-markdown.py
git diff --check da01d08..HEAD
```

[GitHub Actions on this revision](https://github.com/holmgr/unbound-pages/actions/runs/52369437689)
again assigned no runner because of the account billing limit. Local core,
app, full native, optimized and both sanitizer lanes are now passed for
the integrated code. This entry changes evidence only. Hosted CI and the
separate manual and release checks remain open. No distribution or installation.
