# Issue 63 · Mac release decision

## 29 December 2026 · M4 baseline

Clean `d5630c8c674067f2e8c11a30d790f8c61c83e8b2`, Mac14,9, 32 GB, macOS 27.3 (26C62), arm64, Xcode 27.3 (27C47). Set `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`. `xcodebuild -checkFirstLaunchStatus` returned 0.

Read [the roadmap](https://github.com/holmgr/unbound/issues/62), its descendants and native dependencies. [The rehearsal](https://github.com/holmgr/unbound/issues/38) and [owner verification](https://github.com/holmgr/unbound/issues/22), including [live VoiceOver](https://github.com/holmgr/unbound/issues/56), gate this decision. No assignees on those issues. Keep [the existing CI and UI work](https://github.com/holmgr/unbound/pull/59) and [link migration](https://github.com/holmgr/unbound/pull/60) separate. Neither PR was in this baseline. [PR 61](https://github.com/holmgr/unbound/pull/61) was merged. Its [provisional fidelity findings](issue-12.md#supplemental-ai-visual-assessment) still need human confirmation. Leave reserved publisher samples untouched.

- **Failed** `scripts/test` during concurrent local work. Debug, controls and four scenes passed. Eleven issues in 153 rendering cases involved ReaderReconnectTests, LinkedListTests and ReaderRecheckTests. Three issues in 435 core cases occurred at PublisherCheckTests line 674, ApprovedLinkTests line 41 and SavedActivationTests line 7. The command stopped before driver replay. No root cause inferred. Track [issue 31](https://github.com/holmgr/unbound/issues/31) separately from the [audit investigation](https://github.com/holmgr/unbound/issues/5).
- **Passed** `scripts/test-swift --skip-build --filter 'ReaderReconnectTests|LinkedListTests|ReaderRecheckTests|approvedNoCacheEntryValidatesEachReuseAndNoStoreNeverRegisters|removingADownloadInvalidatesChecksQueuedInAnotherStore|savedActivationValidatesOnlyTheConsentAndKeepsTheOldCoordinates'` ran 59 rendering and three core tests. This narrower comparison does not clear the failed suite.
- **Passed** `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'failuresRecordAnAttemptWithoutAnyChangeToTheSavedCopyOrVerificationDate|conditionalRequestsTrackThePublisherThroughIdenticalChangesDeferralAndConfirmation|privateLifecycle|LibraryAvailabilityTests|BookmarkSceneTests|LinkCheckTests|CatalogMigrationTests|privateWindows|DeviceAuthenticatorTests|LibraryCredentialsTests|MacOwnerChallengeTests|ordinarySceneBookmarksDistinguishRemovalOnTheSamePage|ordinarySceneLibrarySeparatesPartialListings|ordinarySceneOfflineRecoveryOffersPreviousVersion|ordinarySceneFindNavigatesTheWholeManualInANarrowWindow'` ran 33 scene and 38 core tests. Includes a 404, HTML, truncation, stall, invalid response and subsequent 304 with the original reading intact. Authentication was injected.
- **Pending** `scripts/verify tls` exited 2 before testing. The isolated runner's trusted fixture certificate and key were unavailable. No trust store or personal credential changes.

Keep the candidate open. Recheck the integrated revision after corrections. Isolated studies under [64](https://github.com/holmgr/unbound/issues/64) and the [portability measurement](https://github.com/holmgr/unbound/issues/46) may proceed. Production library, mobile and sync work wait for this decision.

## 29 December 2026 · M4 archive and native preflight

`scripts/verify app` passed on the baseline above. Debug, DevRelease, the UITest product, 15-second isolated launch, raster fallback, layered icon and ad hoc Release archive passed. **No Release launch.** The [isolated Welcome audit](issue-5.md#29-december-2026--m4-automation-startup) failed at automation startup.

The original ten archive checks passed but their manual inventory omitted both bookmark and offline-version fixtures and workers. With the new inventory, the [archive controls](../testing/app.md#archive-inspection) initially accepted all four forbidden resources in separately re-signed disposable copies. This was a gap in inspection. The clean archive contained only the compiled assets and layered icon in Resources.

At `f34d8a7`, keep the checker usable independently of the source tree and derive the test cases from all driver scenarios and restart sources. Both [inspection commands](../testing/app.md#archive-inspection) passed against that archive, including 27 re-signed resource cases in ten tests. `python3 Tests/Checks/personal_build.py` passed three controls. `scripts/test` passed 592 Swift tests and driver discovery and replay. No production code, privileges or time limits changed. The earlier failed run and missing signed checks remain open.

## 29 December 2026 · First independent review and corrections

**Hold at `d5630c8`.** An independent static review raised four high-priority cases and two others. The same reviewer called for a fresh integrated review, real hardware, fidelity, sustained memory and signing evidence. The following work uses the baseline equipment above and synthetic profiles only.

- **Local removal.** Confirming after a second store added a bookmark or relinked erased the newer row in both scopes. Four cases failed with 12 issues. `b24754c` binds [consent](../../ARCHITECTURE.md#saved-pdfs) to the window and both authenticated payloads. An observer notification alone cannot cover a separate store. No schema change or file grant resolution. The [removal checks](../testing/app.md) passed 18 tests, including a failed write followed by an intervening bookmark. Inspected confirmation, retry and changed states at minimum size in both appearances. A changed record left only Cancel. `scripts/ui preview reader` passed and all eight ordinary images were legible. `scripts/test-swift --skip-build --filter 'FileRemovalTests|ForgetLocalTests|ForgetWindowTests|PersonalBookmarkTests|LibraryPreviewTests|LibraryChangesTests|LinkedListTests|LibraryAvailabilityTests|LibraryKeyboardTests|PrivateReaderTests|RemovalSceneTests|RestorationTests'` passed 97 tests. `local-restart`, `bookmarks`, `private-lock` and `private-removal` passed. Independent persistence and authorization recheck requested.
- **Older bookmarks.** [The fixed-clock test](issue-56.md) confirmed collisions in the actions and prompt. Integrated as `3f794a4`. Repeated all 33 focused tests and `python3 Tests/Driver/contract.py .build/debug/unbound-driver DriverContract.test_discovery_and_locked_access` successfully. Live VoiceOver is still required.
- **Passage recovery.** Nine failed assertions across six new tests at `4a11fef` showed that deleting a section could move local reading, promote a linked revision or move a bookmark to the only remaining copy under a different heading. `8b92218` asks for a choice when known headings conflict. A renamed heading can now require confirmation. Absence of a heading alone is insufficient to reject a unique match. `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PassageContextTests|PassageTests|RevisionMappingTests|RevisionActivationTests|RevisionChoiceTests|SavedActivationTests|RollbackTests|LocalReplacementTests|RememberedReplacementTests|SavedReplacementTests|BookmarkVisitTests|PersonalBookmarkTests|WindowBookmarksTests|ReaderRevisionTests|ReaderBookmarkTests|ordinarySceneBookmarksAskBeforeChoosingAnUnresolvedPassage'` passed 72 tests. `local-restart`, `bookmarks`, `linked-refresh`, `offline-version` and `cold-restart` passed. At `70cd3c6`, 12 tests matching `PassageContextTests|PassageTests|BookmarkVisitTests` passed, including reintroduction of the original section in reverse order.
- **Still under investigation.** A diagram detour can lose a Find result, a pending update can hide an eligible offline copy, and a live refresh can be described as interrupted in another window.

At `4a11fef`, `scripts/render-lab` passed `ordinary`, `protected`, `storage`, `network` and `read-memory`. Inspected the six ordinary images. Original retained the blue and yellow gauge. TextKit showed the selected passage and graphic link in Dark. The WebKit dark image showed the opening, consistent with the [existing trial](../renderer-trial.md). Protected probes covered lock, exit and SIGKILL without images. Storage covered lock, staging, rename, commit and the large file. Network covered lock, staging and commit. Twenty cached reads peaked at 110.82 MB with closed medians of 5.817 MB in all four groups. This measures the read path only. The renderer and reference hardware gates remain open.

## 29 December 2026 · Independent review follow-through

**Offline recovery and Reader.** On `eb11853`, an expired default hid an earlier eligible PDF whenever a downloaded update required verification. The new scene failed at the missing previous-version action. With `3f3ce6a`, the earlier PDF opens by explicit consent without a request, a failed 404 offers fresh choices and a 304 can validate the publisher update. Reviewed both appearances at 480 × 420 before and after the failed request. At `62b9048`, the [restart worker](../../Sources/UnboundDriver/OfflineVersionRestart.swift) exercised two independent catalogs. Only the writer had a publisher. After SIGKILL and expiry the inspector could choose the original offline, preserving the publisher pointer. This covered both an online-only change and an unverified download deferred before restart. The worker did not yet assert Later after rollback.

Ten failed assertions on the earlier Reader implementation covered same-page and adjacent-page warning detours from Find. With `173644a`, the warning link and mode picker restored the selected range, its visible source line and keyboard focus. The return target belongs to that window and clears on lock or replacement. Closing in Original still restores the viewed page. The isolated implementation run inspected ten ordinary Light and Dark previews. Private tests remained capture-free.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderReconnectTests|SavedReviewTests|SavedLinkSceneTests|ReaderRevisionTests|SavedUpdateTests|SavedActivationTests|RollbackTests'
python3 Tests/Driver/contract.py .build/debug/unbound-driver DriverContract.test_offline_version_restart_preserves_a_pending_online_update DriverContract.test_discovery_and_locked_access
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReadingWarningTests|returningFromAGraphicsWarning|ReadingPresentationTests|WindowFindTests|DocumentSearchTests|WindowProgressTests|ProgressiveReadingTests|BookmarkVisitTests|ReaderCanvasTests|OriginalReaderTests|ViewportTests|ReaderRestorationTests|SourceSelectionTests|StyleSceneTests|FieldEditorTests|privateReader(Reopens|Clears|Survives)'
```

Passed 65 recovery and 75 warning-related tests. Driver replay included `offline-version`, `linked-refresh`, `linked-online`, `linked-storage`, `policy-restart`, `lease-restart`, `reader-smoke`, `local-restart`, `bookmarks` and `private-lock`.

**Recheck at `173644a`.** An independent reviewer found the older bookmark labels distinguishable. Further tests needed for a surviving quote with both neighbors changed, intentional Original selection, retaining Later through rollback, returning to the earlier version’s own saved position, expiring offline offers and recovering after a malformed publisher PDF. Keep the release decision open.

**Forget PDF.** A separate independent review of `b24754c` confirmed protection of committed edits. It identified interrupted saves, retryable edits in peer windows and coordinated reopens as further risks.

- At `173644a`, a peer’s private lock between review and confirmation lost the saved record. `e467264` finishes queued sealed warnings and compares the matching interruption IDs in the deletion transaction. A new marker requires fresh consent. An unrelated marker survives. All 31 focused tests passed.
- At `e467264`, three of four failed bookmark or progress writes lost the opportunity to retry. The private bookmark already had a sealed warning. A held commit also allowed new edits. `def07ef` checks the windows sharing that store and reserves just the selected document until commit or failure. A cancelled transaction restores editing. Another PDF stays usable. The offscreen scene caught focus loss when the destructive button disappeared after retry. Restoring Cancel focus passed in both appearances. Inspected the unsaved, unavailable and changed states. Passed 155 related tests, then five narrow retests.
- The blocked-read regression exposed 16 issues across two tests. A deferred reopen also failed two assertions after an inconclusive invocation with no completed test. `f011d35` and `df5af26` cancel only matching active and deferred saved reads. `2ff28ca` checks that another remembered document survives. Over-broad cancellation failed two assertions in the isolated implementation run. All eight variants passed ten consecutive runs there. Integration passed 67, 25 and 29 focused tests in turn.
- The app shares one store per library. [Window notifications](../../Sources/UnboundCore/Storage/LibraryChanges.swift) are scoped to that store. Transactional comparisons cover changes written by a second store. No claim of live notification across processes. Independent recheck requested through `2ff28ca`. Live VoiceOver, native keyboard delivery and real protection remain pending.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ForgetLocalTests|ForgetWindowTests|RecoveryNoticeTests|FileRemovalTests|LinkRemovalTests|InterruptedSaveTests|WindowProgressTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'FileRemovalTests|ForgetLocalTests|ForgetWindowTests|PersonalBookmarkTests|LibraryPreviewTests|LibraryChangesTests|LinkedListTests|LibraryAvailabilityTests|LibraryKeyboardTests|PrivateReaderTests|RemovalSceneTests|RestorationTests|ForgetLocalTests|ForgetWindowTests|RecoveryNoticeTests|FileRemovalTests|LinkRemovalTests|InterruptedSaveTests|WindowProgressTests|ReaderBookmarkTests|WindowBookmarksTests|WindowProgressTests|ReaderRetentionTests|LocalReviewTests|OpeningNavigationTests|WindowSessionTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderRetentionTests|ReaderRestorationTests|ReaderRequestTests|FileRemovalTests|LibraryChangesTests|LocalReviewTests|OpeningNavigationTests|readerSavedChange|readerLockDrops|forgetLocal|forgetWindow|relink|ordinarySceneRemoval|ordinarySceneForgetting|ordinarySceneSavedChange|ordinarySceneContinue|ordinarySceneRestoresOnly|ordinarySceneIgnoresInvalidRestorationText'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in local-restart bookmarks private-lock private-removal
do
  .build/debug/unbound-driver run "$scenario" --json
done
```

The driver cases above passed on the removal changes. Scoped strict formatting, Markdown and diff checks passed. All fixtures were synthetic. Earlier failed runs remain recorded.

## 29 December 2026 · M4 passage and offline review

Same environment and isolation as the baseline. The [six journeys](issue-38.md) now have a guide, a reproducible fixture generator and a dry run through `2738005`. See [the integrated fixture diagnostics](issue-31.md#29-december-2026--m4-integration) for the open intermittent network investigation.

- **R4.** A surviving duplicate with both neighboring paragraphs changed still moved the reader when headings agreed or were absent. Thirteen assertions failed in the implementation checkout. `872d431` asks the reader to choose. The 64-hit limit still counts rejected matches. Integrated tests passed 74 cases and five scenarios. A legitimate edit to both neighbors can require a decision.
- **R2.** At `cae2236`, rollback cleared Later for the unrelated pending publisher version. Four assertions and the separate-process `offline-version` check failed. `c9293c6` preserves Later in that window through rollback and restart, including an online-only change. A different window stays independent and the next update supersedes the choice. Passed 80 tests, six scenarios and both restart contract checks.
- **R2.** Malformed HTTP 200 and download-limit failures hid the older offline action. The first limit fixture could fit after reclaiming history. Using the scale manual forced rejection without evicting anything. Four assertions failed before `7277cbd`. The current review now shows the specific failure, invalidates the old offers and allows a previous version with no additional request. The 404 and 304 controls remain. Passed 72 tests and four scenarios. Inspected both errors at 480 × 420 in Light and Dark.
- **R2.** `d2b5cde` offers the exact previous position only to the window with the departure. The negative control was a second window without its own departure. Before the fix the scene reported 16 issues and four rendering assertions failed. Passed 66 tests and four scenarios with explicit page index 1, UTF-16 offset 334, stale choices and injected lock. Inspected both appearances, including online and malformed responses.
- **R2.** The previous version’s verification time obscured its deadline. After correcting an invalid test action, all four wake and clock-change cases exposed stale promises. `b382985` removed the expired actions while retaining a separate publisher choice. Passed 78 tests and five scenarios. Timer cancellation, clock reversal, deadline equality, passage choices, both appearances and both protection scopes are covered. The two ordinary deadline and expired states were inspected in Light and Dark. Native input and spoken output remain pending.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PassageContextTests|PassageTests|RevisionMappingTests|RevisionActivationTests|RevisionChoiceTests|SavedActivationTests|RollbackTests|LocalReplacementTests|RememberedReplacementTests|SavedReplacementTests|BookmarkVisitTests|PersonalBookmarkTests|WindowBookmarksTests|ReaderRevisionTests|ReaderBookmarkTests|ordinarySceneBookmarksAskBeforeChoosingAnUnresolvedPassage'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'SavedUpdateTests|SavedActivationTests|RollbackTests|RevisionActivationTests|RevisionChoiceTests|ReturningPublisherTests|OnlineOpeningTests|DownloadRetentionTests|ReaderRevisionTests|ReaderReconnectTests|SavedReviewTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderReconnectTests|SavedReviewTests|SavedLinkSceneTests|ReaderRevisionTests|SavedUpdateTests|SavedActivationTests|RollbackTests|LibraryStorageSceneTests|ReaderRecheckTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderReconnectTests|SavedReviewTests|SavedLinkSceneTests|ReaderRevisionTests|SavedUpdateTests|SavedActivationTests|RollbackTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderReconnectTests|SavedReviewTests|SavedLinkSceneTests|ReaderRevisionTests|SavedUpdateTests|SavedActivationTests|RollbackTests|CachePolicyTests|LinkStatusTests'
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter ordinarySceneOfflineRecovery
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in local-restart bookmarks linked-refresh offline-version cold-restart linked-online linked-storage lease-restart policy-restart
do
  .build/debug/unbound-driver run "$scenario" --json
done
python3 Tests/Driver/contract.py .build/debug/unbound-driver DriverContract.test_offline_version_restart_preserves_a_pending_online_update DriverContract.test_discovery_and_locked_access
```

**Hold at `b382985`.** An independent recheck confirmed the targeted fixes by inspection. Four additional cases need investigation. A single comparable neighbor can contradict the only surviving quote. A queued verification can outlive the reader’s decision. A publisher copy can expire with an eligible previous version, or a previous version can expire with another retained one. Peer policy or budget changes can invalidate an offline claim before the reader acts. Keep consent, activation and the release gate separate.

## 29 December 2026 · M4 local navigation and removal

- **R3.** A selection of “painted scale” in Original after following a graphic warning still returned to the old Find match. `fdf1f9c` distinguishes explicit, permitted single-range selections from alignment, redraw and duplicate notifications. A new range with the same first character counts. The new position survives mode changes and restoration. Passed 96 tests and four scenarios. `c31bdbb` checks scrolling through graphics without a text destination and scrolling over a still-visible Find selection. Passed 26 tests. Kept the prior anchor in these ambiguous cases. Live gestures remain pending because the offscreen wheel probe did not complete in the hosted scene. That scene reproduces the observed scroll and notification.
- **R1.** The independent recheck at `2ff28ca` found no remaining high-priority stale-consent deletion in this app’s shared-store configuration. It identified three other risks. `bd494bd` withdraws a forgotten destination while retaining a retry for an unrelated unsaved edit. `502ffe5` associates direct replacement reviews with the saved identity during the second coordinated read. A new explicit selection remains a temporary open. The separate checkout reported 14 failed retry assertions and eight failed direct-review assertions before the fixes. Each integrated patch matched the reviewed patch. Passed 68 then 132 tests, each with three driver scenarios.
- **R1.** At `502ffe5`, three hosted cases could move the peer window ahead of the saved position while another window held a removal transaction. After a test compile correction, all three lost the current match. `b42690a` realigns a blocked Reader selection, PDFKit page or PDFKit selection with the saved passage. This matches the pause on other edits. A cancelled deletion restores normal navigation. Checked Cancel focus after a failed write. Passed 82 focused tests, five consecutive repeats of both hosted tests and four scenarios. Inspected all eight ordinary welcome, reading, recovery and narrow previews. Both appearances kept reading and recovery actions legible. Open URL was disabled in the storeless welcome fixture. Private checks were capture-free.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReadingWarningTests|returningFromAGraphicsWarning|ReadingPresentationTests|WindowFindTests|DocumentSearchTests|WindowProgressTests|ProgressiveReadingTests|BookmarkVisitTests|ReaderCanvasTests|OriginalReaderTests|ViewportTests|ReaderRestorationTests|SourceSelectionTests|StyleSceneTests|FieldEditorTests|privateReader(Reopens|Clears|Survives)|ReaderWarningTests|SourcePDFTests|PrivateReaderTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderWarningTests|OriginalReaderTests|ViewportTests|ReadingWarningTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderRetentionTests|ReaderRestorationTests|ReaderRequestTests|ReaderWindowTests|FileRemovalTests|ReaderBookmarkTests|OpeningNavigationTests|WindowProgressTests|ReaderReconnectTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderRetentionTests|ReaderRestorationTests|ReaderRequestTests|ReaderWindowTests|ReaderRevisionTests|ReaderBookmarkTests|OpeningNavigationTests|FileRemovalTests|LibraryChangesTests|LocalReviewTests|WindowProgressTests|WindowBookmarksTests|ForgetLocalTests|ForgetWindowTests|SavedReplacementTests|RememberedReplacementTests|LocalReplacementTests|WindowSessionTests|SavedReviewTests|LibraryPreviewTests|ReaderLinkTests|PrivateReaderTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ViewportTests|ReaderWarningTests|OriginalReaderTests|ReadingWarningTests|ReaderCanvasTests|RemovalSceneTests|ForgetWindowTests|ForgetLocalTests|WindowSessionTests|ReadingPresentationTests|WindowProgressTests|ReaderRetentionTests|ReaderRestorationTests|FileRemovalTests|WindowFindTests'
scripts/test-swift --skip-build --filter 'nativeMovementDuringForget|ordinarySceneRemovalShowsTheSpecific'
scripts/ui preview reader
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in reader-smoke local-restart bookmarks private-lock
do
  .build/debug/unbound-driver run "$scenario" --json
done
```

**Pending.** Requested a separate review at `b42690a`. Verify native input and accessibility, signed restart and real protection separately. No live desktop input in these checks.

## 29 December 2026 · M4 parallel studies

**Defer adoption.** The [portability assessment](issue-46.md) and [save study](issue-72.md) are preparation. Independent experiments for [share delivery](https://github.com/holmgr/unbound/issues/73) and [lossless export](https://github.com/holmgr/unbound/issues/74) remain outside this branch. No app, entitlements or storage changes follow from these studies. Use the same Mac as above. With those local commits available, run each script from its own checkout or extract the listed research directory with `git archive` into a fresh temporary directory.

- [Share experiment](https://github.com/holmgr/unbound/issues/73) · `t3/measure-synthetic-share-deliveries-and`, `18060ffd9d1af70ddef7c47dd63cc3513743bc47`, log `docs/progress/issue-73.md`. Independent review required item boundaries, withdrawal during callbacks, then proof of successful delivery separate from callback arrival. `python3 Research/Sharing/run.py` passed 72 synthetic checks including 12 denial controls. Replayed independently after the corrections. Final static review cleared the synthetic claims only. Two prior intermittent failures remain unexplained. No real host, provider, signed extension, closed app or device has passed.
- [Export experiment](https://github.com/holmgr/unbound/issues/74) · `t3/test-safe-pdf-export-in-isolation`, `434a2fb38336a2b8964d6f7d0ce57c7e3a776bd4`, log `docs/progress/issue-74.md`. Independent review requested descriptor retention, pathname checks and independent edition and input verification. Replayed `python3 Research/Export/check.py` from an isolated export. Six groups passed including 10 ordinary trials, 15 interruption points, 12 private failure paths and 13 comparisons. The reviewer found no new blocker to the scoped experiment. An identical replacement between cloning and first open cannot prove continuous identity. Keep the managed original. No claim of atomic visibility, protected recovery, durability or live Save panel access.

Strict Swift lint passed on both extracted probes with the repository’s `.swift-format` configuration. Neither experiment clears a release or privacy gate.

## 29 December 2026 · M4 consent and passage review

Independent review of `b382985` retained four findings. Same Mac and isolated inputs as the baseline. Local changes only.

- **R2 · queued consent failed.** At `61904e2` a check from another window superseded a waiting decision. All 12 combinations of saved update, displayed update or reconnect, ordinary or protected, and stored or online-only replacement made an extra request. Six cases also recorded a failed attempt. `9b137b4` checks the selected revision, generation and saved reading in the transaction that reserves the request. An explicit transfer still requests a response. Added a moved-position control. All 99 focused tests passed on repeat, including the control that requires a separate response for an unchanged publisher. [The initial connection failures](issue-31.md#29-december-2026--connection-creation-without-publisher-admission) remain open.
- **R4 · page boundaries failed.** A surviving duplicate with one contradictory neighbor could take over a position. The isolated regression reported 26 issues, then a quoted heading could support itself. `90754e6` and `1b947b2` require independent support for the lone conflicting neighbor. A real edit may now require a choice. Missing context alone remains compatible with a unique quote. Tests include linked defaults, local replacement, bookmark identity and restoration. Passed 76 then 77 focused tests and all five passage scenarios after each step.
- **R2 · deadlines failed.** Six issues in the two expired-version paths and three in the ordinary scene. `dda51a0` checks the earliest offline deadline and reinspects locally after expiry, wake or clock changes. The update can become Verify and View Update and the next eligible previous version can still be used. Passed 79 focused checks. Inspected ordinary Light and Dark previews of the update before and after expiry and the expired previous version. The deadline, actions and saved position fit the narrow panel.
- **R2 · peer changes failed.** Eight issues in four combinations of budget eviction or matching online-only bytes and ordinary or protected access. `69f4549` withdraws old actions on notification and repeats the local inspection with the window’s own authorization. Passed 139 focused tests including the new four cases.
- **R2 · renewed access.** The ordinary scene at `69f4549` reported a storage failure in both appearances after a peer renewed the saved copy. `25b98eb` explains the change and waits for Try Again. Both new checks passed, then 68 focused tests. Repeated reinspection, cancellation, private lock and removal leave no old actions. Inspected both ordinary appearances. Three publisher responses remain three after the local reopen.
- **Passed locally.** Strict format lint and staged diff checks. The five linked driver scenarios passed after each R2 correction. Ordinary snapshots only, under ignored `.build/OrdinaryScene/`. Test logs under `.build/M4/` include `queue-parallel-2.log`, `passage-heading.log`, `availability-broad.log`, `availability-peer-broad2.log` and `availability-renew-broad.log`.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PublisherCheckTests|SavedActivationTests|SavedUpdateTests|ValidatedViewTests|ReaderReconnectTests|SavedReviewTests|FirstLinkViewTests|ApprovedLinkTests|OnlineOpeningTests|RevisionActivationTests|ReaderRevisionTests|WindowLinkTests|PolicyRevocationTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PassageContextTests|PassageTests|RevisionMappingTests|RevisionActivationTests|RevisionChoiceTests|SavedActivationTests|RollbackTests|LocalReplacementTests|RememberedReplacementTests|SavedReplacementTests|BookmarkVisitTests|PersonalBookmarkTests|WindowBookmarksTests|ReaderRevisionTests|ReaderBookmarkTests|ordinarySceneBookmarksAskBeforeChoosingAnUnresolvedPassage'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'SavedReviewTests|SavedUpdateTests|SavedActivationTests|ReaderReconnectTests|ReaderRevisionTests|SavedLinkSceneTests|ReaderWindowTests|OnlineOpeningTests|RevisionActivationTests|RevisionChoiceTests|DownloadRetentionTests|LinkRemovalTests|WindowLinkTests|LinkedListTests|OnlineCheckTests|PolicyRevocationTests|LinkManagementSceneTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'SavedLinkSceneTests|ReaderReconnectTests|SavedReviewTests|RecoveryNoticeTests|ReaderWindowTests|WindowRecoveryTests|LinkRemovalTests|OnlineOpeningTests'
UNBOUND_ORDINARY_PREVIEWS=1 UNBOUND_PREVIEW_RUN="$(uuidgen | tr '[:upper:]' '[:lower:]')" scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneOfflineRecovery'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in local-restart bookmarks linked-refresh offline-version cold-restart linked-storage linked-online policy-restart
do
  .build/debug/unbound-driver run "$scenario" --json
done
```

**Pending.** Requested independent re-review at `25b98eb`. These checks do not establish native event timing, signed upgrade, live accessibility, real authentication or performance on reference hardware.

## 29 December 2026 · M4 retry and Original selection review

Independent review at `b42690a` found four remaining races. Retested with disposable inputs on the same Mac. No changes to the catalog format or file grants.

- **R1 · forgotten direct match.** Six failed assertions in isolation. After a successful identity lookup for A, a failed write to displayed B could leave A available as a temporary open on Retry even after another window forgot A. `0143ed9` carries the matched identity and listing lifetime into the pending request. A fresh explicit selection without a saved match still works. Passed 132 focused tests. The narrow interval from lookup to callback was guarded but was not separately suspended.
- **R1 · two failed writes.** Eight issues, then 18 with the explicit discard control. `f5f1596` restarts failed progress after the bookmark is saved or discarded. Recovery keeps B open and reopening checks the retained edits. Passed 202 focused tests. Both regressions passed five repeated runs in isolation. Both commits passed all five local and private scenarios.
- **R1 · recovery prompt.** The new scene reported four issues before `543fdb1`. The message now describes the remaining edit after the destination is forgotten. Passed 30 focused tests and the bookmarks, local restart and private removal scenarios. Inspected all 12 ordinary bookmark images including the revised message, removal confirmation and increased contrast in Light and Dark.
- **R3 · Original.** A deferred return from a diagram could replace a new selection (eight failed assertions) or the session could ignore selection on a visible adjacent page (seven). `c130c05` and `a1c04c6` reserve the reader’s navigation intent before extraction. A later turn, lock or superseding input invalidates older callbacks. Same-page selection stays synchronous. The first step passed 138 integrated tests. The second passed all 128 checks outside the bookmark scenes and six sensitive cases on five runs. Both passed reader smoke, local restart, bookmarks and private lock. Inspected eight ordinary reader previews in both appearances. The narrow recovery message wraps without covering controls.
- **Failed observation retained.** One failure in 139 tests at `a1c04c6`. In isolation both appearances reached the bookmark panel dismissal before Retry had finished flushing and clearing the problem. Splitting the assertion reproduced only the lingering problem. The original document, idle opener and persisted bookmark all passed. `0af7878` now waits for problem clearance within the same three-second limit and also requires Retry to disappear. Both appearances passed six repeat runs and all 139 integrated tests passed.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderRetentionTests|ReaderRestorationTests|ReaderRequestTests|ReaderWindowTests|FileRemovalTests|ReaderBookmarkTests|OpeningNavigationTests|WindowProgressTests|LocalFileTests|LocalBookmarkTests|LocalMonitorTests|RememberedFileTests|LocalProgressTests|SavedReplacementTests|RememberedReplacementTests|LocalReplacementTests|RelinkTests|LibraryChangesTests|LocalReviewTests|ForgetLocalTests|ForgetWindowTests|SavedReviewTests|ReaderReconnectTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderRetentionTests|ReaderRestorationTests|ReaderRequestTests|ReaderWindowTests|FileRemovalTests|ReaderBookmarkTests|OpeningNavigationTests|WindowProgressTests|LocalFileTests|LocalBookmarkTests|LocalMonitorTests|RememberedFileTests|LocalProgressTests|SavedReplacementTests|RememberedReplacementTests|LocalReplacementTests|RelinkTests|LibraryChangesTests|LocalReviewTests|ForgetLocalTests|ForgetWindowTests|WindowSessionTests|PrivateReaderTests|WindowBookmarksTests|WindowReadingTests|ReaderClosingTests|ReaderRevisionTests|RecoveryNoticeTests|PersonalBookmarkTests|WindowRecoveryTests|CatalogPressureTests|ReadingHistoryTests|WindowProtectionTests|ReaderReconnectTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneBookmarksStopPromising|ordinarySceneBookmarksResumeABlocked|ReaderRetentionTests|ReaderBookmarkTests|ForgetWindowTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReadingWarningTests|returningFromAGraphicsWarning|ReadingPresentationTests|WindowFindTests|DocumentSearchTests|WindowProgressTests|ProgressiveReadingTests|BookmarkVisitTests|ReaderCanvasTests|OriginalReaderTests|ViewportTests|ReaderRestorationTests|SourceSelectionTests|StyleSceneTests|FieldEditorTests|privateReader(Reopens|Clears|Survives)|ReaderWarningTests|SourcePDFTests|PrivateReaderTests|WindowSessionTests|OpeningNavigationTests|WindowReadingTests|BookmarkSceneTests|ReaderRevisionTests|DocumentLifetimeTests'
scripts/test-swift --skip-build --filter 'selectingOnTheNotebookPageBeforeTheViewportCatchesUp|selectingInOriginalSupersedesAWarningReturnDuringExtraction|originalFindAlignmentAndRedrawPreserveTheMatchUntilAnotherSelection|lockingOriginalDiscardsTheSelectionAndItsCallbacks|returningFromAGraphicsWarningRestoresTheExactFindSelection|scrollingOverAGraphicOrAVisibleMatchPreservesTheExactPassage'
scripts/test-swift --skip-build --filter 'ordinarySceneBookmarksStopPromisingAnOpenWhenTheDestinationIsForgotten'
scripts/ui preview bookmarks
scripts/ui preview reader
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in reader-smoke local-restart bookmarks private-lock private-removal
do
  .build/debug/unbound-driver run "$scenario" --json
done
```

**Local evidence.** Ignored `.build/M4/` logs include `r1-direct-all.log`, `r1-both.log`, `r1-copy-red.log`, `r3-cross.log`, `r1-identify.log`, `r3-repeat.log`, `r1-terminal-repeat.log` and `r3-cross-final.log`. Ordinary images under `.build/OrdinaryScene/`. Strict lint and staged checks passed. Independent re-review requested at `a1c04c6`. Live selection and keyboard delivery, real grants, hardware authentication and signed restart remain pending.

## 29 December 2026 · M4 reinspection, consent and repeated headings

Independent static review at `25b98eb` raised six findings. These four corrections used disposable catalogs and controlled publishers on the same Mac. The two remaining observations concern peer removal during passage mapping and automatic reinspection interrupting unrelated Library work. Both remain under separate investigation.

- **R2 · identical policy withdrawal.** Twelve failed assertions, then 24 with explicit Reconnect in addition to entry opening. A queued view issued an extra request and recorded a failure after another window received either 304 or identical 200 bytes with `no-store`. `af90e68` checks the pending online version at reservation, including withdrawal without a revision change. Both scopes reject the stale decision before contacting the publisher. Passed 102 focused tests and five linked scenarios.
- **R2 · newly readable default.** Sixteen failed assertions in four cases. A peer rolling back from expired B to eligible A left Library offering only restricted C. `fd1f1f2` checks the effective target before presenting a pending update. The reader chooses Try Again to open A locally. A window restoring B still needs an explicit version choice. C remains pending, both with and without storage permission. Three requests stayed three. Passed 142 tests and the same five scenarios.
- **R2 · retained history.** Four failed assertions across ordinary and protected storage. Restoring an evicted version with two intervening expired defaults could hide an eligible retained predecessor. `fb1b53c` searches retained versions before offering one usable copy. The displayed Previous Versions menu keeps its cap. Validation, preparation and final activation use the same decision type and recheck the selected body and policy. The peer window stays put and the pending publisher survives. Passed 188 tests and the five linked scenarios plus cold restart.
- **R4 · repeated headings.** One failure in the isolated regression and 13 issues in the expanded suite. A sole conflicting neighbor could still be overridden by a repeated heading. `27690ba` requires an independent unique heading across the replacement in that case. A potentially truncated heading or a search reaching 64 hits cannot prove uniqueness. A real edit can now ask for a decision. No schema change. The original passage does not store a count of the original headings. Passed 13 passage tests and 157 combined tests in isolation. Passed 159 integrated tests and six driver scenarios covering bookmarks, local restart, linked refresh, offline versions, cold restart and reader smoke.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PublisherCheckTests|SavedActivationTests|SavedUpdateTests|ValidatedViewTests|ReaderReconnectTests|SavedReviewTests|FirstLinkViewTests|ApprovedLinkTests|OnlineOpeningTests|RevisionActivationTests|ReaderRevisionTests|WindowLinkTests|PolicyRevocationTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'SavedReviewTests|SavedUpdateTests|SavedActivationTests|ReaderReconnectTests|ReaderRevisionTests|SavedLinkSceneTests|ReaderWindowTests|OnlineOpeningTests|RevisionActivationTests|RevisionChoiceTests|DownloadRetentionTests|LinkRemovalTests|WindowLinkTests|LinkedListTests|OnlineCheckTests|PolicyRevocationTests|LinkManagementSceneTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PublisherCheckTests|SavedActivationTests|SavedUpdateTests|ValidatedViewTests|ReaderReconnectTests|SavedReviewTests|FirstLinkViewTests|ApprovedLinkTests|OnlineOpeningTests|RevisionActivationTests|ReaderRevisionTests|WindowLinkTests|PolicyRevocationTests|SavedLinkSceneTests|ReaderWindowTests|RevisionChoiceTests|DownloadRetentionTests|LinkRemovalTests|LinkedListTests|OnlineCheckTests|LinkManagementSceneTests|RollbackTests|CatalogPressureTests|ReadingHistoryTests|RevisionMappingTests|PolicyRestartTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PassageContextTests|PassageTests|RevisionMappingTests|RevisionActivationTests|RevisionChoiceTests|SavedActivationTests|RollbackTests|LocalReplacementTests|RememberedReplacementTests|SavedReplacementTests|BookmarkVisitTests|PersonalBookmarkTests|WindowBookmarksTests|ReaderRevisionTests|ReaderBookmarkTests|ordinarySceneBookmarksAskBeforeChoosingAnUnresolvedPassage|DetachedRevisionTests|RevisionLeaseTests|SavedUpdateTests|SavedReviewTests|SavedChangeSceneTests|SavedLinkSceneTests|LibraryRevisionTests|LocalReviewTests|LocalBookmarkTests|BookmarkSceneTests|ReaderReconnectTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in linked-refresh linked-storage linked-online offline-version policy-restart cold-restart local-restart bookmarks reader-smoke
do
  .build/debug/unbound-driver run "$scenario" --json
done
```

Local logs under ignored `.build/M4/` include `queue-withdrawal-both-red.log`, `renewed-default-red.log`, `retained-third-red.log`, their broad retests and `passage-heading-unique.log`. Strict format lint and staged whitespace checks passed. Use `--skip-build` only with the same already built test products. Integrated review and live checks remain pending.

## 29 December 2026 · M4 interrupted refresh and late observations

Same Mac and isolated profiles as the baseline. Independent review identified a failed local match and two more conflicting passage cases. A separate refresh investigation distinguished the durable crash marker from the state shown to a second reader.

- **R1 · saved match validation.** Twelve failed assertions on a throwing style or digest check. `1dc289f` passes the verified identity to the window before either check can throw. A peer can now withdraw Retry for a forgotten file without displacing the current PDF. A fresh explicit selection still works. Passed 205 focused tests in isolation, 213 integrated tests and five scenarios.
- **R4 · neighboring evidence.** Eighteen failed assertions on the two reviewer reproductions, 32 in the expanded suite and one more for a restyled following heading. `a76ae7e` supersedes the earlier unique-heading exception. A whole repeated section can disappear, leaving its heading unique in the new revision. With a contradictory neighboring paragraph, require supporting text independent of headings or ask the reader. A unique section can still be offered explicitly. This can require a decision after a legitimate edit. Historical records lack neighboring block roles, so a restyled unrelated heading cannot always be recognized. No catalog change. Passed 160 integrated tests and six scenarios.
- **R5 · in-flight status.** Twelve issues across four tests, plus a failed driver assertion on step 8. `d0ca899` matches a live attempt by its ID, physical library, protection scope and worker permit. It leaves the durable interruption and backoff intact. A copied catalog and a different process have no matching worker. The app shares one store per scope. Already mounted peers refresh at their next inspection or terminal notification. No new start notification invalidates a reader’s decision. Passed 178 tests and seven scenarios.
- **R5 · cold process.** The original replay lacked the new checkpoint. `5e62c67` adds [recoverCheck](../testing/driver.md#restart-and-interruption-recovery). The synthetic child observed Checking and terminated before its conditional request. A fresh offline process saw Interrupted, reopened the pinned bytes at the saved passage and found the first retry due at 300 seconds, never at 299. Passed 24 driver contracts, including the three existing withdrawal checkpoints and locked command rejection.
- **R5 · one subscriber leaves.** One failure before `45c6ed4`, then 67 tests and three scenarios passed. A window cancelling its own subscription no longer reports another subscriber’s work as interrupted. The last cancellation still shows the real failure. Eight missing status assertions before `625c3e4`, then 65 tests and four scenarios passed. The native static text exposes its accessible value. Inspected ordinary Continue Reading, Library, Manage and Reader at minimum size in Light and Dark. Offline eligibility and prior verification stayed legible. The passive window had no Cancel or Retry. Its saved position survived a single 304. Standard Library and Reader previews passed.
- **R5 · observer authority.** Independent storage review at `5e62c67` found a late return after a lock during the worker lookup. No UI disclosure observed. Held the worker clock while locking the other window or cancelling its inspection. Both item and preview returned after authority or interest was lost, four failures. `6eebdfd` rechecks the observing permit and cancellation after projection. Passed 128 tests and six scenarios. Three timing-sensitive tests passed five repeats.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderRetentionTests|ReaderRestorationTests|ReaderRequestTests|ReaderWindowTests|FileRemovalTests|ReaderBookmarkTests|OpeningNavigationTests|WindowProgressTests|LocalFileTests|LocalBookmarkTests|LocalMonitorTests|RememberedFileTests|LocalProgressTests|SavedReplacementTests|RememberedReplacementTests|LocalReplacementTests|RelinkTests|LibraryChangesTests|LocalReviewTests|ForgetLocalTests|ForgetWindowTests|WindowSessionTests|PrivateReaderTests|WindowBookmarksTests|WindowReadingTests|ReaderClosingTests|ReaderRevisionTests|RecoveryNoticeTests|PersonalBookmarkTests|WindowRecoveryTests|CatalogPressureTests|ReadingHistoryTests|WindowProtectionTests|ReaderReconnectTests|SavedReviewTests|LocalSelectionTests|WindowRecoveryTests|FileReaderTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PassageContextTests|PassageTests|RevisionMappingTests|RevisionActivationTests|RevisionChoiceTests|SavedActivationTests|RollbackTests|LocalReplacementTests|RememberedReplacementTests|SavedReplacementTests|BookmarkVisitTests|PersonalBookmarkTests|WindowBookmarksTests|ReaderRevisionTests|ReaderBookmarkTests|ordinarySceneBookmarksAskBeforeChoosingAnUnresolvedPassage|DetachedRevisionTests|RevisionLeaseTests|SavedUpdateTests|SavedReviewTests|SavedChangeSceneTests|SavedLinkSceneTests|LibraryRevisionTests|LocalReviewTests|LocalBookmarkTests|BookmarkSceneTests|ReaderReconnectTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PublisherCheckTests|SavedActivationTests|SavedUpdateTests|ValidatedViewTests|ReaderReconnectTests|SavedReviewTests|FirstLinkViewTests|ApprovedLinkTests|OnlineOpeningTests|RevisionActivationTests|ReaderRevisionTests|WindowLinkTests|PolicyRevocationTests|CatalogPressureTests|RefreshScheduleTests|LibraryPreviewTests|ScheduledPassTests|PrivateRemovalTests|OnlineCheckTests|DownloadRetentionTests|LocalPublisherTests|LinkedListTests|ReaderRecheckTests|LinkManagementSceneTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'WindowLinkTests|PublisherCheckTests|ScheduledPassTests|WindowProtectionTests|ReaderRecheckTests|LinkCheckTests|LinkStatusTests|LinkUpdateTests|RefreshScheduleTests|WindowRecoveryTests|DownloadRetentionTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LinkManagementSceneTests|LinkStatusTests|LinkCheckTests|LinkUpdateTests|LinkedLibrarySceneTests|LibraryStorageSceneTests|ContinueReadingTests|ResumeSceneTests|LibraryListTests|LibraryPreviewTests|WindowLinkTests|PublisherCheckTests|LinkSettingsTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryPreviewTests|WindowProtectionTests|WindowLinkTests|PublisherCheckTests|LibraryChangesTests|LinkedListTests|PrivatePreviewTests|RememberedLinkTests|PrivateRemovalTests|LibraryStoreTests|DownloadRetentionTests|LocalPreviewTests|PolicyRevocationTests|CatalogPressureTests|OnlineCheckTests|LinkedLibraryTests|FirstLinkViewTests|LibraryAvailabilityTests|privateLifecycle|LibraryCredentialsTests|ReaderRecheckTests'
for run in 1 2 3 4 5
do
  scripts/test-swift --skip-build --filter 'privateStatusRejectsARevokedOrCancelledObserverDuringActivityLookup|leavingASharedCheckDoesNotReportTheOtherReaderAsInterrupted|activePublisherCheckPreservesCrashRecoveryWithoutReportingAPeerFailure'
done
swift build -Xswiftc -warnings-as-errors --product unbound-driver
python3 Tests/Driver/contract.py .build/debug/unbound-driver
for scenario in reader-smoke local-restart bookmarks private-lock private-removal linked-refresh linked-storage linked-online offline-version policy-restart linked-schedule cold-restart
do
  .build/debug/unbound-driver run "$scenario" --json
done
scripts/ui preview library
scripts/ui preview reader
```

Local filtered results in ignored `.build/M4/` include `r1-throwing-match.log`, `r4-paragraph.log`, `r5-active-red.log`, `r5-core-final.log`, `r5-driver-contract.log`, `r5-monitor-green.log`, `r5-expanded-scenes.log`, `r5-observer-red.log`, `r5-observer-green.log` and `r5-repeat.log`. Ordinary images under `.build/OrdinaryScene/`. Strict Swift lint and staged checks passed. Independent rechecks requested at `6eebdfd`. Integrated suites, live authentication, VoiceOver and signed recovery remain pending.

## 29 December 2026 · M4 peer actions, cancellation and quoted passages

Independent follow-up to the Library, refresh and passage reviews. Same Mac and isolated profiles as the baseline.

- **R2** A peer could remove a link during passage mapping, reinspection could clear unrelated Library decisions or disable selection, and a hidden retry could dismiss Storage. An expired offer could still take the reader away from the Library. The isolated implementation reproduced 16 failures, 16 more and two blocked selections, then two and three failures respectively. `69dcd3f`, `991138a`, `0c7f48f` and `5ee6d99` withdraw only the affected choices, keep unrelated controls and confirmations live and recheck expiry before leaving the Library. Matching patch IDs. Integrated runs passed 39, 40, 42 and 244 tests respectively, plus the same seven driver scenarios after each step.
- **R5** Review at `6eebdfd` cleared revocation during activity lookup. Cancelling one subscriber from the publication callback still replaced a committed result with an interruption. Held 304 and 404 responses both failed before `e424ed6`. Use the freshly inspected state for this cancellation while preserving reservation errors. Passed 89 tests, four scenarios and five repeats of four timing cases.
- **R4** Review at `6eebdfd` found a third way a heading could corroborate itself. Extra words outside the 96-character neighbor excerpt changed the full label. Both directions and label lengths 96 and 103 failed. `49502f7` compares the stored excerpt. The focused 15 passed. Strengthened with distinct leading and trailing letters. **Two wider parallel runs failed** at a loopback admission checkpoint. [Exact commands, counts and controls](issue-31.md#29-december-2026--m4-client-path-without-admission) include 44 local cases, 83 serial tests and six driver scenarios that passed. Cause and hosted confirmation remain open.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderReconnectTests|ReaderRecheckTests|SavedReviewTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PublisherCheckTests|SavedActivationTests|SavedUpdateTests|ValidatedViewTests|ReaderReconnectTests|SavedReviewTests|FirstLinkViewTests|ApprovedLinkTests|OnlineOpeningTests|RevisionActivationTests|ReaderRevisionTests|WindowLinkTests|PolicyRevocationTests|SavedLinkSceneTests|ReaderWindowTests|RevisionChoiceTests|DownloadRetentionTests|LinkRemovalTests|LinkedListTests|OnlineCheckTests|LinkManagementSceneTests|RollbackTests|CatalogPressureTests|ReadingHistoryTests|RevisionMappingTests|PolicyRestartTests|ReaderRecheckTests|LinkManagementTests|ReaderRetentionTests|ReaderRestorationTests|WindowRecoveryTests|LibraryStorageTests|ReaderLibraryTests|LibraryChangesTests|LibraryAvailabilityTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter cancellingASubscriberAtPublicationKeepsThePublisherResult
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'WindowLinkTests|PublisherCheckTests|ScheduledPassTests|WindowProtectionTests|ReaderRecheckTests|LinkCheckTests|LinkStatusTests|LinkUpdateTests|RefreshScheduleTests|WindowRecoveryTests|DownloadRetentionTests|CatalogPressureTests|PublisherRouteTests|PolicyRevocationTests|LinkManagementSceneTests'
for pass in 1 2 3 4 5
do
  scripts/test-swift --skip-build --filter 'cancellingASubscriberAtPublicationKeepsThePublisherResult|windowLinkRejectsLateChecksAfterCancellationOrLock|leavingASharedCheckDoesNotReportTheOtherReaderAsInterrupted|privateStatusRejectsARevokedOrCancelledObserverDuringActivityLookup'
done
scripts/test-swift -Xswiftc -warnings-as-errors --filter aRestyledHeadingMatchingOnlyTheStoredNeighborCannotConfirmThePassage
scripts/test-swift -Xswiftc -warnings-as-errors --filter PassageContextTests
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in linked-refresh linked-storage linked-online offline-version policy-restart cold-restart private-lock
do
  .build/debug/unbound-driver run "$scenario" --json
done
for scenario in linked-refresh linked-schedule policy-restart private-lock
do
  .build/debug/unbound-driver run "$scenario" --json
done
```

Local filtered logs under ignored `.build/M4/` include `r2-mapping.log`, `r2-library-prompts.log`, `r2-library-controls.log`, `r2-library-expiry.log`, `r5-completion-red.log`, `r5-completion-green.log`, `r5-finish-repeat.log`, `r4-snippet-red.log` and `r4-snippet-simple.log`. Strict lint and staged checks passed. Further review, integrated gates and live multiwindow and assistive technology observation remain pending.

## 29 December 2026 · M4 selection before navigation settles

R3 review at `a1c04c6` found a quick bookmark could save the old diagram, an immediate switch to Reader could reverse a native page turn, and an older Find could replace a new selection. The isolated implementation also reproduced the pending page turn variant. Integrated with matching patch IDs.

| Change | Before | Integrated |
| --- | --- | --- |
| `6081d4a` Delay bookmark commands until the Original position resolves | Four failures including the persisted bookmark | 43 passed |
| `f008829` Carry the latest PDF page turn into Reader, including callbacks arriving during extraction | Five immediate, two late and one cancelled return failure | 51 passed |
| `d625f86` Reject older Find results after navigation intent changes | Four failures | 26 passed |
| `5d9cfe1` Check for native navigation still awaiting extraction | Three failures | 183 passed |

All four driver scenarios passed after each step. Ten selected tests passed five times in the integrated checkout. Strict lint, staged checks and focused previews passed. Inspected ordinary reading, bookmark list and wrapped Find pairs in Light and Dark. Text, the selected row, the matched phrase and the Original link remained legible. These images do not verify live key delivery or PDF interaction.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'BookmarkSceneTests|ReaderBookmarkTests|WindowBookmarksTests|OriginalReaderTests|ReaderWarningTests|WindowProgressTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'OriginalReaderTests|ViewportTests|ReaderWarningTests|ReadingWarningTests|ReadingPresentationTests|SourceSelectionTests|BookmarkSceneTests|WindowSessionTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'WindowFindTests|DocumentSearchTests|ReaderWarningTests|SourceSelectionTests|OriginalReaderTests|FindSceneTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReadingWarningTests|returningFromAGraphicsWarning|ReadingPresentationTests|WindowFindTests|DocumentSearchTests|WindowProgressTests|ProgressiveReadingTests|BookmarkVisitTests|ReaderCanvasTests|OriginalReaderTests|ViewportTests|ReaderRestorationTests|SourceSelectionTests|StyleSceneTests|FieldEditorTests|privateReader(Reopens|Clears|Survives)|ReaderWarningTests|SourcePDFTests|PrivateReaderTests|WindowSessionTests|OpeningNavigationTests|WindowReadingTests|BookmarkSceneTests|ReaderRevisionTests|DocumentLifetimeTests|FindSceneTests|ReaderBookmarkTests|WindowBookmarksTests|ReaderRecheckTests|PrivateProgressTests|LocalProgressTests|ReaderRetentionTests|LocalScreenTests|ClosingReaderTests'
for pass in 1 2 3 4 5
do
  scripts/test-swift --skip-build --filter 'bookmarkShortcutWaitsForTheSelectedPassageOnANeighboringPage|aLatePageChangeDuringAWarningReturnKeepsTheNewPage|manualPDFKitNavigationFollowsTheChosenPageBackIntoReader|anEarlierFindCannotTakeOverANewOriginalPosition|selectingOnTheNotebookPageBeforeTheViewportCatchesUp|selectingInOriginalSupersedesAWarningReturnDuringExtraction|originalFindAlignmentAndRedrawPreserveTheMatchUntilAnotherSelection|lockingOriginalDiscardsTheSelectionAndItsCallbacks|returningFromAGraphicsWarningRestoresTheExactFindSelection|scrollingOverAGraphicOrAVisibleMatchPreservesTheExactPassage'
done
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in reader-smoke local-restart bookmarks private-lock
do
  .build/debug/unbound-driver run "$scenario" --json
done
scripts/ui preview reader
scripts/ui preview bookmarks
scripts/ui preview find
```

Local filtered logs under ignored `.build/M4/` include `r3-bookmark-latest.log`, `r3-page-latest.log`, `r3-find-selection.log`, `r3-find-page.log` and `r3-final-repeats.log`. Ordinary images under `.build/OrdinaryScene/`. Requested a fresh R1/R3 review at `5d9cfe1`. Native and signed checks remain pending.

## 29 December 2026 · M4 decisions during revalidation

Same Mac as the baseline. Independent review at `bad42b1` found two remaining R2 paths. A publisher returning the original bytes during Open Online left Try Again bound to an obsolete offer. A peer rolling back during verification could hide the newly readable default. `22108b4` rechecks the exact Library or restoration target. It offers a local retry when permitted, asks explicitly to reconnect when required and retains separate revision choices.

**Failed then passed.** The two Open Online cases reported 28 issues across ordinary and protected windows, with and without restoration. The held validation reported four issues on Library recovery. Both cases in the latter control kept the restored target distinct from the Library default. An initial build of the held control needed access to the existing test-only manager factory. No raw compiler output retained. All three tests passed, then 248 tests and seven scenarios passed. Six timing and consent cases passed five more runs. No extra GET for a newly reusable copy, no automatic validation for the restricted one. Filtered logs under ignored `.build/M4/` include `r2-renewed-access-red.log`, `r2-held-update-eligible-red.log`, `r2-recovered-now.log`, `r2-renewed-expanded.log` and `r2-renewed-repeats.log`.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter SupersededLinkTests
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PublisherCheckTests|SavedActivationTests|SavedUpdateTests|ValidatedViewTests|ReaderReconnectTests|SavedReviewTests|FirstLinkViewTests|ApprovedLinkTests|OnlineOpeningTests|RevisionActivationTests|ReaderRevisionTests|WindowLinkTests|PolicyRevocationTests|SavedLinkSceneTests|ReaderWindowTests|RevisionChoiceTests|DownloadRetentionTests|LinkRemovalTests|LinkedListTests|OnlineCheckTests|LinkManagementSceneTests|RollbackTests|CatalogPressureTests|ReadingHistoryTests|RevisionMappingTests|PolicyRestartTests|ReaderRecheckTests|LinkManagementTests|ReaderRetentionTests|ReaderRestorationTests|WindowRecoveryTests|LibraryStorageTests|ReaderLibraryTests|LibraryChangesTests|LibraryAvailabilityTests|SupersededLinkTests'
for pass in 1 2 3 4 5
do
  scripts/test-swift --skip-build --filter 'SupersededLinkTests|readerOnlineUpdateRequiresConsentAgainIfThePublisherOffersASavedCandidate|readerSavedUpdateAsksAgainIfTheAddressNowReturnsAnotherPDF|libraryRecoveryOffersLocalRetryAfterAPeerRollsBackDespiteAPendingUpdate'
done
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in linked-refresh linked-storage linked-online offline-version policy-restart cold-restart private-lock
do
  .build/debug/unbound-driver run "$scenario" --json
done
```

**Expiry follow-up.** Review at `d625f86` found that a first eligible predecessor could expire during the integrity read. The caller rejected that one candidate and lost the next reusable copy. With a one-second-per-lookup virtual clock, the current and predecessor cases reported six failures across both scopes, including a separate update requiring validation. `0f4a18d` checks permission before the read and uses the post-read permission when choosing. Continue past an expired copy. No publisher request or change of default during review. Both focused tests, 260 expanded tests and the same seven driver scenarios passed. Five expiry and supersession cases passed five consecutive runs. Local filtered logs include `r2-previous-expiry-red-both.log`, `r2-previous-expiry-green.log`, `r2-previous-expiry-expanded.log` and `r2-expiry-repeats.log`.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'savedReviewChecksForAnAlternativeWhenTheCurrentCopyExpiresDuringVerification|savedReviewSkipsAPredecessorExpiringDuringVerification'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PublisherCheckTests|SavedActivationTests|SavedUpdateTests|ValidatedViewTests|ReaderReconnectTests|SavedReviewTests|FirstLinkViewTests|ApprovedLinkTests|OnlineOpeningTests|RevisionActivationTests|ReaderRevisionTests|WindowLinkTests|PolicyRevocationTests|SavedLinkSceneTests|ReaderWindowTests|RevisionChoiceTests|DownloadRetentionTests|LinkRemovalTests|LinkedListTests|OnlineCheckTests|LinkManagementSceneTests|RollbackTests|CatalogPressureTests|ReadingHistoryTests|RevisionMappingTests|PolicyRestartTests|ReaderRecheckTests|LinkManagementTests|ReaderRetentionTests|ReaderRestorationTests|WindowRecoveryTests|LibraryStorageTests|ReaderLibraryTests|LibraryChangesTests|LibraryAvailabilityTests|SupersededLinkTests|PolicyExpiryTests|LibraryPreviewTests|OnlineConsentTests'
for pass in 1 2 3 4 5
do
  scripts/test-swift --skip-build --filter 'savedReviewChecksForAnAlternativeWhenTheCurrentCopyExpiresDuringVerification|savedReviewSkipsAPredecessorExpiringDuringVerification|SupersededLinkTests'
done
```

Staged and strict format checks passed. Requested an independent review of R2/R4 at `0f4a18d`. Integrated, native, signed and hosted evidence remains pending.

## 29 December 2026 · M4 revocation and Library rows

Review at `d625f86` cleared the earlier observer revocation and end-of-publication controls. It found another timing boundary when the **worker** stopped during status lookup. The private checks used generated manuals, isolated storage, injected grants and bounded clocks. They asserted only availability. No captures, live grants or private profiles.

- **Failed**. The private item and preview still reported Checking after worker revocation or completion, four failures. Holding the window clock also showed a cached cover and its page count could pass the old grant check despite revocation, two more failures. `92a1cc1` checks revocation after the deadline, consistent with the storage key check, without nesting locks. **Passed** 128 tests and seven scenarios. Two worker completion cases still failed.
- **Passed** at `48e3d2c`. Recheck registration after looking up the worker and directory. All 89 tests and four scenarios passed. Preserve the interrupted reservation on disk.
- **Failed**. A separate cache-policy lookup could also outlive a grant or retired listing. Seven failed assertions across a 12-way controlled matrix of image, count and position, two clocks and two withdrawal events. `6a2ba6f` evaluates policy first, then the window grant and the row lifetime. The same authority checks apply during rendering and cached access. **Passed** nine preview tests, 173 expanded tests and seven scenarios.
- **Failed**. Withdrawing a row during deadline lookup still allowed the in-flight local position and linked title, two failures. `f89430b` checks row lifetime after the grant in both accessors. **Passed** 126 tests and six scenarios. All four timing tests passed five times. Strict lint and staged checks passed.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryPreviewTests|WindowProtectionTests|DeviceAuthenticatorTests|LibraryCredentialsTests|MacOwnerChallengeTests|WindowSessionTests|PrivateProgressTests|PrivateReaderTests|PrivateGateTests|PrivateLibraryTests|ReadingWarningTests|PrivateRemovalTests|WindowRecoveryTests|PublisherCheckTests|LibraryChangesTests|WindowLinkTests|privateReader|privateOpening|privateGate|privateWindows|privateLifecycle|privateFind|PolicyRevocationTests|ReaderRecheckTests|SealedWarningTests|DirectoryLeaseTests|RevisionLeaseTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryPreviewTests|PublisherCheckTests|ScheduledPassTests|WindowProtectionTests|ReaderRecheckTests|LinkCheckTests|LinkStatusTests|LinkUpdateTests|RefreshScheduleTests|DownloadRetentionTests|CatalogPressureTests|PublisherRouteTests|PolicyRevocationTests|LinkManagementSceneTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryPreviewTests|WindowProtectionTests|DeviceAuthenticatorTests|LibraryCredentialsTests|MacOwnerChallengeTests|WindowSessionTests|PrivateProgressTests|PrivateReaderTests|PrivateGateTests|PrivateLibraryTests|ReadingWarningTests|PrivateRemovalTests|WindowRecoveryTests|PublisherCheckTests|LibraryChangesTests|WindowLinkTests|privateReader|privateOpening|privateGate|privateWindows|privateLifecycle|privateFind|PolicyRevocationTests|ReaderRecheckTests|SealedWarningTests|DirectoryLeaseTests|RevisionLeaseTests|RememberedFileTests|ReaderLibraryTests|LibraryStorageTests|LocalProgressTests|LibraryAvailabilityTests|ReaderRetentionTests|LocalBookmarkTests|DownloadRetentionTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryPreviewTests|WindowProtectionTests|ReaderLibraryTests|LibraryStorageTests|LocalProgressTests|LibraryAvailabilityTests|ReaderRetentionTests|LocalBookmarkTests|DownloadRetentionTests|LibraryChangesTests|RememberedFileTests|LocalReviewTests|LocalOpeningTests|LinkRemovalTests|LinkedListTests|BookmarkVisitTests|WindowSessionTests|PrivateProgressTests|PersonalBookmarkTests'
for pass in 1 2 3 4 5
do
  scripts/test-swift --skip-build --filter 'withdrawnLibraryMetadataStaysHiddenAfterTheWindowDeadlineCheck|privateLinkedRowRechecksTheListingAndGrantAfterClockLookup|privateStatusStopsCheckingWhenTheWorkerEndsDuringActivityLookup|privateStatusRejectsARevokedOrCancelledObserverDuringActivityLookup'
done
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in private-lock private-removal linked-refresh policy-restart linked-storage linked-online cold-restart
do
  .build/debug/unbound-driver run "$scenario" --json
done
for scenario in linked-refresh linked-schedule policy-restart private-lock
do
  .build/debug/unbound-driver run "$scenario" --json
done
for scenario in local-restart bookmarks private-lock private-removal linked-storage policy-restart
do
  .build/debug/unbound-driver run "$scenario" --json
done
```

Use the test selections in commit order above. Driver groups were first, second, first and third respectively. Local filtered logs under ignored `.build/M4/` include `r5-worker-stopped-red.log`, `r5-permit-after-clock-red.log`, `r5-grant-expanded.log`, `r5-worker-after-authorization.log`, `r5-worker-post-check.log`, `r5-cover-expanded-red.log`, `r5-cover-gate-checks.log`, `r5-row-title-red.log`, `r5-row-title-green.log` and `r5-clock-repeats.log`. Requested a fresh authorization review at `0f4a18d`. A separate subscriber notification investigation, full integrated lanes and hardware testing remain open.

## 29 December 2026 · M4 last input before a command or close

Independent reviews at `5d9cfe1` and `d625f86` identified R3 cases where the visible passage could still lose to earlier work. Same Mac, synthetic reference manual, isolated ordinary and private windows. Counts below are integrated, filtered Swift runs. The driver group below passed after each change. No persisted fields changed.

| Revision | Failed controls and response | Local result |
| --- | --- | --- |
| `27031a5` | 18 failures closing or quitting before Original settled. Waiting alone lost focused progress four times. Recording focus still missed a later peer edit. Reusing the whole order lost two style changes. Wait for the accepted position on ordinary remembered windows, preserve its original focus order and capture current style. Private closure still revokes immediately. | 122 passed |
| `fe364fa` | 12 failures when a peer chose Forget during mapping. Include pending Original input in the file reservation check and require renewed confirmation. | 158 passed |
| `96659bd` | Ten assertions failed when a page turned during extraction of a Find destination. Recheck the request and viewport at the last point before moving. | 110 passed |
| `e86d890` | Four failures adding a bookmark immediately after selecting text in Reader, including during neighbor preparation. Resolve the selection from the authorized slice already on screen before returning to AppKit. | 240 passed |
| `b9119ec` | Twelve initial failures with overlapping PDFKit page and selection events. Later controls found a swallowed center change and a superseded fallback. A two-window close control failed three times before integration, then twice when the selection was rejected but its order survived. Keep the exact mapped offset or the observed page when the header is omitted. Only the accepted notification orders the edit. | 259 passed |

Four Reader and eight Original timing tests each passed five consecutive runs. Inspected all 18 ordinary Reader and Bookmarks images in Light and Dark. Text, narrow recovery actions, consent, confirmation and increased contrast remained legible. The fixture with no client has Open URL disabled. After the Original changes, eight Reader and two Find previews were byte-identical to their inspected controls. No private captures. Strict formatting and staged checks passed. Live keyboard delivery, closing real windows, VoiceOver and the final integrated lanes remain open.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderClosingTests|WindowProgressTests|ReadingHistoryTests|WindowSessionTests|PrivateProgressTests|LocalProgressTests|ViewportTests|ReaderWarningTests|ReaderRestorationTests|WindowRecoveryTests|OriginalReaderTests|WindowProtectionTests|ReaderBookmarkTests|OpeningNavigationTests|WindowReadingTests|BookmarkSceneTests|RememberedReplacementTests|LibraryChangesTests|WindowBookmarksTests|ReaderRemovalTests|WindowFindTests|ProgressiveReadingTests|ReadingPresentationTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderClosingTests|WindowProgressTests|ReadingHistoryTests|WindowSessionTests|PrivateProgressTests|LocalProgressTests|ViewportTests|ReaderWarningTests|ReaderRestorationTests|WindowRecoveryTests|OriginalReaderTests|WindowProtectionTests|ReaderBookmarkTests|OpeningNavigationTests|WindowReadingTests|BookmarkSceneTests|RememberedReplacementTests|LibraryChangesTests|WindowBookmarksTests|ReaderRemovalTests|WindowFindTests|ProgressiveReadingTests|ReadingPresentationTests|RemovalTests|LocalReviewTests|LibraryAvailabilityTests|RememberedFileTests|ReaderLibraryTests|LibraryChangesTests|LocalRemovalTests|ReaderLibraryRemovalTests|LocalScreenTests|LibraryStorageTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'WindowFindTests|DocumentSearchTests|ReaderWarningTests|SourceSelectionTests|OriginalReaderTests|FindSceneTests|ViewportTests|ReaderClosingTests|FileRemovalTests|WindowSessionTests|WindowProgressTests|OpeningNavigationTests|ReadingPresentationTests|ReadingWarningTests|ProgressiveReadingTests|BookmarkSceneTests|WindowReadingTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReadingWarningTests|returningFromAGraphicsWarning|ReadingPresentationTests|WindowFindTests|DocumentSearchTests|WindowProgressTests|ProgressiveReadingTests|BookmarkVisitTests|ReaderCanvasTests|OriginalReaderTests|ViewportTests|ReaderRestorationTests|SourceSelectionTests|StyleSceneTests|FieldEditorTests|privateReader(Reopens|Clears|Survives)|ReaderWarningTests|SourcePDFTests|PrivateReaderTests|WindowSessionTests|OpeningNavigationTests|WindowReadingTests|BookmarkSceneTests|ReaderRevisionTests|DocumentLifetimeTests|FindSceneTests|ReaderBookmarkTests|WindowBookmarksTests|ReaderRecheckTests|PrivateProgressTests|LocalProgressTests|ReaderRetentionTests|LocalScreenTests|ClosingReaderTests|ReaderClosingTests|FileRemovalTests|ForgetWindowTests|ReadingHistoryTests|LibraryChangesTests|WindowDestinationTests|InterruptedSaveTests|LocalReviewTests|NativeReaderTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReadingWarningTests|returningFromAGraphicsWarning|ReadingPresentationTests|WindowFindTests|DocumentSearchTests|WindowProgressTests|ProgressiveReadingTests|BookmarkVisitTests|ReaderCanvasTests|OriginalReaderTests|ViewportTests|ReaderRestorationTests|SourceSelectionTests|StyleSceneTests|FieldEditorTests|privateReader(Reopens|Clears|Survives)|ReaderWarningTests|SourcePDFTests|PrivateReaderTests|WindowSessionTests|OpeningNavigationTests|WindowReadingTests|BookmarkSceneTests|ReaderRevisionTests|DocumentLifetimeTests|FindSceneTests|ReaderBookmarkTests|WindowBookmarksTests|ReaderRecheckTests|PrivateProgressTests|LocalProgressTests|ReaderRetentionTests|LocalScreenTests|ClosingReaderTests|ReaderClosingTests|FileRemovalTests|ForgetWindowTests|ReadingHistoryTests|LibraryChangesTests|WindowDestinationTests|InterruptedSaveTests|LocalReviewTests|NativeReaderTests|PrivateGateTests|WindowProtectionTests|ReaderLibraryTests|LibraryAvailabilityTests|ReadingProgressTests|NativeSelectionTests|OriginalPageTests|LocalRemovalTests'
for pass in 1 2 3 4 5
do
  scripts/test-swift --skip-build --filter 'quickBookmarkCapturesTheVisibleReaderSelectionWithoutYielding|quickBookmarkUsesAnAlreadyDrawnPassageWhileReaderExpands|turningAPageDuringFindDestinationExtractionKeepsTheNewPosition|nativeMovementDuringForgetCannotLeaveTheWindowAheadOfItsSavedPosition'
  scripts/test-swift --skip-build --filter 'readerClosingPreservesTheOrderOfTheAcceptedOriginalInput|overlappingOriginalPageAndSelectionKeepTheMostPreciseMappedPosition|aLaterCenterSupersedesThePageBehindARejectedOriginalSelection|anOriginalSelectionDoesNotConsumeADelayedCenterChange|selectingOnTheNotebookPageBeforeTheViewportCatchesUp|readerClosingKeepsTheOriginalTurnAndNewStyleWithoutPromotingBackgroundInput|readerClosingKeepsANewerFocusedSelectionInAnotherWindow|readerClosingFollowsANewerTurnWhenAnOlderSelectionIsCancelledDuringFlush'
done
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in reader-smoke local-restart bookmarks private-lock
do
  .build/debug/unbound-driver run "$scenario" --json
done
scripts/ui preview reader
scripts/ui preview bookmarks
scripts/ui preview find
```

Local filtered output in ignored `.build/M4/` includes `r3-close-order.log`, `r3-forget-input.log`, `r3-post-visit.log`, `r3-reader-fast-red.log`, `r3-reader-order-expanded.log`, `r3-reader-fast-repeat.log`, `r3-turn-order-red.log`, `r3-turn-order-combined-red.log`, `r3-turn-order-expanded.log` and `r3-turn-order-repeat.log`.

## 29 December 2026 · M4 publisher restrictions and live checks

Independent review at `0f4a18d` identified two policy gaps and a narrower status race. The earlier review at `d625f86` found a lost notification. Local checks used two isolated windows, synthetic ordinary and protected PDFs, virtual time and a loopback publisher. No private captures. The active reading revision stays open. None of these changes replace the PDF, change the storage format or accept a newer version.

| Revision | Failed control and response | Integrated result |
| --- | --- | --- |
| `d5b733d` | 40 assertions failed in the isolated worktree and again here. A cached row survived the policy journal and catalog commit until UI delivery. Revoke its lifetime before journaling restrictions on the default. Keep the final change notification and leave unrelated revisions available. | 7 focused, 225 expanded. Three withdrawal tests passed five runs. |
| `4cc04d0` | The cover, page count and position could pass the exact 60-second publisher deadline during a window check. Require eligibility on both sides. A deliberate removal of the final lock check also failed three assertions. Restored the check. | 6 focused, 184 expanded including the additional lock and retirement controls. |
| `240fbb2` | Five assertions failed when expiry occurred during worker lookup. Sample policy after both grants and use the same result for status and preview. Preserve the request to pin. | 4 focused, 207 expanded. |
| `9ad4b02` | Four failures finishing or revoking a worker during the final observer check. Keep its weak identity and confirm both registration and revocation after the check. | 10 focused, 208 expanded. All ten passed five further runs. |
| `f83f169` | The isolated worktree reproduced 16 failures across four cases. A peer could invalidate a completed inspection before its owner resumed. Release the owner and join or start a local inspection. Only apply a reservation error to its own inspection. Removing the error guard failed a control. | 4 focused, 122 expanded. |
| `a03f0ac` | Ignoring late delivery in the isolated worktree failed four expiry assertions. Advance the clock at the 304 and 404 delivery boundary, preserving the original check time. | 8 focused, 122 expanded. All eight passed five further runs here and ten in isolation. |

For the first four changes all eight isolated scenarios passed before each commit. For the last two, the four check and scheduling scenarios passed before each commit. The disclosure controls include unchanged defaults, no-cache, no-store, expired must-revalidate, a retained pin request, exact request counts and no silent change of reading revision. Synthetic tokens do not qualify hardware authentication.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PublisherWithdrawalTests|libraryPreviewWithdrawsPublishedArtworkWhenRevalidationChangesReuse|onlineWithdrawalOfAnOlderRevisionKeepsTheNewDefaultAndItsPin|withdrawnCopiesArePurgedAfterLateLockAndFailedUnlinksAreRetried|aBusyPolicyRecordCannotDiscardARestrictionWhenFinishingACheck'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PublisherWithdrawalTests|PolicyRevocationTests|RevalidationTests|PublisherCheckTests|LibraryPreviewTests|LibraryChangesTests|LibraryStorageTests|ReaderLibraryTests|LibraryAvailabilityTests|DownloadRetentionTests|OnlineCheckTests|RefreshReservationTests|WindowLinkTests|RefreshScheduleTests|PublisherRouteTests|ReaderRetentionTests|WindowProtectionTests|PrivateProgressTests|SealedWarningTests|CatalogPressureTests|StoredBookmarkTests|PersonalBookmarkTests|ReaderRecheckTests|LinkRemovalTests|LinkedListTests|StorageRecoveryTests|LibraryDownloadTests|LinkManagementSceneTests|WindowRecoveryTests|OfflineLibraryTests|SavedActivationTests|ValidatedViewTests|ReaderReconnectTests|PolicyRestartTests|WithdrawalTests|RevisionLeaseTests|DirectoryLeaseTests|ReclamationTests|DownloadAdmissionTests|PublishedPreviewTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'privateRowHonorsPublisherExpiryDuringTheWindowDeadlineCheck|privateLinkedRowRechecksTheListingAndGrantAfterClockLookup|withdrawnLibraryMetadataStaysHiddenAfterTheWindowDeadlineCheck|PublisherWithdrawalTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryPreviewTests|WindowProtectionTests|DeviceAuthenticatorTests|LibraryCredentialsTests|MacOwnerChallengeTests|WindowSessionTests|PrivateProgressTests|PrivateReaderTests|PrivateGateTests|PrivateLibraryTests|ReadingWarningTests|PrivateRemovalTests|WindowRecoveryTests|PublisherCheckTests|LibraryChangesTests|WindowLinkTests|privateReader|privateOpening|privateGate|privateWindows|privateLifecycle|privateFind|PolicyRevocationTests|ReaderRecheckTests|SealedWarningTests|DirectoryLeaseTests|RevisionLeaseTests|RememberedFileTests|ReaderLibraryTests|LibraryStorageTests|LocalProgressTests|LibraryAvailabilityTests|ReaderRetentionTests|LocalBookmarkTests|DownloadRetentionTests|PublisherWithdrawalTests|PolicyExpiryTests|SessionPermitTests|PreviewTests|RevalidationTests|PublisherActivityTests|PrivateLibraryRemovalTests|MacAuthenticationTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'privateStatusUsesThePolicyAtDeliveryAfterLookingUpPublisherActivity|privateStatusRejectsARevokedOrCancelledObserverDuringActivityLookup|privateStatusStopsCheckingWhenTheWorkerEndsDuringActivityLookup|privateRowHonorsPublisherExpiryDuringTheWindowDeadlineCheck'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryPreviewTests|WindowProtectionTests|DeviceAuthenticatorTests|LibraryCredentialsTests|MacOwnerChallengeTests|WindowSessionTests|PrivateProgressTests|PrivateReaderTests|PrivateGateTests|PrivateLibraryTests|ReadingWarningTests|PrivateRemovalTests|WindowRecoveryTests|PublisherCheckTests|LibraryChangesTests|WindowLinkTests|privateReader|privateOpening|privateGate|privateWindows|privateLifecycle|privateFind|PolicyRevocationTests|ReaderRecheckTests|SealedWarningTests|DirectoryLeaseTests|RevisionLeaseTests|RememberedFileTests|ReaderLibraryTests|LibraryStorageTests|LocalProgressTests|LibraryAvailabilityTests|ReaderRetentionTests|LocalBookmarkTests|DownloadRetentionTests|PublisherWithdrawalTests|PolicyExpiryTests|SessionPermitTests|PreviewTests|RevalidationTests|PublisherActivityTests|PrivateLibraryRemovalTests|MacAuthenticationTests|RefreshScheduleTests|ReaderMonitoringTests|WindowLinkSettingTests|OnlineCheckTests|SavedReviewTests|LibraryDownloadTests|LinkStatusTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'privateRowHonorsPublisherExpiryDuringTheWindowDeadlineCheck|privateLinkedRowRechecksTheListingAndGrantAfterClockLookup|withdrawnLibraryMetadataStaysHiddenAfterTheWindowDeadlineCheck|PublisherWithdrawalTests|privateStatus'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'cancellingASubscriberAtPublicationKeepsThePublisherResult|publisherChangeAfterTheSettingInspectionRestoresTheSavedControls|onlyTheCurrentInspectionCanReportAReservationFailure|leavingASharedCheckDoesNotReportTheOtherReaderAsInterrupted'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'WindowLinkTests|WindowLinkSettingTests|PublisherCheckTests|ScheduledPassTests|WindowProtectionTests|ReaderRecheckTests|LinkCheckTests|LinkStatusTests|LinkUpdateTests|RefreshScheduleTests|WindowRecoveryTests|DownloadRetentionTests|CatalogPressureTests|PublisherRouteTests|PolicyRevocationTests|LinkManagementSceneTests|LinkSettingsTests|ReaderRevisionTests|ReaderMonitoringTests|LibraryPreviewTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'cancellingASubscriberAtPublicationKeepsThePublisherResult|publisherChangeAfterTheSettingInspectionRestoresTheSavedControls|onlyTheCurrentInspectionCanReportAReservationFailure|leavingASharedCheckDoesNotReportTheOtherReaderAsInterrupted|windowLinkRejectsLateChecksAfterCancellationOrLock|privateStatusRejectsARevokedOrCancelledObserverDuringActivityLookup|activePublisherCheckPreservesCrashRecoveryWithoutReportingAPeerFailure|cancellingOneCheckUnsubscribesWithoutInterruptingTheOther'
for pass in 1 2 3 4 5
do
  scripts/test-swift --skip-build --filter 'PublisherWithdrawalTests'
  scripts/test-swift --skip-build --filter 'privateRowHonorsPublisherExpiryDuringTheWindowDeadlineCheck|privateLinkedRowRechecksTheListingAndGrantAfterClockLookup|withdrawnLibraryMetadataStaysHiddenAfterTheWindowDeadlineCheck|PublisherWithdrawalTests|privateStatus'
  scripts/test-swift --skip-build --filter 'cancellingASubscriberAtPublicationKeepsThePublisherResult|publisherChangeAfterTheSettingInspectionRestoresTheSavedControls|onlyTheCurrentInspectionCanReportAReservationFailure|leavingASharedCheckDoesNotReportTheOtherReaderAsInterrupted|windowLinkRejectsLateChecksAfterCancellationOrLock|privateStatusRejectsARevokedOrCancelledObserverDuringActivityLookup|activePublisherCheckPreservesCrashRecoveryWithoutReportingAPeerFailure|cancellingOneCheckUnsubscribesWithoutInterruptingTheOther'
done
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in policy-restart private-lock private-removal linked-refresh linked-storage linked-online offline-version cold-restart
do
  .build/debug/unbound-driver run "$scenario" --json
done
for scenario in linked-refresh linked-schedule policy-restart private-lock
do
  .build/debug/unbound-driver run "$scenario" --json
done
```

Local sanitized logs under ignored `.build/M4/` use the prefixes `r5-withdrawal-`, `r5-row-expiry-`, `r5-status-expiry-`, `r5-worker-final-`, `r5-terminal-integrated-` and `r5-terminal-expiry-`. The isolated terminal controls used the same focused filter with `--jobs 3`. Strict changed-file lint and staged whitespace checks passed. Independent recheck and candidate-wide verification remain separate.

## 29 December 2026 · M4 stale opens and passage choices

Independent review at `0f4a18d` identified three R2 cases and one R4 case. Same Mac, isolated synthetic PDFs and controlled publisher. The expanded selections below include the focused regressions.

- `46e9aaa` · **Passed** 6 focused and 297 expanded. Forget during first-page extraction failed 24 assertions across repeat Open URL, Library and restoration in ordinary and private windows. Try Again could contact the publisher and register the forgotten link. Bind the open to the saved document as soon as it is known, including concurrent installation, and withdraw the retry on removal. An intermediate choice of recovery action broke the Manage route. The corrected reconnect route passed that control. The six cases passed five additional runs.
- `26cacbd` · **Passed** 7 focused and 303 expanded. The isolated regression failed six assertions. Roll back to A in a peer while reconnecting to B, then deliver a no-cache 304. A fresh Library open offers a local retry of A. A restored window still follows its explicit choice of B. Both paths preserve the Library default and the three requests.
- `6c6faa9` · **Passed** 4 focused and 307 expanded. The isolated worktree reproduced ten failures on a public 304, four with a retained control and three with a missing page. Refresh the action on the same open ticket after validation. A reusable result permits an offline choice with three requests. No-cache retains the fourth validation. A stale selection cannot overwrite a newer position, and the 30-second renewed deadline is enforced. Ten timing tests passed five times in each checkout.
- `b7e50ce` · **Passed** 19 passage tests and 171 expanded. A 161-character restyled heading silently confirmed a conflicting quote before the fix. Removing the guard reproduced two failures including a 256-character historical heading with nonoverlapping excerpts. Do not treat a 96-character suffix as independent corroboration when a section may be clipped to 160 characters. Independent neighboring text still permits exact recovery. No field or migration changed.

The isolated reconnect and passage-offer changes passed 261 and 265 tests with the expanded selection from the decisions during revalidation checkpoint and `--jobs 3`. The heading worker passed 168 with the #31 incident selection and the same job limit. All seven link scenarios passed before each R2 commit here and all six passage scenarios before the R4 commit. The #31 investigation remains open. On the combined revision three ordinary recovery scene tests passed. Inspected all ten Light and Dark previews. The host, missing page, reconnect, failed retry, offline alternative and effects on new windows were legible. These offscreen checks leave live window behavior pending.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'readerForgettingACachedLinkDuringOpeningWithdrawsTheRetry|readerRemovalDuringSavedPassageMappingCannotRestoreTheChoice|readerRemovalWithdrawsTheReconnectOfferForAForgottenURL|readerSavedUpdateAsksAgainIfTheAddressNowReturnsAnotherPDF|readerOnlineUpdateOffersExplicitConsentAfterACompleteWithdrawal|publisherFailuresKeepTheReadingAndRetryUsesTheSameApprovedRequest'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'reconnectDuringPeerRollbackFollowsTheLibraryOrRestoredTarget|readerForgettingACachedLinkDuringOpeningWithdrawsTheRetry|readerRemovalDuringSavedPassageMappingCannotRestoreTheChoice|readerRemovalWithdrawsTheReconnectOfferForAForgottenURL|readerSavedUpdateAsksAgainIfTheAddressNowReturnsAnotherPDF|readerOnlineUpdateOffersExplicitConsentAfterACompleteWithdrawal|publisherFailuresKeepTheReadingAndRetryUsesTheSameApprovedRequest'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'savedPassageChoiceUsesThePolicyReturnedByValidation|validatedPassageChoiceRejectsANewerPositionOnTheSamePage|missingSavedPageUsesTheRenewedPolicyBeforeOfferingTheBeginning|validatedPassageChoiceExpiresAtTheRenewedDeadline'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PublisherCheckTests|SavedActivationTests|SavedUpdateTests|ValidatedViewTests|ReaderReconnectTests|SavedReviewTests|FirstLinkViewTests|ApprovedLinkTests|OnlineOpeningTests|RevisionActivationTests|ReaderRevisionTests|WindowLinkTests|PolicyRevocationTests|SavedLinkSceneTests|ReaderWindowTests|RevisionChoiceTests|DownloadRetentionTests|LinkRemovalTests|LinkedListTests|OnlineCheckTests|LinkManagementSceneTests|RollbackTests|CatalogPressureTests|ReadingHistoryTests|RevisionMappingTests|PolicyRestartTests|ReaderRecheckTests|LinkManagementTests|ReaderRetentionTests|ReaderRestorationTests|WindowRecoveryTests|LibraryStorageTests|ReaderLibraryTests|LibraryChangesTests|LibraryAvailabilityTests|SupersededLinkTests|PolicyExpiryTests|LibraryPreviewTests|OnlineConsentTests|ReaderLinkTests|LinkedOpenTests|NetworkOpenTests|FirstOpenTests|ReturningPublisherTests|WindowDestinationTests|WindowProtectionTests|ReaderOpeningTests|LinkDraftTests|FirstLinkTests|ReaderStorageTests'
for pass in 1 2 3 4 5
do
  scripts/test-swift --skip-build --filter 'readerForgettingACachedLinkDuringOpeningWithdrawsTheRetry|readerRemovalDuringSavedPassageMappingCannotRestoreTheChoice|readerRemovalWithdrawsTheReconnectOfferForAForgottenURL|readerSavedUpdateAsksAgainIfTheAddressNowReturnsAnotherPDF|readerOnlineUpdateOffersExplicitConsentAfterACompleteWithdrawal|publisherFailuresKeepTheReadingAndRetryUsesTheSameApprovedRequest'
  scripts/test-swift --skip-build --filter 'SupersededLinkTests|readerRemovalDuringSavedPassageMappingCannotRestoreTheChoice|libraryRecoveryOffersLocalRetryAfterAPeerRollsBackDespiteAPendingUpdate'
done
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PassageContextTests|PassageTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PassageContextTests|PassageTests|RevisionMappingTests|RevisionActivationTests|RevisionChoiceTests|SavedActivationTests|RollbackTests|LocalReplacementTests|RememberedReplacementTests|SavedReplacementTests|BookmarkVisitTests|PersonalBookmarkTests|WindowBookmarksTests|ReaderRevisionTests|ReaderBookmarkTests|ordinarySceneBookmarksAskBeforeChoosingAnUnresolvedPassage|DetachedRevisionTests|RevisionLeaseTests|SavedUpdateTests|SavedReviewTests|SavedChangeSceneTests|SavedLinkSceneTests|LibraryRevisionTests|LocalReviewTests|LocalBookmarkTests|BookmarkSceneTests|ReaderReconnectTests'
UNBOUND_PREVIEW_RUN="$(uuidgen | tr '[:upper:]' '[:lower:]')" UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneSavedLinkDoesNotOfferAMissingPageTwiceOrSilentlyStartElsewhere|ordinarySceneSavedLinkNamesTheHostBeforeReconnectingAndOffersRetry|ordinarySceneOfflineRecoveryOffersPreviousVersionBesidePublisherAction'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in linked-refresh linked-storage linked-online offline-version policy-restart cold-restart private-lock
do
  .build/debug/unbound-driver run "$scenario" --json
done
for scenario in local-restart bookmarks linked-refresh offline-version cold-restart reader-smoke
do
  .build/debug/unbound-driver run "$scenario" --json
done
```

Local sanitized logs under ignored `.build/M4/` use `r2-approval-removal-`, `r2-rollback-reconnect-`, `r2-renew-reconnect-`, `r4-clipped-` and `r2-final-recovery-preview.log`. Strict changed-file lint and staged whitespace checks passed. Requested a new review at the combined revision.

## 29 December 2026 · M4 document switching, Remember and manual selection

Independent review at `a5da742` found two remaining opportunities to lose a position and two misleading indications. Same Mac, synthetic reference manual, separate Library and window grants. The isolated worktrees reproduced failures before each change. Retested each patch on this branch with the same four isolated driver scenarios.

- `75ed02e` · **Passed** the switch regression and 130 expanded tests. Switching documents twice reproduced 16 failures per run before the fix. Drain the last tracked Original mapping before installing a new PDF. Recheck the grant and ticket, preserve a superseding turn and handle cancellation, failed saves and private lock.
- `4517ba0` · **Passed** 13 focused and 243 expanded tests, with the 13 cases passing five more times. Five initial failures spanning Remember, six with a stronger focus control, then two additional failures with a selection during registration. Retain the accepted focus, reserve ordering at registration and honor later peer input. Background restoration does not claim focused progress.
- `1e53f50` · **Passed** the selection regression and 248 expanded tests. Nine assertions initially failed and an intermediate fix still mishandled duplicate notifications. A manual selection at the same starting character replaces the old Find highlight without scrolling. Checked both mode switches and returns from a graphics warning.
- `0b11ea2` · **Passed** 8 focused and 254 expanded, with the eight cases passing five further runs. Six failures before the fix. Withhold saved feedback until an Original input settles. Keep Retry actionable on failure. Private lock clears pending input immediately.

Each expanded run included the four driver checks below as a separate step. The two view changes each passed the ordinary Reader and Find previews. All ten Light and Dark images from each rerun were byte-identical to the inspected set at the last input checkpoint. Inspected four additional ordinary toolbar captures from the isolated worktree. The pending spinner and saved checkmark changed as expected.

**Open observations.** The selected mode was blank in hidden toolbar captures. A stock SwiftUI segmented toolbar picker reproduced it in both appearances for both selected segments. All 1,760 sampled pixels over the selected label were transparent in both controls. Inline controls remained readable. Verify the actual window before drawing a contrast conclusion. The pending page number was also wrong. Five settled navigation controls passed, but all five held cases navigated and saved relative to the old page. Starting at page 2 and seeing page 3, Next selected 3 and Previous selected 1. A separate four-case regression failed twice with 16 assertions per run. Requested a fix. Neither the probe nor the SwiftPM view tests replace live keyboard and VoiceOver coverage.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'switchingDocumentsDrainsTheLastOriginalTurn'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderClosingTests|OpeningNavigationTests|WindowSessionTests|WindowProgressTests|LocalProgressTests|ReaderRetentionTests|ReaderRestorationTests|FileRemovalTests|ForgetWindowTests|ReadingPresentationTests|ReadingWarningTests|WindowFindTests|WindowBookmarksTests|WindowReadingTests|PrivateProgressTests|WindowProtectionTests|OriginalReaderTests|ReaderWarningTests|ProgressiveReadingTests|RememberedFileTests|ReaderRequestTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'switchingDocumentsDrainsTheLastOriginalTurn|rememberingDuringOriginalMapping|readerClosingPreservesTheOrderOfTheAcceptedOriginalInput|readerClosingFollowsANewerTurnWhenAnOlderSelectionIsCancelledDuringFlush|readerClosingKeepsTheOriginalTurnAndNewStyleWithoutPromotingBackgroundInput|readerClosingRevokesUnmappedPrivateInputBeforeCloseOrQuit|readerClosingDoesNotWaitForTemporaryOrCancelledOriginalInput|readerRemovalRequiresFreshConsentAfterPendingOriginalInput|readerRemovalIgnoresACancelledOrRevokedOriginalTurn|aLaterCenterSupersedesThePageBehindARejectedOriginalSelection|overlappingOriginalPageAndSelectionKeepTheMostPreciseMappedPosition'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderClosingTests|OpeningNavigationTests|WindowSessionTests|WindowProgressTests|LocalProgressTests|ReaderRetentionTests|ReaderRestorationTests|FileRemovalTests|ForgetWindowTests|ReadingPresentationTests|ReadingWarningTests|WindowFindTests|WindowBookmarksTests|WindowReadingTests|PrivateProgressTests|WindowProtectionTests|OriginalReaderTests|ReaderWarningTests|ProgressiveReadingTests|RememberedFileTests|ReaderRequestTests|ReaderWindowTests|ReadingHistoryTests|WindowDestinationTests|WindowRecoveryTests|ReaderBookmarkTests|PrivateReaderTests|PrivateGateTests|ReaderRevisionTests|LibraryChangesTests|LocalBookmarkTests|ForgetLocalTests|SourceSelectionTests|BookmarkSceneTests|ReaderRecheckTests|LocalReviewTests|ViewportTests|ReaderCanvasTests|BookmarkVisitTests|PersonalBookmarkTests|DocumentLifetimeTests|LocalScreenTests|WindowLibraryTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'manualReaderSelectionSupersedesFindAcrossModeAndWarningReturns'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderWarningTests|ReadingWarningTests|ReadingPresentationTests|WindowFindTests|DocumentSearchTests|WindowProgressTests|ProgressiveReadingTests|BookmarkVisitTests|ReaderCanvasTests|OriginalReaderTests|ViewportTests|ReaderRestorationTests|SourceSelectionTests|StyleSceneTests|FieldEditorTests|SourcePDFTests|PrivateReaderTests|WindowSessionTests|OpeningNavigationTests|WindowReadingTests|BookmarkSceneTests|DocumentLifetimeTests|FindSceneTests|ReaderBookmarkTests|WindowBookmarksTests|PrivateProgressTests|LocalProgressTests|ReaderRetentionTests|LocalScreenTests|ReaderClosingTests|FileRemovalTests|ForgetWindowTests|ReadingHistoryTests|LibraryChangesTests|WindowDestinationTests|InterruptedSaveTests|LocalReviewTests|NativeReaderTests|PrivateGateTests|WindowProtectionTests|ReaderLibraryTests|LibraryAvailabilityTests|ReadingProgressTests|NativeSelectionTests|OriginalPageTests|LocalRemovalTests|CoveredReaderTests|ReaderDefaultsTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'manualReaderSelectionSupersedesFindAcrossModeAndWarningReturns|fileButtonWithholdsSavedConfirmationUntilOriginalInputSettles|fileButtonKeepsRetryAvailableWhileOriginalInputIsPending|returningFromAGraphicsWarningRestoresTheExactFindSelection|quickBookmarkCapturesTheVisibleReaderSelectionWithoutYielding|quickBookmarkUsesAnAlreadyDrawnPassageWhileReaderExpands|originalFindAlignmentAndRedrawPreserveTheMatchUntilAnotherSelection|nativeMovementDuringForgetCannotLeaveTheWindowAheadOfItsSavedPosition'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderClosingTests|FileRemovalTests|ReaderControlsTests|ReaderRetentionTests|LocalReviewTests|ReaderRestorationTests|WindowProgressTests|LocalProgressTests|PrivateProgressTests|ReaderBookmarkTests|OriginalReaderTests|WindowProtectionTests|PrivateReaderTests|WindowSessionTests|RememberedFileTests|ReaderRequestTests|ReaderWarningTests|ReadingWarningTests|ReadingPresentationTests|WindowFindTests|ProgressiveReadingTests|ViewportTests|ReaderCanvasTests|SourceSelectionTests|BookmarkSceneTests|FieldEditorTests|ReaderDefaultsTests|ReaderLibraryTests|LibraryChangesTests|WindowBookmarksTests|WindowRecoveryTests|OpeningNavigationTests|WindowReadingTests|LocalRemovalTests|ForgetWindowTests|ReadingHistoryTests|InterruptedSaveTests|LibraryAvailabilityTests|NativeReaderTests|PrivateGateTests|CoveredReaderTests|ReaderWindowTests|RememberedReplacementTests|RecoveryNoticeTests'
for pass in 1 2 3 4 5
do
  scripts/test-swift --skip-build --filter 'switchingDocumentsDrainsTheLastOriginalTurn|rememberingDuringOriginalMapping|readerClosingPreservesTheOrderOfTheAcceptedOriginalInput|readerClosingFollowsANewerTurnWhenAnOlderSelectionIsCancelledDuringFlush|readerClosingKeepsTheOriginalTurnAndNewStyleWithoutPromotingBackgroundInput|readerClosingRevokesUnmappedPrivateInputBeforeCloseOrQuit|readerClosingDoesNotWaitForTemporaryOrCancelledOriginalInput|readerRemovalRequiresFreshConsentAfterPendingOriginalInput|readerRemovalIgnoresACancelledOrRevokedOriginalTurn|aLaterCenterSupersedesThePageBehindARejectedOriginalSelection|overlappingOriginalPageAndSelectionKeepTheMostPreciseMappedPosition'
  scripts/test-swift --skip-build --filter 'manualReaderSelectionSupersedesFindAcrossModeAndWarningReturns|fileButtonWithholdsSavedConfirmationUntilOriginalInputSettles|fileButtonKeepsRetryAvailableWhileOriginalInputIsPending|returningFromAGraphicsWarningRestoresTheExactFindSelection|quickBookmarkCapturesTheVisibleReaderSelectionWithoutYielding|quickBookmarkUsesAnAlreadyDrawnPassageWhileReaderExpands|originalFindAlignmentAndRedrawPreserveTheMatchUntilAnotherSelection|nativeMovementDuringForgetCannotLeaveTheWindowAheadOfItsSavedPosition'
done
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in reader-smoke local-restart bookmarks private-lock
do
  .build/debug/unbound-driver run "$scenario" --json
done
scripts/ui preview reader
scripts/ui preview find
```

Local sanitized logs under ignored `.build/M4/` use `r3-switch-turn-`, `r3-remember-turn-`, `r3-selected-range-` and `r3-file-saved-`. The isolated control at `5ec29d4` used `bash .build/M4/r3-diagnostic.gmGiwOTg/run.sh R3RelativePageTests relativeNavigationStartsFromTheVisibleOriginalPage independent` in its own checkout. Strict changed-file lint and staged checks passed.

## 29 December 2026 · M4 lock boundaries and publisher withdrawal

Independent persistence and authorization review at `a03f0ac` confirmed earlier worker, deadline, listing, cancellation and recovery safeguards by inspection. It identified two additional release concerns in the original implementation. A lock after SQLite commit could leave an authorized peer advertising the wrong default, pin or schedule. Reader could still claim offline access after a policy journal had denied reuse. The Library and Reader must follow the durable policy while an already open PDF remains readable.

- `d02939d` · **Rollback.** Locking the private writer immediately after commit left the peer row and preview live and the list stale (four issues). The store now invalidates peers on a successful commit even when the writer subsequently loses its grant. Before commit the rollback does not publish. The writer still receives a stale result. The first implementation failed Swift 6 compilation due to an escaping closure. The synchronous callback passed the seven focused tests and five repetitions. The broader parallel run **failed** with missing publisher admissions. The same 220 cases passed serially, oldest-first passed alone and the first nine scenarios below passed. See [#31](issue-31.md#29-december-2026--parallel-activation-and-linked-checks) for exact comparison and open cause.
- `22830d9` · **Pin and automatic checks.** Six issues before the fix. Both setting changes now invalidate authorized peers and disabling a schedule stops automatic work after commit even on a late lock. No retry or notification for a rolled-back transaction. Passed 13 focused tests, 132 expanded tests, all ten scenarios below and five runs of the two commit-boundary tests.
- `352f7db` · **Displayed copy.** An isolated test author reproduced 42 issues twice, including a stale schedule write. Integration reproduced 42, then 54 after checking the interim state and matching revalidation. A weak, store-local registry tracks reuse for the displayed revision separately from the default. It withholds status and settings synchronously before writing the denial. No window call occurs under the lock. The already displayed PDF and position survive. A different document and a newer pinned default remain available. No persisted fields changed.
- **Stale Pin comparison.** The first run failed the existing expectation of an asynchronous Pin rejection. The same store now rejects the action immediately. Added a second store with no in-process signal to preserve the original write-time rejection, changed-setting error and successful explicit retry. The combined selection passed 25 tests, 349 expanded tests, nine scenarios and five runs of 13 timing and withdrawal tests.
- `f69573e` · **Revision choices.** Six issues reproduced on updates and previous versions left visible after the offered copy lost offline rights. Bind each choice to the inspected revision before returning it from the store. Reader drops just the affected choices, keeps the displayed copy and restores any permitted actions on reinspection. Passed 37 focused tests, 245 expanded tests and nine scenarios.
- `105f02c` · **Queued schedule.** Four issues reproduced when a control from a separate store enabled automatic checks after withdrawal. The write now validates storage permission on the revision that supplied the control. The original manual preference survives a matching `no-store`. The control with `no-cache` still permits the schedule. Passed 16 focused tests, 153 expanded tests and nine scenarios.

All listed changes passed strict changed-file lint and staged whitespace checks. These are isolated application-layer observations with scripted grants. Signed removal, hardware authentication and live visual and accessibility checks remain pending. A follow-up review of the saved restore prompt and the independent release review are still open.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'linkedListFollowsARollbackWhenTheWriterLocksAtCommit|ActivationBoundaryTests|linkedListRejectsInFlightPreviewAfterRevisionChange|linkedListExpiresTheVisiblePinAndWithdrawsItsStatusOnLock|linkedListWithdrawsTheInspectedRowBeforeAnAsynchronousReload|linkRemovalNeverUnlinksBeforeCommitAndFinishesCleanupAfterLateLock'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'linkedListFollowsOnlyCommittedSettingsAfterTheWriterLocks|linkedListFollowsARollbackWhenTheWriterLocksAtCommit|ActivationBoundaryTests|linkedListRejectsInFlightPreviewAfterRevisionChange|linkedListExpiresTheVisiblePinAndWithdrawsItsStatusOnLock|linkedListWithdrawsTheInspectedRowBeforeAnAsynchronousReload|linkRemovalNeverUnlinksBeforeCommitAndFinishesCleanupAfterLateLock|WindowLinkSettingTests|UpdatePreferenceTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LinkedListTests|LibraryChangesTests|WindowLinkSettingTests|WindowLinkTests|PublisherCheckTests|UpdatePreferenceTests|ScheduledPassTests|LibraryPreviewTests|LinkSettingsTests|WindowProtectionTests|LinkManagementTests|ReaderMonitoringTests|PublisherWithdrawalTests|LinkRemovalTests|ReaderLibraryTests|RememberedLinkTests|LibraryAvailabilityTests|ActivationBoundaryTests|DownloadRetentionTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PublisherWithdrawalTests|WindowLinkTests|WindowLinkSettingTests|ReaderRecheckTests|RevisionLeaseTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryPreviewTests|WindowProtectionTests|DeviceAuthenticatorTests|LibraryCredentialsTests|MacOwnerChallengeTests|WindowSessionTests|PrivateProgressTests|PrivateReaderTests|PrivateGateTests|PrivateLibraryTests|ReadingWarningTests|PrivateRemovalTests|WindowRecoveryTests|PublisherCheckTests|LibraryChangesTests|WindowLinkTests|privateReader|privateOpening|privateGate|privateWindows|privateLifecycle|privateFind|PolicyRevocationTests|ReaderRecheckTests|SealedWarningTests|DirectoryLeaseTests|RevisionLeaseTests|RememberedFileTests|ReaderLibraryTests|LibraryStorageTests|LocalProgressTests|LibraryAvailabilityTests|ReaderRetentionTests|LocalBookmarkTests|DownloadRetentionTests|PublisherWithdrawalTests|PolicyExpiryTests|SessionPermitTests|PreviewTests|RevalidationTests|PublisherActivityTests|PrivateLibraryRemovalTests|MacAuthenticationTests|RefreshScheduleTests|ReaderMonitoringTests|WindowLinkSettingTests|OnlineCheckTests|SavedReviewTests|LibraryDownloadTests|LinkStatusTests|ScheduledPassTests|LinkCheckTests|LinkUpdateTests|CatalogPressureTests|PublisherRouteTests|LinkManagementSceneTests|LinkSettingsTests|ReaderRevisionTests|RefreshReservationTests|StoredBookmarkTests|PersonalBookmarkTests|LinkRemovalTests|LinkedListTests|StorageRecoveryTests|OfflineLibraryTests|SavedActivationTests|ValidatedViewTests|ReaderReconnectTests|PolicyRestartTests|WithdrawalTests|ReclamationTests|DownloadAdmissionTests|PublishedPreviewTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PublisherWithdrawalTests|WindowLinkTests|RevisionChoiceTests|ReaderRevisionTests|RevisionLeaseTests|SavedUpdateTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PublisherWithdrawalTests|WindowLinkTests|WindowLinkSettingTests|RevisionActivationTests|RevisionChoiceTests|RevisionLeaseTests|SavedUpdateTests|SavedActivationTests|SavedReviewTests|ReaderRevisionTests|ReaderReconnectTests|ReaderRecheckTests|RollbackTests|PublisherCheckTests|PolicyRevocationTests|LinkRemovalTests|ValidatedViewTests|ReaderRetentionTests|RevisionMappingTests|WindowProtectionTests|LinkUpdateTests|SavedLinkSceneTests|LinkSettingsTests|LibraryRevisionTests|PreviousVersionsTests|LinkedListTests|OnlineCheckTests|RevalidationTests|DownloadRetentionTests|LibraryAvailabilityTests|SupersededLinkTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'WindowLinkSettingTests|UpdatePreferenceTests|ScheduledPassTests|switchingToManualDuringAJobStopsOnlyAutomaticWork|PublisherWithdrawalTests|linkedListFollowsOnlyCommittedSettingsAfterTheWriterLocks'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LinkedListTests|LibraryChangesTests|WindowLinkSettingTests|WindowLinkTests|PublisherCheckTests|UpdatePreferenceTests|ScheduledPassTests|LibraryPreviewTests|LinkSettingsTests|WindowProtectionTests|LinkManagementTests|ReaderMonitoringTests|PublisherWithdrawalTests|LinkRemovalTests|ReaderLibraryTests|RememberedLinkTests|LibraryAvailabilityTests|ActivationBoundaryTests|DownloadRetentionTests|WindowRecoveryTests|ReaderRecheckTests|PolicyRevocationTests|LinkManagementSceneTests'
for pass in 1 2 3 4 5
do
  scripts/test-swift --skip-build --filter 'linkedListFollowsARollbackWhenTheWriterLocksAtCommit|linkedListFollowsOnlyCommittedSettingsAfterTheWriterLocks'
  scripts/test-swift --skip-build --filter 'PublisherWithdrawalTests|windowLinkSettingsShowAConcurrentPolicyChangeBeforeAllowingAnotherPin|cancellingASubscriberAtPublicationKeepsThePublisherResult|publisherChangeAfterTheSettingInspectionRestoresTheSavedControls|onlyTheCurrentInspectionCanReportAReservationFailure|leavingASharedCheckDoesNotReportTheOtherReaderAsInterrupted|windowLinkRejectsLateChecksAfterCancellationOrLock|privateStatusRejectsARevokedOrCancelledObserverDuringActivityLookup|activePublisherCheckPreservesCrashRecoveryWithoutReportingAPeerFailure|cancellingOneCheckUnsubscribesWithoutInterruptingTheOther'
done
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in linked-refresh linked-storage linked-online offline-version policy-restart cold-restart private-lock private-removal lease-restart linked-schedule
do
  .build/debug/unbound-driver run "$scenario" --json
done
```

Local filtered output under `.build/M4/` uses `r5-activation-`, `r5-setting-`, `r5-reader-withdrawal-`, `r5-reader-choices-` and `r5-reader-schedule-`. The last three scenario runs included `linked-schedule` and omitted `lease-restart` from the ten above.

## 29 December 2026 · M4 reconnect and outstanding URL approvals

Independent R2 review at `b7e50ce` found a 200 response could switch a window to the older revision it had declined, a `304 no-store` could hide a readable peer rollback, and a failed page save could leave authority to fetch a subsequently forgotten link. Same Mac, isolated synthetic PDFs and loopback publisher.

- `560682d` and `f9287f1` · **Passed.** The isolated implementation reproduced six issues for each change. When reconnecting to B while a peer switches the default to A, a 200 containing A cannot install A by implication. A matching withdrawal of B now checks the actual saved target. A fresh Library open offers a local retry of A. Restored windows still distinguish B from the default, with a separate online option when required. Twelve combinations of response, scope and restoration use exactly three requests each. The direct transfer command retains its preexisting contract. Independent worktree checks passed 18 focused and 250 related tests before each commit. Integration passed 18 focused before the first and 253 expanded before the second, with seven scenarios before each.
- `9afed16` · **Passed.** A separate test worker reproduced ten failed assertions in five consecutive runs. Integration reproduced ten, then twenty when a second store was added. The direct approval test with a real synthetic registration produced 16 issues before the fix. Its first draft used a mismatched fixture and is excluded. On successful removal, revoke live submissions for that entered address, scope and physical library. Observe the commit before cleanup, including on a late lock. A rolled-back removal, a new submission, another query or another profile retains its own authority. The first implementation captured a non-Sendable lease and failed compilation. Using the descriptor while its lease is held passed 43 focused cases and nine scenarios. The network remedy alone still left four recovery-state failures.
- `b48f5df` · **Passed.** Check the approval again before looking up or publishing a retry. The ordinary and private reader save the displayed local edit, including after a further disk failure, without a second publisher request or recreated registration. Position, focus and file monitoring survive. Unremoved public links reopen locally and `no-cache` links make exactly one conditional validation. Passed nine focused tests, 307 expanded and 11 scenarios. Five additional runs of the nine controls passed.

The independent authorization assessment ruled out retaining a first-open lock while the reader considers Retry and relying solely on a catalog lookup that could occur after removal. Live approvals use ephemeral keyed address tags like first-open coordination. No address log, durable tombstone, profile change, driver bypass or new network permission. This additional pre-lookup protection covers stores in the same process, including aliases of the same directory. It does not notify another running process that has never identified its target. Existing on-disk generations, leases and validation remain in force. Independent recheck requested at `b48f5df`.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'SupersededLinkTests|libraryRecoveryOffersLocalRetryAfterAPeerRollsBackDespiteAPendingUpdate|readerReconnectOffersAnOfflineRollbackWithoutLosingAnOnlineUpdate|readerForgettingACachedLinkDuringOpeningWithdrawsTheRetry|readerRemovalDuringSavedPassageMappingCannotRestoreTheChoice|readerRemovalWithdrawsTheReconnectOfferForAForgottenURL|readerSavedUpdateAsksAgainIfTheAddressNowReturnsAnotherPDF|readerOnlineUpdateOffersExplicitConsentAfterACompleteWithdrawal|publisherFailuresKeepTheReadingAndRetryUsesTheSameApprovedRequest|returningPublisherCanValidateTheDefaultAfterAnUnacceptedNoCacheCandidate|queuedViewRechecksTheReadersDecisionBeforeContactingThePublisher'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PublisherCheckTests|SavedActivationTests|SavedUpdateTests|ValidatedViewTests|ReaderReconnectTests|SavedReviewTests|FirstLinkViewTests|ApprovedLinkTests|OnlineOpeningTests|RevisionActivationTests|ReaderRevisionTests|WindowLinkTests|PolicyRevocationTests|RevisionChoiceTests|LinkRemovalTests|OnlineCheckTests|RollbackTests|ReaderRecheckTests|ReaderRestorationTests|WindowRecoveryTests|SupersededLinkTests|ReaderLinkTests|LinkedOpenTests|NetworkOpenTests|FirstOpenTests|ReturningPublisherTests|WindowDestinationTests|WindowProtectionTests|LinkDraftTests|ValidatedActivationTests|RevalidationTests|PublisherWithdrawalTests|PublisherRefreshTests|NetworkRefreshTests|LinkedDestinationTests|LibraryChangesTests|LinkedListTests|ReaderWindowTests|WindowLinkStatusTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ApprovedLinkTests|LinkRemovalTests|FirstLinkViewTests|FirstOpenTests|LinkDraftTests|ValidatedViewTests|PublisherIdentityTests|LinkedOpenTests|NetworkOpenTests|ApprovalTests|RequestAuthorizationTests|RevocationTests|LinkRegistrationTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'readerProgressRetrySavesOnlyTheDisplayedFileAfterForgettingTheSubmittedURL|readerProgressRetryOpensTheSubmittedURLWhileItsSavedLinkSurvives|readerRetentionNeverDiscardsAFailedPositionWriteOnAnotherOpen|readerRetentionForgettingTheRequestedFileKeepsOnlyTheDisplayedEditRetry|readerForgettingACachedLinkDuringOpeningWithdrawsTheRetry|readerRemovalWithdrawsTheReconnectOfferForAForgottenURL|publisherFailuresKeepTheReadingAndRetryUsesTheSameApprovedRequest|removingALinkBeforeLookupWithdrawsOnlyTheOutstandingApproval|linkRemovalNeverUnlinksBeforeCommitAndFinishesCleanupAfterLateLock'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PublisherCheckTests|SavedActivationTests|SavedUpdateTests|ValidatedViewTests|ReaderReconnectTests|SavedReviewTests|FirstLinkViewTests|ApprovedLinkTests|OnlineOpeningTests|RevisionActivationTests|ReaderRevisionTests|WindowLinkTests|PolicyRevocationTests|RevisionChoiceTests|LinkRemovalTests|OnlineCheckTests|RollbackTests|ReaderRecheckTests|ReaderRestorationTests|WindowRecoveryTests|SupersededLinkTests|ReaderLinkTests|LinkedOpenTests|NetworkOpenTests|FirstOpenTests|ReturningPublisherTests|WindowDestinationTests|WindowProtectionTests|LinkDraftTests|ValidatedActivationTests|RevalidationTests|PublisherWithdrawalTests|PublisherRefreshTests|NetworkRefreshTests|LinkedDestinationTests|LibraryChangesTests|LinkedListTests|ReaderWindowTests|WindowLinkStatusTests|PublisherIdentityTests|ApprovalTests|RequestAuthorizationTests|RevocationTests|LinkRegistrationTests|ReaderRetentionTests|LocalProgressTests|WindowProgressTests|LibraryManagementTests|ReaderMonitoringTests|ReaderBookmarkTests|OpeningNavigationTests|WindowLinkSettingTests'
for pass in 1 2 3 4 5
do
  scripts/test-swift --skip-build --filter 'readerProgressRetrySavesOnlyTheDisplayedFileAfterForgettingTheSubmittedURL|readerProgressRetryOpensTheSubmittedURLWhileItsSavedLinkSurvives|readerRetentionNeverDiscardsAFailedPositionWriteOnAnotherOpen|readerRetentionForgettingTheRequestedFileKeepsOnlyTheDisplayedEditRetry|readerForgettingACachedLinkDuringOpeningWithdrawsTheRetry|readerRemovalWithdrawsTheReconnectOfferForAForgottenURL|publisherFailuresKeepTheReadingAndRetryUsesTheSameApprovedRequest|removingALinkBeforeLookupWithdrawsOnlyTheOutstandingApproval|linkRemovalNeverUnlinksBeforeCommitAndFinishesCleanupAfterLateLock'
done
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in linked-refresh linked-storage linked-online offline-version policy-restart cold-restart private-lock private-removal linked-schedule local-restart bookmarks
do
  .build/debug/unbound-driver run "$scenario" --json
done
```

Local sanitized logs under `.build/M4/` use `r2-peer-` and `r2-approval-`. The seven and nine scenario runs used the corresponding prefix of the list above. The separate worktree used the same two peer selections with `--jobs 3`. Strict changed-file lint, staged checks and patch comparisons for the imported commits passed.

## 29 December 2026 · M4 restore choices during publisher withdrawal

- `d639987` · **Passed locally.** A separate worker held the period after a policy change commits but before the checking window notifies its peers. Integration reproduced ten failed assertions. An ordinary or protected restore could still advertise an offline update and accept its old button after a matching `304 no-store` or `304 no-cache`. Withdraw the prompt, problem and pending actions on either invalid lifetime. Keep the ticket for cancellation, reinspection and recovery of a pending Later write. A completed explicit validation that still requires a connection renews the observed lifetime without transferring the prior alternative to a different decision.
- The initial build failed on the choice setter. File-scoped mutation passed 26 focused cases, 326 expanded cases and nine driver scenarios. Five more runs of eight controls passed. Each new case checks exactly three requests including the two expected validators. Reinspection itself makes none. Strict changed-file lint and the staged diff check passed. Filtered logs use `.build/M4/r5-saved-policy-`.
- **Pending.** Requested an independent review of reader and Library status through this commit. The separate R2 recheck at `b48f5df` ended before a verdict. Carry forward two observations for verification, a saved update losing local recovery after a restriction, and a retry losing track of removal after lookup. These checks do not replace native UI or hardware authorization evidence.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'savedUpdateWithdrawsOfflineReviewBeforePublisherNotification'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'savedUpdateWithdrawsOfflineReviewBeforePublisherNotification|SupersededLinkTests|readerSavedUpdate|readerReinspection|readerRemovalInvalidatesOnlyTheOldSavedUpdateAndItsRetainedButton|offlineReview|readerRemovalDuringSavedPassageMapping'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PublisherCheckTests|SavedActivationTests|SavedUpdateTests|ValidatedViewTests|ReaderReconnectTests|SavedReviewTests|FirstLinkViewTests|ApprovedLinkTests|OnlineOpeningTests|RevisionActivationTests|ReaderRevisionTests|WindowLinkTests|PolicyRevocationTests|RevisionChoiceTests|LinkRemovalTests|OnlineCheckTests|RollbackTests|ReaderRecheckTests|ReaderRestorationTests|WindowRecoveryTests|SupersededLinkTests|ReaderLinkTests|LinkedOpenTests|NetworkOpenTests|FirstOpenTests|ReturningPublisherTests|WindowDestinationTests|WindowProtectionTests|LinkDraftTests|ValidatedActivationTests|RevalidationTests|PublisherWithdrawalTests|PublisherRefreshTests|NetworkRefreshTests|LinkedDestinationTests|LibraryChangesTests|LinkedListTests|ReaderWindowTests|WindowLinkStatusTests|SavedLinkSceneTests|LinkUpdateTests|SavedChangeSceneTests|ReaderMonitoringTests|WindowLinkSettingTests|ReaderRetentionTests|OpeningNavigationTests|WindowProgressTests|RevisionLeaseTests|DownloadRetentionTests|LinkSettingsTests|ReaderLibraryTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in policy-restart private-lock private-removal linked-refresh linked-storage linked-online offline-version cold-restart linked-schedule
do
  .build/debug/unbound-driver run "$scenario" --json
done
for pass in 1 2 3 4 5
do
  scripts/test-swift --skip-build --filter 'savedUpdateWithdrawsOfflineReviewBeforePublisherNotification|readerSavedUpdateLater|readerRemovalDuringSavedPassageMapping|readerReinspectionCannotRestoreWithdrawnChoices|offlineReviewStopsPromisingAccessAtTheDeadlineOrBeforeVerification|savedPassage|reconnectDuringPeerRollbackFollowsTheLibraryOrRestoredTarget'
done
```

## 29 December 2026 · M4 relative page changes during extraction

- `0142a1b` · **Passed locally.** Follow-up on the five failing R3 controls. Three scene regressions produced 21 issues in the independent worktree, including standard and narrow widths, a command fired before redraw, and a failed or cancelled mapping. Previous, Next, Go commands, the counter and accessibility value use the latest valid PDFKit center. A selection without a center change does not move that page. Storage still waits for the accepted anchor. The worker verified all ten original controls, 210 related cases, five passes of 19 timing tests and four scenarios before handoff.
- Integration retained the separate Remember and registration ordering changes from `4517ba0`. Lint caught a misplaced property on the first patch application before build. Corrected its placement and verified the zero-context patch identity, changed-file lint and staged diff. Three focused and 214 related tests passed, with all four scenarios. Five runs of 19 timing tests passed. The ordinary Reader and Find previews produced ten Light and Dark images identical to the last controls. Checked the welcome view, page text, recovery at both sizes and wrapped search result. They do not prove keyboard, menu or VoiceOver delivery on a live desktop.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'relativeNavigationStartsFromTheVisibleOriginalPage|originalPageControlsFollowTheCenterThroughCancellationFailureAndAcceptance|originalPageCommandUsesTheLatestCenterBeforeRedraw'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'RelativePageTests|ReaderControlsTests|WindowContentsTests|DocumentContentsTests|ReadingPresentationTests|ReadingWarningTests|ReaderWarningTests|WindowFindTests|DocumentSearchTests|WindowProgressTests|ProgressiveReadingTests|ReaderCanvasTests|OriginalReaderTests|ViewportTests|ReaderRestorationTests|SourceSelectionTests|StyleSceneTests|FieldEditorTests|PrivateReaderTests|WindowSessionTests|OpeningNavigationTests|WindowReadingTests|BookmarkSceneTests|FindSceneTests|ReaderBookmarkTests|WindowBookmarksTests|ReaderRetentionTests|ReaderClosingTests|FileRemovalTests|NativeReaderTests|WindowProtectionTests|CoveredReaderTests|WindowAuthorizationTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in reader-smoke local-restart bookmarks private-lock
do
  .build/debug/unbound-driver run "$scenario" --json
done
scripts/ui preview reader
scripts/ui preview find
for pass in 1 2 3 4 5
do
  scripts/test-swift --skip-build --filter 'manualReaderSelectionSupersedesFindAcrossModeAndWarningReturns|fileButtonWithholdsSavedConfirmationUntilOriginalInputSettles|fileButtonKeepsRetryAvailableWhileOriginalInputIsPending|returningFromAGraphicsWarningRestoresTheExactFindSelection|quickBookmarkCapturesTheVisibleReaderSelectionWithoutYielding|quickBookmarkUsesAnAlreadyDrawnPassageWhileReaderExpands|originalFindAlignmentAndRedrawPreserveTheMatchUntilAnotherSelection|nativeMovementDuringForgetCannotLeaveTheWindowAheadOfItsSavedPosition|readerClosingPreservesTheOrderOfTheAcceptedOriginalInput|overlappingOriginalPageAndSelectionKeepTheMostPreciseMappedPosition|aLaterCenterSupersedesThePageBehindARejectedOriginalSelection|anOriginalSelectionDoesNotConsumeADelayedCenterChange|selectingOnTheNotebookPageBeforeTheViewportCatchesUp|readerClosingKeepsTheOriginalTurnAndNewStyleWithoutPromotingBackgroundInput|readerClosingKeepsANewerFocusedSelectionInAnotherWindow|readerClosingFollowsANewerTurnWhenAnOlderSelectionIsCancelledDuringFlush|relativeNavigationStartsFromTheVisibleOriginalPage|originalPageControlsFollowTheCenterThroughCancellationFailureAndAcceptance|originalPageCommandUsesTheLatestCenterBeforeRedraw'
done
```

Local integration logs use `.build/M4/r3-relative-`.

## 29 December 2026 · M4 section collisions and paragraph history

Independent R4 review at `b7e50ce` found two remaining ways to follow the wrong passage. A separate persistence review confirmed the cases and recommended preserving neighbor roles only within permitted context. Same Mac, synthetic headings and repeated instructions.

- `8b06da2` · **Passed.** Two failures before the fix. In either page order, a full heading and its longer extension shared all 160 characters of the stored label. Previously only the shorter heading was counted. A longer heading can now rule out uniqueness, while only a full text match can supply the section. Passed 19 focused, 173 expanded and six scenarios.
- `26495df` · **Passed locally.** Restyling a heading as body text confirmed the wrong sole surviving copy. Reproduced 18 issues across extraction, local replacement, linked acceptance and bookmarks, four on cold activation, and two on the preceding-heading and legacy controls. The first preceding-heading fixture lacked enough body lines to classify both headings. Adding a separate body line and checking classification isolated the defect. The withdrawal check also passed before changing the implementation.
- Optional booleans in `Passage.TextContext` record whether each saved neighbor was a title or heading. Keep the existing excerpt, section, search and uniqueness limits. [Decision 001](../decisions/001-document-lifecycle.md) now distinguishes an independent paragraph from a heading that was restyled. Historical JSON does not say whether a matching following excerpt was a heading. When the opposite excerpt contradicts the saved passage, ask for a decision if the matching role cannot be established. Using the new font or punctuation to guess risks moving to the wrong text. A preceding block with no saved section is known to have been a nonheading. This may add a recovery prompt on a genuine move of an older passage.
- No catalog migration, backfill or new text. Coordinates-only retention erases the entire context including the new flags. Verified legacy JSON, fresh round trips, cleared progress and bookmark context under three policies, and new ordinary and protected stores after close. The default stays put until an explicit decision. Bookmarks still ask after that decision. Passed 24 focused tests, 225 expanded tests and nine scenarios. Requested independent persistence recheck. Physical authentication remains pending.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'aTruncatedSectionCannotCorroborateAConflictingNeighbor'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PassageContextTests|PassageTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PassageContextTests|PassageTests|RevisionMappingTests|RevisionActivationTests|RevisionChoiceTests|SavedActivationTests|RollbackTests|LocalReplacementTests|RememberedReplacementTests|SavedReplacementTests|BookmarkVisitTests|PersonalBookmarkTests|WindowBookmarksTests|ReaderRevisionTests|ReaderBookmarkTests|ordinarySceneBookmarksAskBeforeChoosingAnUnresolvedPassage|DetachedRevisionTests|RevisionLeaseTests|SavedUpdateTests|SavedReviewTests|SavedChangeSceneTests|SavedLinkSceneTests|LibraryRevisionTests|LocalReviewTests|LocalBookmarkTests|BookmarkSceneTests|ReaderReconnectTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'aSoleSurvivingQuoteMustNotContradictTheSavedPassage|localReplacementKeepsTheOriginalPassageUntilTheReaderChooses|aLinkedUpdateCannotChangeTheDefaultToAConflictingPassage|aBookmarkRetainsItsContextThroughRemovalAndReintroduction'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'aRestyledPrecedingHeadingCannotConfirmAnotherHeading|legacyPassagesDoNotInferTheOldHeadingRoleFromTheNewDocument'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'coldUpdatesAndBookmarksKeepTheOriginalParagraphRoles'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'personalBookmarksDiscardTheQuoteButKeepTheReadersLocationOnWithdrawal'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PassageContextTests|PassageTests|personalBookmarksDiscardTheQuoteButKeepTheReadersLocationOnWithdrawal|savedActivationMapsAStoredPassageAfterTheOldBodyGoesMissing'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PassageContextTests|PassageTests|RevisionMappingTests|RevisionActivationTests|RevisionChoiceTests|SavedActivationTests|RollbackTests|LocalReplacementTests|RememberedReplacementTests|SavedReplacementTests|BookmarkVisitTests|PersonalBookmarkTests|WindowBookmarksTests|ReaderRevisionTests|ReaderBookmarkTests|ordinarySceneBookmarksAskBeforeChoosingAnUnresolvedPassage|DetachedRevisionTests|RevisionLeaseTests|SavedUpdateTests|SavedReviewTests|SavedChangeSceneTests|SavedLinkSceneTests|LibraryRevisionTests|LocalReviewTests|LocalBookmarkTests|BookmarkSceneTests|ReaderReconnectTests|ReadingHistoryTests|WindowProgressTests|DownloadRetentionTests|PassageStorageTests|PersonalBookmarkRecoveryTests|LocalProgressTests|WindowRecoveryTests|LinkRemovalTests|LibraryPreviewTests|PolicyRevocationTests|CatalogUpgradeTests|CatalogMigrationTests|PrivacyTests|HistoryTests|LibraryHistoryTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in local-restart bookmarks linked-refresh offline-version cold-restart reader-smoke private-lock private-removal policy-restart
do
  .build/debug/unbound-driver run "$scenario" --json
done
```

The first change used the first six scenarios. Strict changed-file lint and staged checks passed. Local filtered logs use `.build/M4/r4-label-collision-` and `.build/M4/r4-roles-`.

## 29 December 2026 · M4 passage recovery wording

- `0d258f5` · **Passed locally.** R4 review found that an intact passage could fall beyond the 64-hit search bound. Do not claim that it disappeared. Distinguish an unconfirmed passage, a suggested section, one possible match and multiple choices. A saved link explains when continuing requires a connection. Kept the search bound and reader’s explicit decision. With 64 conflicts before the intended passage the old revision, position and Find selection stayed put. At hit 64 a possible match required a choice.
- Worktree reproduction gave 24 failed assertions in six scenes. The fix passed all six, 194 related tests, the search-bound control three more times and six scenarios. Matched the integrated patch, reviewed the staged diff and passed strict Swift lint. Integration passed the same six scenes plus three more, 201 expanded cases and six scenarios. Inspected 42 ordinary images across both appearances, including narrow windows, long filenames, failure, cancellation, Later and recovery. The 40 overlapping images matched the worker’s byte for byte. No private captures. Native focus and speech remain pending.
- Replay the following selections and the first six scenarios from the preceding section. Filtered integration logs use `.build/M4/r4-wording-`.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
for scenes in 'ordinarySceneBookmarksAskBeforeChoosingAnUnresolvedPassage|ordinarySceneLinkUpdateKeepsTheViewportAndOffersTheDeferredChoiceWithoutConnecting|ordinaryScenePreviousVersionsAskBeforeMovingFromAnInsertedChapter|ordinarySceneSavedChangeSupportsCancelSupersessionAndATwoWayChoice|ordinarySceneSavedLinkCannotPromiseToKeepReadingAnUnavailableCopy|ordinarySceneUpdateAsksBeforeUsingAnUnconfirmedPassage' 'ordinarySceneUpdateKeepsTheViewportAndOffersExplicitChoicesInBothAppearances|ordinarySceneUpdateExplainsADeletedFileAndRelinksTheActiveWindow|ordinarySceneUpdateOffersTheBeginningWhenThePassageIsGone'
do
  UNBOUND_PREVIEW_RUN="$(uuidgen | tr '[:upper:]' '[:lower:]')" UNBOUND_ORDINARY_PREVIEWS=1 \
    scripts/test-swift -Xswiftc -warnings-as-errors --filter "$scenes"
done
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PassageContextTests|PassageTests|RevisionMappingTests|RevisionActivationTests|RevisionChoiceTests|SavedActivationTests|RollbackTests|LocalReplacementTests|RememberedReplacementTests|SavedReplacementTests|BookmarkVisitTests|PersonalBookmarkTests|WindowBookmarksTests|ReaderRevisionTests|ReaderBookmarkTests|ordinarySceneBookmarksAskBeforeChoosingAnUnresolvedPassage|DetachedRevisionTests|RevisionLeaseTests|SavedUpdateTests|SavedReviewTests|SavedChangeSceneTests|SavedLinkSceneTests|LibraryRevisionTests|LocalReviewTests|LocalBookmarkTests|BookmarkSceneTests|ReaderReconnectTests|UpdateSceneTests|LinkUpdateTests|SavedLinkSceneTests|SavedChangeSceneTests|ReaderRecheckTests|ReaderMonitoringTests|PreviousVersionsTests|BookmarkSceneTests|BookmarkPanelTests|BookmarksPanelTests|ReaderBookmarkTests|WindowRecoveryTests|ordinarySceneBookmarksAskBeforeChoosingAnUnresolvedPassage|ordinarySceneLinkUpdateKeepsTheViewportAndOffersTheDeferredChoiceWithoutConnecting|ordinaryScenePreviousVersionsAskBeforeMovingFromAnInsertedChapter|ordinarySceneSavedChangeSupportsCancelSupersessionAndATwoWayChoice|ordinarySceneSavedLinkCannotPromiseToKeepReadingAnUnavailableCopy|ordinarySceneUpdateAsksBeforeUsingAnUnconfirmedPassage'
```

## 29 December 2026 · M4 local retry after saved-update validation

- `c8cb5ed` · **Passed locally.** Confirmed the incomplete R2 review’s first observation. A saved update returning `304 no-store` during peer rollback could leave only Open Online. A separate worktree reproduced six failed assertions, then twelve with clock correction included. Inspect the requested destination again when validation restricts the update. A fresh Library open can retry the readable default locally. A restored window can retry its own revision if still readable, or explicitly choose a previous copy or Open Online. No implicit switch. All six scope and destination combinations retain the online update and exactly four requests.
- Worker checks passed nine focused, 175 related, five passes of three timing controls and five driver contracts. Integration matched the patch, passed lint and staged checks, nine focused and 176 related tests plus nine scenarios. Local logs use `.build/M4/r2-saved-rollback-`. The second observation about an older retry after download removal still needs verification.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter SupersededLinkTests
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'SupersededLinkTests|ReaderReconnectTests|ReaderRecheckTests|SavedReviewTests|SavedUpdateTests|SavedActivationTests|ValidatedViewTests|ReaderRevisionTests|RevisionActivationTests|RevisionChoiceTests|ReturningPublisherTests|RollbackTests|OnlineOpeningTests|OnlineConsentTests|OnlineCheckTests|ApprovedLinkTests|WindowLinkTests|NetworkOpenTests|ReaderMonitoringTests|PublisherWithdrawalTests|PolicyRevocationTests|LinkRemovalTests|SavedLinkSceneTests|ReaderRestorationTests|WindowRecoveryTests|LibraryAvailabilityTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in policy-restart private-lock private-removal linked-refresh linked-storage linked-online offline-version cold-restart linked-schedule
do
  .build/debug/unbound-driver run "$scenario" --json
done
```

## 29 December 2026 · M4 review of private availability and removal

**R5 remains on hold.** The independent recheck at `d639987` accepted the earlier activation and revision-specific withdrawal controls. It identified five gaps covering delayed idle expiry, committed removal and retention, standalone reconnect, Later in progress and cached bookmarks. No proof of visible disclosure after a lock or unauthorized network activity was established. These are model, state and interaction checks on synthetic data.

- **Idle expiry.** Seven failures across the same three assertion locations on each of five independent runs and again on the integrated tree. At 299 seconds the private preview and status were valid. While the final publisher clock read was suspended the worker or observer reached 300 seconds without delivery of the UI timer. Explicit revocation alone missed this case. `04b902c` checks the grant deadline on both sides of the policy decision and rechecks the worker's registration without holding a lock across the other window's clock. An expired observer gets no private result. A still-authorized observer sees interruption when the worker expires. The original controls for publisher expiry in the other direction remain. Eleven focused tests passed, then five more runs. The wider selection passed 34 scenes, 149 rendering and 174 core cases plus nine scenarios.
- **Removal.** Before correction, twenty assertions failed across Remove Download and Forget Link in ordinary and protected catalogs. The listing, downloaded and update indicators and saved review still authorized claims after COMMIT while cleanup was pending. `b298950` invalidates the document's observations immediately after successful commit, before cleanup, and delivers UI changes independently. The same objects remain valid on refusal or rollback. The initiating grant may expire after commit without reviving the claims in a peer. An unrelated download remains eligible. An initial build required a Sendable predicate for the locked registry. Four focused controls and the expanded 28 scenes, 107 rendering and 72 core cases passed. All nine scenarios passed.
- **Retention.** Before correction two budget cases and the acceptance checkpoint retained evicted observations. Adding startup recovery exposed a fourth failure. `be76caf` withdraws only the selected old versions before file cleanup, including recovery, admission and activation. A still-open revision, the deferred update and the current reading stay eligible. The listing loses its download indicator when the last saved copy goes. Disabling only that condition reproduced the last-copy assertion. Four focused cases passed. The wider selection passed 14 scenes, 119 rendering and 90 core cases and nine scenarios.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'privateRowHonorsPublisherExpiryDuringTheWindowDeadlineCheck|privateLinkedRowRechecksTheListingAndGrantAfterClockLookup|withdrawnLibraryMetadataStaysHiddenAfterTheWindowDeadlineCheck|privateStatus|libraryPreviewRequiresTheRememberedOpeningAndCurrentGrant|libraryPreviewChecksPolicyBeforeReadingAndNeverUsesMissingOrCorruptBytes|privateLifecycleExpiresWorkerAndCommandAccessEvenWhenTimerDeliveryStalls'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'committedRemovalWithdrawsPeerClaimsBeforeCleaningDownloads|linkRemovalNeverUnlinksBeforeCommitAndFinishesCleanupAfterLateLock|linkRemovalRejectsStaleConsentWrongWindowsAndReauthorization|linkRemovalReportsIncompleteCleanupWithoutRestoringReusePermission'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'reducingDownloadLimitKeepsTheDefaultDeferredPublisherAndAnOpenPriorRevision|acceptedRevisionsRetireSurplusAfterCommitAndRetryHeldHistoryOnRestart|cancellingAnAcceptanceBeforeCommitPreservesTheOldestCopyToo|retiringTheLastOlderCopyWithdrawsTheDownloadIndicatorBeforeCleanup'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for check in policy-restart private-lock private-removal linked-refresh linked-storage linked-online offline-version cold-restart linked-schedule
do
    .build/debug/unbound-driver run "$check" --json || exit 1
done
```

Local filtered output in `.build/M4/` uses `r5-idle-*`, `r5-removal-*` and `r5-retire-*`. The last-copy mutation is `r5-retire-last-control.log`. Strict lint and staged whitespace passed after corrections. No user files or live grants were used. Independent recheck, native interaction, actual authentication and installed build evidence remain pending.

## 29 December 2026 · M4 reconnect, Later and bookmark permissions

The remaining R5 findings from the independent review at `d639987` concern actions that must remain valid while another window or a changing publisher is involved.

- **Standalone recovery.** The original four combinations of ordinary and private, restored window and Library entry reported eight stale claims after a peer restored offline reuse with a 304. Before the test ran, a test variable name needed correction. The reverse transition failed twice when the local Retry lost access again. `92ad489` reinspects the same saved identity locally on change. It keeps the reader in control of opening it, and retains real publisher errors on unrelated notifications. Eight initial focused checks and 171 expanded tests including the reverse case passed. Nine driver scenarios passed. No extra GET, no substituted revision.
- **Later.** The separate implementation reproduced 72 assertions in both appearances across expiry of an update or its offline alternative. `82930f4` shows only “Saving your choice for this window…” while the write is pending, preserving the completion ticket. The four focused cases and all 18 ordinary Light and Dark previews showed the saving state and expected recovery controls. Integration passed 135 related tests and nine scenarios. The worker's first standard run on the earlier mainline saw an intermittent `ReaderBookmarkTests.swift` failure at the declaration of `readerBookmarkFailurePreservesTheRequestedFileUntilExplicitDiscard`. Isolated, five repeats and the later full run passed. An isolated scheduling probe on `aa86349` and `e08ddb4` reproduced the same declaration failure when the unused peer’s registration refresh recreated the library between the simulated directory move and blocker write. Scheduling it before or after that interval passed. The sibling test failed the same way. An independently exported `b8a1ebc` reproduced both the witness and declaration errors (lines 251 and 223). The historical report alone cannot prove the same cause. `0bc7b25` closes that unused peer before registration in just these two tests. All assertions and multi-window tests remain. Five focused tests passed six times including the first build, then 71 related tests and four scenarios passed.
- **Interrupted Later.** The preview showed an unverified availability heading after an interrupted write. `7681584` uses “Couldn’t save Later” with a storage explanation, Cancel and Try Again. The first test used the accessibility value. The header actually exposes its label. Restoring just the previous heading failed both corrected label checks. The final six ordinary previews, four focused tests, linked-refresh, offline-version and private-lock passed. Live VoiceOver is still required.
- **Quoted text.** Ten assertions failed in an open bookmark list at the held restriction checkpoint. `339970c` observes both the displayed revision and each quoted source under the same store read. Cached text disappears before the main-actor notification. A restricted older version does not hide the newer version’s still-eligible excerpt. Seven focused and 186 expanded tests plus ten scenarios passed.
- **Add Bookmark.** Eight assertions failed while a no-store withdrawal was journaled, with 249 additional unclassified lines withheld by the redactor during the failing run. `b8a1ebc` distinguishes permission to store bookmarks from permission to reuse a document offline. A no-cache restriction withdraws the quote but allows coordinates, while no-store disables additions only for the affected revision. Seven focused and 236 expanded tests plus ten scenarios passed, with no redactor warnings on the passing run.

The independent cumulative review at `b8a1ebc` confirmed the earlier controls by inspection and identified three additional cases to investigate before R5 can pass. They concern the second authorization clock read, rollback eviction during store recovery and retaining a real publisher failure when a peer changes settings. Pending Later during a policy withdrawal also needs a targeted check.

Replay the relevant suites in an isolated checkout with Xcode selected.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderReconnectTests|ReaderRestorationTests|ReaderRetentionTests|ReaderLinkTests|ReaderRecheckTests|SavedReviewTests|SavedUpdateTests|SavedActivationTests|LinkRemovalTests|WindowLinkTests|ReaderLibraryTests|LinkedOpenTests|NetworkOpenTests|ReturningPublisherTests|PolicyRevocationTests|ApprovedLinkTests|SavedLinkSceneTests|ReaderWindowTests|SupersededLinkTests|WindowDestinationTests|PublisherWithdrawalTests|ReaderMonitoringTests|WindowLinkSettingTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneSavedLinkWithholdsOfflineChoicesWhileSavingLater|ordinarySceneSavedLinkDefersARestrictedUpdateWithoutRevalidatingIt|ordinarySceneOfflineRecoveryRechecksTheUpdatesOwnDeadline|ordinarySceneOfflineRecoveryWithdrawsOnlyTheExpiredChoice'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'publisherWithdrawalTakesEffectInAnOpenBookmarkPanel|readerBookmarkExcerptsLeaveThePanelOnDismissalLockOrRestrictiveRevalidation|readerBookmarksRequireFileConsentBeforeSavingAndAllowOnlyTheirOwnCommands|ordinarySceneBookmarksRecheckOnlyTheDisplayedVersionsStoragePermission|noStoreRevokesCachedRowsBeforePublisherNotification|noStoreWithdrawsTheDisplayedOlderCopyWithoutUnpinningTheNewDefault|revalidationRevokesCachedRowsBeforePublisherNotification'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderBookmarkTests|WindowBookmarksTests|PersonalBookmarkTests|ReaderRetentionTests|LocalBookmarkTests|ReaderClosingTests|ReaderLibraryTests|LibraryChangesTests|WindowLibraryTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in bookmarks private-lock private-removal policy-restart linked-refresh linked-online linked-storage offline-version local-restart cold-restart linked-schedule; do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## 30 December 2026 · M4 retry after Remove Download

Follow-up to the second observation from the incomplete R2 review at `b48f5df`. The current app’s windows normally share one store. A second store using the same on-disk library can commit a removal without a window notification. Test only with disposable catalogs and controlled transport.

- `1c55ea6` · **Passed locally.** After a 404, an old Retry redownloaded removed bytes. A separate Reconnect even opened a replacement download of identical bytes. The first test incorrectly expected the recovery-bar document for an explicit recent open. The corrected host check and both tests then produced 27 failed assertions across ten cases. Keep the existing removal generation through saved opening, URL identification, review and retry. Check it before delivering cached bytes and in the existing transfer reservation. Temporary storage errors cannot renew it. Fresh explicit opening still works. Two focused tests and 366 expanded tests passed.
- `e2c5c08` · **Passed locally.** A pending page save failed before the requested PDF reached the store. File menu and Library retry reproduced four failed assertions. Capture the selected listing’s generation before flushing. The previous page edit survives a cold reopen, with no transfer or new prompt for the removed download. Eight focused and 255 expanded tests passed. Each commit passed the eleven driver scenarios below, strict lint and staged whitespace checks. No schema change.
- **Pending.** Requested independent cumulative R2 review. These loopback tests do not establish an offline signed relaunch, real TLS or hardware authentication.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'readerRetryCannotRedownloadAfterRemovalInAnotherStore|readerReconnectOfferCannotOpenAReplacementDownload|readerProgressRetry|readerForgettingACachedLinkDuringOpeningWithdrawsTheRetry|readerReconnectDoesNotContactThePublisherUntilTheReaderRequestsIt|readerRemovalWithdrawsTheReconnectOfferForAForgottenURL'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PublisherCheckTests|SavedActivationTests|SavedUpdateTests|ValidatedViewTests|ReaderReconnectTests|SavedReviewTests|FirstLinkViewTests|ApprovedLinkTests|OnlineOpeningTests|RevisionActivationTests|ReaderRevisionTests|WindowLinkTests|PolicyRevocationTests|RevisionChoiceTests|LinkRemovalTests|OnlineCheckTests|RollbackTests|ReaderRecheckTests|ReaderRestorationTests|WindowRecoveryTests|SupersededLinkTests|ReaderLinkTests|LinkedOpenTests|NetworkOpenTests|FirstOpenTests|ReturningPublisherTests|WindowDestinationTests|WindowProtectionTests|LinkDraftTests|ValidatedActivationTests|RevalidationTests|PublisherWithdrawalTests|PublisherRefreshTests|NetworkRefreshTests|LinkedDestinationTests|LibraryChangesTests|LinkedListTests|ReaderWindowTests|WindowLinkStatusTests|SavedLinkSceneTests|LinkUpdateTests|SavedChangeSceneTests|ReaderMonitoringTests|WindowLinkSettingTests|ReaderRetentionTests|OpeningNavigationTests|WindowProgressTests|RevisionLeaseTests|DownloadRetentionTests|LinkSettingsTests|ReaderLibraryTests|ReaderBookmarkTests|WindowBookmarksTests|LibraryPreviewTests|RecentDocumentTests|WindowHistoryTests|LinkedStoreTests|PublisherIdentityTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderReconnectTests|ReaderRestorationTests|ReaderRetentionTests|ReaderLinkTests|ReaderRecheckTests|SavedReviewTests|SavedUpdateTests|SavedActivationTests|LinkRemovalTests|WindowLinkTests|ReaderLibraryTests|LinkedOpenTests|NetworkOpenTests|ReturningPublisherTests|PolicyRevocationTests|ApprovedLinkTests|SupersededLinkTests|WindowDestinationTests|PublisherWithdrawalTests|ReaderMonitoringTests|WindowLinkSettingTests|RememberedLinkTests|LibraryPreviewTests|WindowLibraryTests|LibraryChangesTests|LibrarySelectionTests|ReaderClosingTests|WindowProgressTests|LinkedListTests|LibrarySceneTests|ReaderLibraryTests|ReaderWindowTests|RecentDocumentTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in policy-restart private-lock private-removal linked-refresh linked-storage linked-online offline-version cold-restart linked-schedule bookmarks local-restart; do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

Local filtered output uses `.build/M4/r2-generation-*` and `.build/M4/r2-menu-progress-*`.

## 30 December 2026 · M4 idle deadlines and publisher expiry

The cumulative reviewer at `b8a1ebc` identified a gap after the policy sample. An isolated worker delayed the last worker or observer clock lookup at 299 seconds of idle time. With a 60-second must-revalidate policy crossing expiry, the effective pin, freshness and preview could disagree with the durable interruption. A retained cover, page count or position could also escape for one more read. Nine parameter combinations produced 36 failed assertions in five worker runs and on integration. Adding simultaneous and opposite-window expiry raised this to 38. A 58-to-59 second control remains eligible.

- `d628991` and `32155b8` · **Passed locally.** Keep an active extension made while reading publisher policy. Separate acquisition of the clock from a direct reading of its time source. The same 62 tests and four scenarios passed before and after the refactor. The refactor alone still failed the 38 delivery assertions.
- `61e8e4f` · **Passed locally.** · Independent architectural advice recommended resolving the clocks before taking the final publisher sample. Use one date for each status and one continuous instant immediately afterwards for both windows’ live idle deadlines. The virtual clocks keep independent synchronized instants. A revoked or expired observer receives nothing. An expired or completed worker stops explaining the pending check without withdrawing the observer’s still-permitted content. Preserve final cancellation, registration, revocation and listing checks. Reordering two arbitrarily blocking lookups alone would move the race to the other clock. Accessors still check each later use.
- **Verification.** Nine focused tests passed six times including the first build. The expanded 322 tests and eleven driver scenarios passed. Strict lint and staged whitespace passed. Hardware lock timing, real authentication and live window review remain pending under #22.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryPreviewTests|WindowProtectionTests|WindowAuthorizationTests|DeviceAuthenticatorTests|WindowLinkStatusTests|PublisherCheckTests|RememberedLinkTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'privateRowHonorsPublisherExpiryDuringTheWindowDeadlineCheck|privateLinkedRowRechecksTheListingAndGrantAfterClockLookup|withdrawnLibraryMetadataStaysHiddenAfterTheWindowDeadlineCheck|privateStatus'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryPreviewTests|WindowProtectionTests|WindowAuthorizationTests|DeviceAuthenticatorTests|WindowLinkStatusTests|PublisherCheckTests|RememberedLinkTests|PrivateReaderTests|PrivateRemovalTests|WindowSessionTests|WindowLinkTests|LibraryCredentialsTests|LibraryStoreTests|LibraryChangesTests|WindowLibraryTests|LinkedListTests|ReaderLibraryTests|ReaderReconnectTests|ReaderBookmarkTests|LibrarySceneTests|ReaderProtectionTests|PublisherWithdrawalTests|ReaderRecheckTests|LinkRemovalTests|PinEligibilityTests|OfflineLibraryTests|PublisherRefreshTests|NetworkRefreshTests|CachePolicyTests|PolicyRevocationTests|PolicyJournalTests|WindowRecoveryTests|DownloadRetentionTests|ReaderMonitoringTests|WindowLinkSettingTests|RevalidationTests|SavedUpdateTests|RecoveryTests|CatalogDatabaseTests|CatalogMigrationTests|CatalogPressureTests|LinkedOpenTests|NetworkOpenTests|LibraryAvailabilityTests|LibraryBrowsingTests|LibraryRevisionTests|LibraryStorageSceneTests|LibraryKeyboardTests'
```

The independent timing review at `61e8e4f` accepted the order of the clock checks, worker registration, cancellation and extension controls. It requested two further checks in consumers. A cached Library status can outlive a timer, and a listing can retire during the final status lookup. The end-to-end checkpoint remains open.

## 30 December 2026 · M4 recovery of surplus history

- **Reproduction.** Hold A while accepting B, C and D. When B–D expire the older A remains available offline. Release its last holder. Store recovery retires A and the prior decision immediately disappears. Both ordinary and private windows failed to offer Reconnect. A separate observer test showed no notice after commit or late lock. The integration run reproduced six reader and two store failures. Rolling back the transaction correctly retained A.
- `92d32b0` · **Passed targeted checks.** Announce only the affected identities to authorized windows on this store after commit. Keep a still-valid listing and the shared default intact. A suspended window must not receive the old choice. Reconnect is explicit, with no transfer during reinspection. The first implementation failed Swift concurrency checking because a closure captured the mutable cleanup state. Moving notification onto the existing change observer with just the affected IDs and store resolved the build. Ten focused checks passed. Both new tests passed five additional runs. Strict lint and staged whitespace passed.
- **Failed expanded parallel verification.** The 230-test selection had 36 rendering and 34 core issues. With identical products, 230 passed serially. The unchanged parallel comparison had 99 rendering and 35 core issues. The three scene checks passed in all three runs. The first and second parallel runs recorded three and four address-in-use waits respectively at the missing-admission boundary. [#31](issue-31.md) tracks the investigation. The eleven driver scenarios below passed separately. The serial result does not clear the parallel failure.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'recoveryNotifiesOnlyAuthorizedPeersOfCommittedRetirements|recoveryReplacesTheLastOfflineRollbackWithAnExplicitReconnect|DownloadRetentionTests'
selection='RecoveryNotificationTests|ReaderRecoveryRetentionTests|RecoveryTests|DownloadRetentionTests|DownloadLimitTests|DownloadUsageTests|WindowRecoveryTests|RecoveryNoticeTests|CatalogPressureTests|ReaderReconnectTests|SavedActivationTests|SavedReviewTests|SavedUpdateTests|ReaderRecheckTests|RevisionActivationTests|ActivationBoundaryTests|WindowLinkTests|WindowLinkStatusTests|LibraryPreviewTests|WindowProtectionTests|PolicyRevocationTests|PublisherWithdrawalTests|LinkRemovalTests|WindowLibraryTests|LinkedListTests|SupersededLinkTests|ReaderLibraryTests|LibraryChangesTests|RememberedLinkTests|PrivateRemovalTests|ReaderRetentionTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter "$selection"
scripts/test-swift --skip-build --no-parallel --filter "$selection"
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in policy-restart private-lock private-removal linked-refresh linked-storage linked-online offline-version cold-restart linked-schedule bookmarks local-restart; do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

Local filtered comparisons under `.build/M4/` use `r5-clock-*`, `r5-final-clocks-*` and `r5-recovery-retained-*`.

## 30 December 2026 · R4 passage identity and cold recovery

Independent persistence review at `0d258f5` confirmed the earlier clipped section suggestion, restyled heading, wording and withdrawal changes. It found two further silent moves, plus local choice invalidation and historical Locate Original gaps. The latter two still need independent verification.

- `6b86aa3` · Delete North from a pair with identical 160-character heading prefixes, quote and closing text. The sole South copy was accepted even though the saved and current heading endings differed. The failed expectation now requires reader recovery. Four focused and 58 related tests plus bookmarks and local-restart passed.
- `d563ceb` · Cover both original paragraph roles across a new store and session. A genuine ordinary paragraph must still corroborate a move, whereas a restyled heading cannot. The prior negative test alone also passed when the role was unknown. Verified ordinary and protected focused progress and bookmark contents after no-store, no-cache and must-revalidate withdrawal. Both parameterized tests, bookmarks, local-restart and policy-restart passed.
- `48cee61` · The longer-value and excerpt controls initially reported 14 issues, then 17 including the legacy and clipped-edge cases. “Target pressure 10” could identify “Target pressure 100”. Require boundaries at complete edges. Permit surrounding text only at an edge omitted by the composed-character window. Preserve the existing literal search bound and avoid a language-specific tokenizer. This conservative choice asks for recovery on changed block boundaries, including legacy partial quotes. The optional clipping value lives only in the permitted text context. No catalog schema change. See [decision 001](../decisions/001-document-lifecycle.md).
- **Passed locally.** All three focused boundary tests and 159 expanded tests (32 scenes, 36 rendering, 91 core). The numeric conflict now exercises local replacement, linked acceptance, bookmark preservation and reintroduction. Seven driver scenarios, strict formatting and staged whitespace passed. This does not verify physical input or a signed upgrade.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PassageContextTests|PassageTests|RevisionMappingTests|BookmarkVisitTests|RevisionChoiceTests|PersonalBookmarkTests|RememberedReplacementTests|LocalReplacementTests|LocalBookmarkTests|RevisionActivationTests|SavedReplacementTests|SavedActivationTests|SavedUpdateTests|ValidatedActivationTests|WindowBookmarksTests|ReaderUpdateTests|ReaderBookmarkTests|ReaderLocalTests|SavedReviewTests|UpdateSceneTests|ReaderRevisionTests|LocalReviewTests|SavedLinkSceneTests|WindowProtectionTests|PolicyRevocationTests|BookmarkSceneTests|CatalogMigrationTests|StoredBookmarkTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in bookmarks local-restart linked-storage offline-version policy-restart private-lock private-removal; do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

Local filtered results use `.build/M4/r4-clipped-same-closing-*`, `r4-restored-roles-*`, `r4-whole-quote-*` and `r4-long-quote-*`.

## 30 December 2026 · R5 cached access and delayed timers

The independent clock review of `b8a1ebc..61e8e4f` confirmed the earlier clock ordering and identified two further preview gaps. The reproductions show what the model could return. They do not prove a visible private disclosure.

- `eab22d2` · Four failures while the last worker deadline lookup was held. Retiring the same listing must reject delivery of the inspected item for intact, expired, missing and corrupt bodies. Retiring a different listing still permits delivery. Recheck ownership and lifetime after status calculation on every route. Ten focused and 104 expanded checks plus six driver scenarios passed.
- `b9734d4` · An independent regression produced 33 failed assertions before delayed private idle and publisher alarms, then 45 with backwards wall time and stale freshness checks. Pixels and page counts were already withheld. Gate the row and preview wrapper on every access. A copy allowed offline after expiry stays pinned and loses only its freshness claim. A must-revalidate copy is withheld pending reinspection. The reader's pin preference and a second active window survive. Three parameterized tests, 161 expanded tests (37 scenes, 47 rendering, 77 core) and nine driver scenarios passed.
- `d7b3b81` · The reader status cache had the same problem. The initial test required a separate binding for the optional window controller before it would compile. Both deadline tests then reproduced 12 issues, including the effect of an old pin control. A fresh read now validates the original grant and filters expired choices separately from the displayed document. Schedule reinspection from the original observations so a just-expired copy still gets refreshed. Four focused and 194 expanded tests (28 scenes, 116 rendering, 50 core) and nine driver scenarios passed.
- **Inspection.** Reviewed eight ordinary Library and Continue images plus twelve reader status images in Light and Dark. Pins, a timed deadline, expiry, Reconnect, last verification, connection required and online-only states were legible. Wake kept the reading position. Private tests remained capture-free. Strict Swift lint and staged whitespace passed. Hardware authentication, physical wake and spoken concealment remain pending.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryPreviewTests|WindowProtectionTests|WindowAuthorizationTests|RememberedLinkTests|DownloadRetentionTests|RecoveryNotificationTests|WindowLibraryTests|LinkedListTests|LibraryChangesTests|ReaderLibraryTests|ReaderRecoveryRetentionTests|ReaderMonitoringTests|WindowLinkStatusTests|LibraryStoreTests|LibraryCredentialsTests|PinEligibilityTests|PolicyRevocationTests|PublisherWithdrawalTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryPreviewTests|WindowProtectionTests|WindowAuthorizationTests|RememberedLinkTests|DownloadRetentionTests|RecoveryNotificationTests|WindowLibraryTests|LinkedListTests|LibraryChangesTests|ReaderLibraryTests|ReaderRecoveryRetentionTests|ReaderMonitoringTests|WindowLinkStatusTests|LibraryStoreTests|LibraryCredentialsTests|PinEligibilityTests|PolicyRevocationTests|PublisherWithdrawalTests|WindowLinkTests|WindowLinkSettingTests|CachePolicyTests|LinkedLibrarySceneTests|LinkManagementSceneTests|LibraryAvailabilityTests|LibraryStorageSceneTests|LibraryBrowsingTests|LinkStatusTests|LibraryLayoutTests|LibraryWindowTests|LibraryPreviewSceneTests|LibraryKeyboardTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'WindowLinkTests|WindowLinkSettingTests|WindowLinkStatusTests|WindowProtectionTests|ReaderLinkTests|ReaderReconnectTests|SavedReviewTests|SavedUpdateTests|SavedActivationTests|ReaderRevisionTests|SupersededLinkTests|LinkStatusTests|LinkUpdateTests|LinkManagementSceneTests|LinkCheckTests|LinkSettingsTests|PublisherWithdrawalTests|PolicyRevocationTests|ReaderOnlineUpdateTests|ReaderRecheckTests|PrivateReaderTests|LinkedListTests|OnlineOpeningTests|RevisionChoiceTests|RevokePolicyTests'
UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLinkedLibraryRechecksExpiryOnWakeAndKeepsThePinReachable|ordinarySceneLinkedLibraryShowsPinsAndSavedStatusAndReopensWithoutARequest|ordinarySceneOfflineStatusFollowsThePolicyAndExpiresAtWakeWithoutReopening'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in policy-restart private-lock private-removal linked-storage offline-version bookmarks linked-refresh linked-online linked-schedule; do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

Local filtered results use `.build/M4/r5-listing-delivery-*`, `r5-download-hold-*`, `r5-link-held-*`, `r5-library-status-preview` and `r5-reader-status-preview`.

## 30 December 2026 · R4 recheck of cross-revision text

Independent review at `94434d5` ran 28 targeted tests, including earlier regressions. Legacy JSON and authenticated upgrades were checked separately. It identified a changed label losing its heading role beside an unchanged closing paragraph, and an incomplete-search concern for pages that exceed extraction limits. Keep the latter open pending its own proof.

`3cda053` · The new North/South test failed in both directions. Preserve a matching restyled label. When a comparable predecessor is a heading in either revision, conflicting text requires recovery. Follow [decision 001](../decisions/001-document-lifecycle.md). Passed 88 tests and six driver scenarios, strict formatting and staged whitespace. Filtered results use `.build/M4/r4-restyled-different-*`.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PassageContextTests|PassageTests|RevisionMappingTests|BookmarkVisitTests|RevisionChoiceTests|PersonalBookmarkTests|RememberedReplacementTests|LocalReplacementTests|LocalBookmarkTests|RevisionActivationTests|SavedReplacementTests|WindowBookmarksTests|UpdateSceneTests|LinkUpdateTests|SavedReviewTests|SavedUpdateTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in bookmarks local-restart linked-storage offline-version policy-restart private-lock; do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## 30 December 2026 · R5 Later and reconnect feedback

- `cc73607` · Independent controls from `c8c5a26` hold a conditional 304 before application and after withdrawal while Later is pending. The isolated worker initially used Command Line Tools and switched to Xcode before testing. Both policies passed seven focused runs and 17 related checks. Integration passed 37 tests plus offline-version, linked-online, linked-refresh and policy-restart. The ordinary scenes in both appearances preserved the original passage, revision and focus. No-store removed the candidate and Retry disclosed Open Online. No-cache retained a window-specific deferral and required verification. Fresh stores observed both outcomes with exactly three requests including the original open. No production change was needed.
- `24b8d9a` · The previous-copy alternative and genuine publisher error need to survive an unrelated preference edit in a peer. The isolated worker found eight failures losing the 404 and one further failure after an online offer changed. Retain the feedback only for the same failed attempt, revision, reuse policy, download generation and available choices. Rebuild the buttons locally. Old controls must fail, including when publisher access returns. A local status read after a failed reconnect is preferable to preserving a stale message indefinitely or requesting the PDF again. Eight focused tests, 171 related checks, five regression repetitions and six driver scenarios passed in the worker. Integration passed 256 tests (43 scenes, 144 rendering, 69 core), nine driver scenarios, strict formatting and staged whitespace. Filtered results use `.build/M4/r5-later-merged*` and `r5-failure-integrated*`.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'SavedLinkSceneTests|SavedReviewTests|SavedUpdateTests|ValidatedActivationTests|PublisherWithdrawalTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'WindowLinkTests|WindowLinkSettingTests|WindowLinkStatusTests|WindowProtectionTests|ReaderLinkTests|ReaderReconnectTests|SavedReviewTests|SavedUpdateTests|SavedActivationTests|ReaderRevisionTests|SupersededLinkTests|LinkStatusTests|LinkUpdateTests|LinkManagementSceneTests|LinkCheckTests|LinkSettingsTests|PublisherWithdrawalTests|PolicyRevocationTests|ReaderOnlineUpdateTests|ReaderRecheckTests|PrivateReaderTests|LinkedListTests|OnlineOpeningTests|RevisionChoiceTests|RevokePolicyTests|SavedLinkSceneTests|LinkRemovalTests|ReaderRetentionTests|ReaderRecoveryRetentionTests|ReaderLibraryTests|LibraryChangesTests|WindowRecoveryTests|DownloadRetentionTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in policy-restart private-lock private-removal linked-storage offline-version bookmarks linked-refresh linked-online linked-schedule; do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## 30 December 2026 · R2 rollback before saved validation

- `7d44188` · Partial independent review raised a Library reconnect while a peer makes A the default just before the reconnect reserves validation for B. Changing the default leaves the download generation intact. Four assertions failed across ordinary and protected stores on `24b8d9a` (`.build/M4/r2-early-rollback-red.log`). Bind the chosen revision as well as the generation when resolving a target, reserving validation and reading the body. This leaves storage unchanged and preserves a restored window’s authorized B. A changed Library target needs a fresh Retry before A opens. Rechecking just the generation had allowed silent switches.
- Five reader controls and one core control passed, including a change between target selection and final read. No extra publisher request was needed to detect a changed target. Broader verification passed 25 scene, 166 rendering and 187 core tests plus 11 driver scenarios (`.build/M4/r2-early-rollback-expanded*`). Strict formatting and staged whitespace passed. The first independent review ended before its verdict. A separate review of the revised path is pending.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'readerReconnectBeforeRollbackAsksBeforeOpeningAnotherRevision|reconnectDuringPeerRollbackFollowsTheLibraryOrRestoredTarget|withdrawnSavedUpdateDuringPeerRollbackKeepsTheOfflineChoice|readerReconnectKeepsTheOfflineChoiceAfterAFailedPublisherRequest|readerReconnectRetiresTheFailureAfterAPeerRestoresAccessOrReplacesTheOnlineOffer|linkedOpenChecksTheChosenRevisionAgainWhenItReadsTheBody'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PublisherCheckTests|SavedActivationTests|SavedUpdateTests|ValidatedViewTests|ReaderReconnectTests|SavedReviewTests|FirstLinkViewTests|ApprovedLinkTests|OnlineOpeningTests|RevisionActivationTests|ReaderRevisionTests|WindowLinkTests|PolicyRevocationTests|RevisionChoiceTests|LinkRemovalTests|OnlineCheckTests|RollbackTests|ReaderRecheckTests|ReaderRestorationTests|WindowRecoveryTests|SupersededLinkTests|ReaderLinkTests|LinkedOpenTests|NetworkOpenTests|FirstOpenTests|ReturningPublisherTests|WindowDestinationTests|WindowProtectionTests|LinkDraftTests|ValidatedActivationTests|RevalidationTests|PublisherWithdrawalTests|PublisherRefreshTests|NetworkRefreshTests|LinkedDestinationTests|LibraryChangesTests|LinkedListTests|ReaderWindowTests|WindowLinkStatusTests|SavedLinkSceneTests|LinkUpdateTests|SavedChangeSceneTests|ReaderMonitoringTests|WindowLinkSettingTests|ReaderRetentionTests|OpeningNavigationTests|WindowProgressTests|RevisionLeaseTests|DownloadRetentionTests|LinkSettingsTests|ReaderLibraryTests|ReaderBookmarkTests|WindowBookmarksTests|LibraryPreviewTests|RecentDocumentTests|WindowHistoryTests|LinkedStoreTests|PublisherIdentityTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in policy-restart private-lock private-removal linked-refresh linked-storage linked-online offline-version cold-restart linked-schedule bookmarks local-restart; do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## 30 December 2026 · R5 delayed private alarm and nested recovery

The independent review of `24b8d9a` reran 52 checks. It confirmed the earlier row, policy, pin, 404, pending Later and explicit lock controls. It raised delayed authorization and offer expiry, lost feedback for a restricted update with an offline fallback, and cached Checking after the worker alone expires. The first three have distinct reproductions. Cached activity and re-review are pending.

- `baabc50` · Binding the virtual protection controller separately fixed an initial test compilation failure. With the window alarm held, advance 299 then one second. The saved host, choices, feedback, retry state and an in-flight host and transfer progress were still available before the next command triggered cleanup. Twelve assertions failed over two tests. Read the current grant without mutating the window during presentation. The alarm still covers the window and clears the state. Both tests then passed, followed by 30 scenes, 124 rendering tests, 57 core tests and seven scenarios.
- `ceb429e` · The same control on an unsubmitted URL found both the typed address and its parsed host still readable. Both assertions failed. Read them only under the draft’s original grant. Submitting after the deadline triggers lock, clears the editor and cannot be replayed after authorization. Four focused tests, 30 scenes, eight rendering tests, 23 core tests and five scenarios passed.
- These are model-level reproductions and capture-free controls. They do not prove visible disclosure before the fix or actual cover timing after it. Retain the native editor, private lock and hardware gates.
- `e013f4f` · The independent worker reproduced eight failed assertions after a genuine 404 for C while A remained available beside C. Recheck both choices and the failed attempt after a peer changes the schedule. A fresh reader action is required after either changes. Four ordinary and protected combinations passed with four requests through the edit. Evicting A or successfully checking C retired the failure. The worker passed 153 related tests, seven regression and rollback tests and six driver scenarios. Integration passed 15 scenes, 98 rendering and 50 core tests plus seven scenarios.

Strict formatting and staged whitespace passed. Filtered results use `.build/M4/r5-saved-idle-*`, `r5-address-*` and `r5-failed-nested-integrated*`.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderLinkTests|SavedReviewTests|ReaderReconnectTests|WindowProtectionTests|PrivateReaderTests|WindowSessionTests|LinkDraftTests|WindowLinkTests|ReaderOnlineUpdateTests|SavedLinkSceneTests|LinkManagementSceneTests|SupersededLinkTests|ReaderRetentionTests|ReaderRecoveryRetentionTests|WindowRecoveryTests|LibraryPreviewTests|LinkedListTests|OnlineOpeningTests|LinkRemovalTests|ReaderRestorationTests|WindowProtectionSceneTests|PrivateSceneTests|PublisherWithdrawalTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LinkDraftTests|LinkEntrySceneTests|ReaderLinkTests|WindowProtectionTests|PrivateReaderTests|PrivateOpeningTests|OpeningStatusTests|FileEventTests|ApprovedLinkTests|FirstLinkViewTests|PublisherIdentityTests|linkEntry|addressUsesOneEditableAccessibilityElementAndRestoresTheSharedEditor|emptyLinkPanel'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'readerReconnectKeepsTheFailedUpdateBesideAnOfflineVersionThroughScheduleChanges|readerReconnectBeforeRollbackAsksBeforeOpeningAnotherRevision|reconnectDuringPeerRollbackFollowsTheLibraryOrRestoredTarget|withdrawnSavedUpdateDuringPeerRollbackKeepsTheOfflineChoice|readerReconnectKeepsTheOfflineChoiceAfterAFailedPublisherRequest|readerReconnectRetiresTheFailureAfterAPeerRestoresAccessOrReplacesTheOnlineOffer|linkedOpenChecksTheChosenRevisionAgainWhenItReadsTheBody|SavedReviewTests|SavedLinkSceneTests|ReaderReconnectTests|ReaderRecheckTests|ReaderRecoveryRetentionTests|ReaderRetentionTests|ReaderLinkTests|ReaderRevisionTests|LinkedOpenTests|SavedUpdateTests|SavedActivationTests|ValidatedActivationTests|ValidatedViewTests|WindowRecoveryTests|DownloadRetentionTests|PublisherWithdrawalTests|LinkRemovalTests|WindowLinkSettingTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in private-lock private-removal offline-version linked-refresh linked-online linked-schedule linked-storage policy-restart; do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## 30 December 2026 · R5 saved update and rollback deadlines

- `fe8f8de` · The independent concern reproduced at `e013f4f`. With the alarm delayed, ordinary and private controls kept both a stale offline promise and actions that could postpone or reconnect. Tests cover the exact deadline, a clock correction behind verification, and an expiring copy beside another choice. The filtered failing run reported 20 scene issues and 17 rendering issues, including consequences of activating retained buttons. The store already checked the bytes. A view and its retained actions must independently check the live policy.
- Keep the opaque inspection on the scene. The panel can disappear on a redraw before the timer, wake or clock event arrives. Withdrawing the actions must still allow local reinspection. An already-submitted expired rollback explains the loss and allows a local retry. No forced switch, implicit verification request or change to Later recovery.
- Five focused tests passed. The first broader run found four failures at ReaderReconnectTests.swift line 619 and the isolated removal control confirmed all four. An unlimited offer sampled the fixture clock during a synchronous presentation read, before the held byte read. Resolve time limits first and avoid the clock entirely when neither choice has a deadline. The original removal barrier and assertions remain intact. Eight focused tests and the full comparison then passed (40 scenes, 151 rendering, 96 core) with nine driver scenarios, strict formatting and staged whitespace.
- Inspected eight fresh ordinary deadline previews plus 16 Reader and Open URL images in both appearances. A newly expired update gained Verify and View Update and the offline alternative. Expiring the alternative removed its opening and position controls. The Welcome, address, reading and narrow recovery surfaces retained legible actions. No private captures. Native timing, focus and speech remain with #22. Filtered results use `.build/M4/r5-review-timer-*` and `r5-saved-deadline-*`.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'savedReviewRejectsAnExpiredRollbackBeforeOpeningOrReconnecting|offlineReviewStopsPromisingAccessAtTheDeadlineOrBeforeVerification|ordinarySceneOfflineRecoveryRechecksTheUpdatesOwnDeadline|ordinarySceneOfflineRecoveryWithdrawsOnlyTheExpiredChoice|offlineReviewFindsTheNextEligibleCopyWhenTheOfferedVersionExpires|readerRemovalDuringSavedPassageMappingCannotRestoreTheChoice|readerSavedUpdateLaterRetainsTheOriginalPositionAndWaitsForAWritableLibrary|readerSavedUpdateLaterDoesNotOutliveAuthorizationOrCancelTheNextReview'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderLinkTests|SavedReviewTests|ReaderReconnectTests|WindowProtectionTests|PrivateReaderTests|WindowSessionTests|LinkDraftTests|WindowLinkTests|ReaderOnlineUpdateTests|SavedLinkSceneTests|LinkManagementSceneTests|SupersededLinkTests|ReaderRetentionTests|ReaderRecoveryRetentionTests|WindowRecoveryTests|LibraryPreviewTests|LinkedListTests|OnlineOpeningTests|LinkRemovalTests|ReaderRestorationTests|WindowProtectionSceneTests|PrivateSceneTests|PublisherWithdrawalTests|ReaderRecheckTests|ReaderRevisionTests|SavedUpdateTests|SavedActivationTests|ValidatedActivationTests|ValidatedViewTests|WindowLinkSettingTests|ReaderLibraryTests|LibraryChangesTests|DownloadRetentionTests|RevisionChoiceTests|RevalidationTests|SavedChangeSceneTests|LinkStatusTests|LinkUpdateTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in private-lock private-removal offline-version linked-refresh linked-online linked-storage policy-restart linked-schedule bookmarks; do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
scripts/ui preview reader
scripts/ui preview open-url
```

## 30 December 2026 · R5 checking status in the observing window

- `d2c1e5d` · Independent testing confirmed the remaining observation from review of `24b8d9a`. At the worker’s idle deadline an authorized observer could see Checking and lose Retry even though a fresh read showed Interrupted. A held synthetic check with two independent clocks reproduced seven assertions five times in the isolated worktree, also seen in three loopback trials. The observer’s preview, pin and revision remained valid. Extending the worker deadline and completing a 304 were positive controls.
- Integration confirmed all seven mismatches and two more if a 304 finished before notification. A visible inspection now keeps a weak reference to the worker’s authorization and its live deadline. Show the existing durable interruption if that authorization expires during the reservation. When the task ends withdraw the stale status until a new inspection can determine the outcome. Keep local check failures and cancellation ownership separate. No catalog, clock, retry or network behavior changed.
- The focused control passed for expiry and extension. Fifteen scenes, 71 rendering tests, 95 core tests and eight scenarios passed along with strict formatting and staged whitespace. Filtered results use `.build/M4/r5-cached-worker-*`. Re-review of these changes remains separate.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter privatePublisherStatusRechecksTheWorkerAfterInspection
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'WindowLinkTests|LibraryPreviewTests|PublisherCheckTests|PublisherRefreshTests|NetworkRefreshTests|ScheduledPassTests|WindowProtectionTests|PolicyRevocationTests|ReaderRevisionTests|ReaderRecheckTests|LinkCheckTests|LinkStatusTests|LinkUpdateTests|LinkedListTests|LinkManagementSceneTests|WindowLinkSettingTests|UpdatePreferenceTests|LinkRemovalTests|LibraryChangesTests|WindowLinkStatusTests|WindowExpiryTests|ReaderLinkTests|WindowRecoveryTests|DownloadRetentionTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in policy-restart private-lock private-removal linked-refresh linked-schedule linked-online linked-storage offline-version; do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## 30 December 2026 · R2 repeated addresses and a pending first registration

- The next independent review stopped before completing R2. Its partial observation about a repeated address led to two separate controlled reproductions on `c8016ee`. After a failed repeat open, a peer made B the default before Retry. A second first-time window could also join A, wait in its connecting callback, and silently open B after the peer accepted B. The rendering and core selections each failed four assertions across ordinary and protected libraries. A direct selected document remained a positive comparison. No release credit is taken for the incomplete review.
- `3053668` · Carry document, download generation and chosen revision together from the catalog lookup or the first successful registration. The same value follows the window callback, recovery and local read. Re-resolving the default after a callback loses what was chosen. The identity contains no address or PDF text, is never serialized, and adds no publisher request. A changed target needs a new explicit decision and the removal controls still prevent an old Retry from restoring a removed download.
- Fifteen focused tests passed. The wider run passed 34 scene, 170 rendering and 203 core tests plus 11 driver scenarios. Strict formatting and staged whitespace passed. Filtered results use `.build/M4/r2-address-selection-*`. Independent review of the revised behavior is pending.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'retryOfAnExistingAddressRequiresConsentForAPeersNewDefault|delayedFirstOpenCannotIgnoreAnotherWindowsRegistrationOrRemoval|FirstOpenTests|PublisherIdentityTests|readerRetryCannotRedownloadAfterRemovalInAnotherStore|readerReconnectBeforeRollbackAsksBeforeOpeningAnotherRevision|reconnectDuringPeerRollbackFollowsTheLibraryOrRestoredTarget|withdrawnSavedUpdateDuringPeerRollbackKeepsTheOfflineChoice|readerReconnectKeepsTheOfflineChoiceAfterAFailedPublisherRequest|readerReconnectRetiresTheFailureAfterAPeerRestoresAccessOrReplacesTheOnlineOffer|linkedOpenChecksTheChosenRevisionAgainWhenItReadsTheBody'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PublisherCheckTests|SavedActivationTests|SavedUpdateTests|ValidatedViewTests|ReaderReconnectTests|SavedReviewTests|FirstLinkViewTests|ApprovedLinkTests|OnlineOpeningTests|RevisionActivationTests|ReaderRevisionTests|WindowLinkTests|PolicyRevocationTests|RevisionChoiceTests|LinkRemovalTests|OnlineCheckTests|RollbackTests|ReaderRecheckTests|ReaderRestorationTests|WindowRecoveryTests|SupersededLinkTests|ReaderLinkTests|LinkedOpenTests|NetworkOpenTests|FirstOpenTests|ReturningPublisherTests|WindowDestinationTests|WindowProtectionTests|LinkDraftTests|ValidatedActivationTests|RevalidationTests|PublisherWithdrawalTests|PublisherRefreshTests|NetworkRefreshTests|LinkedDestinationTests|LibraryChangesTests|LinkedListTests|ReaderWindowTests|WindowLinkStatusTests|SavedLinkSceneTests|LinkUpdateTests|SavedChangeSceneTests|ReaderMonitoringTests|WindowLinkSettingTests|ReaderRetentionTests|OpeningNavigationTests|WindowProgressTests|RevisionLeaseTests|DownloadRetentionTests|LinkSettingsTests|ReaderLibraryTests|ReaderBookmarkTests|WindowBookmarksTests|LibraryPreviewTests|RecentDocumentTests|WindowHistoryTests|LinkedStoreTests|PublisherIdentityTests|CatalogPressureTests|DownloadAdmissionTests|PublisherRouteTests|LinkEntrySceneTests|LinkDraftTests|FirstRegistrationTests|OpeningStatusTests|LinkEntryTests|ReaderUpdateTests|RefreshReservationTests|FirstOpenTests|CheckPublisherTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in policy-restart private-lock private-removal linked-refresh linked-storage linked-online offline-version cold-restart linked-schedule bookmarks local-restart; do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## 30 December 2026 · R1/R3 ordering, visible lines and Find

- Independent recheck at `0142a1b` confirmed the five earlier repairs on their original paths and identified six more interleavings. Four responses follow. Interrupted Next and the final remembered-file transaction still need separate controls.
- `bf87eab` · Reader selection before Remember returned failed both focus directions. Keep intent from selection time through registration. `59b4f19` · Go assigned its focus and order after page extraction. Three assertions failed when focus changed or another window selected a passage. Apply the order captured on Go only to the committed jump. A deliberate missing reset reproduced the later-selection failure. Each window still restores its own passage. The worker passed 221 then 222 related tests, including separate five-run timing groups. Integration passed 47 then 59 tests and the four short scenarios below at each step.
- `0ef7c06` · A second clip change behind slow neighboring-page extraction left an earlier page available to bookmarks, close and Original. Five initial failures grew to ten across eight tests. Capture authorized visible lines synchronously and coalesce only neighboring text preparation. Ignore covered clips and realign before showing the reader again. Added backward scroll, selection, pending Go, removal, keyboard, Find and panel controls. The worker passed 330 related tests and 27 timing controls five times. Integration passed 144 tests and eight scenarios. Inspected eight fresh ordinary Reader previews in Light and Dark. Text, welcome and recovery controls remained readable at standard and narrow widths.
- One worker `bookmarks` run failed at `recoverBookmarks`. Preserve the failure despite six successful full replays, 20 isolated restart probes and a later successful standard run. Independent investigation found that restart uses WindowSession directly. Four controlled first-step runs distinguished a wrong expected mode from a worker grant failure. The original cause remains unknown. No relaxation, retry policy or release credit.
- `16d82fc` · Four initial failures and eight expanded failures showed that Find submitted during an Original turn silently returned to ready. Wait only for that mapping and still reject later navigation, cancellation, replacement and lock. The worker passed 167 related tests and ten WindowFind runs. Integration passed 91 scene, 61 rendering and 71 core tests, the four short scenarios and the ordinary Find previews in both appearances. The selected passage, query and wrapped-page feedback remained visible.
- Strict lint and staged whitespace passed on all four changes. Filtered integration results use `.build/M4/r1-{reader-selection,go,scroll,find}-merged*`. The short scenario set comprises the first four names below. Live keyboard delivery, physical focus and scrolling, accessibility and final candidate verification remain open.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'rememberingKeepsTheFocusOfAReaderSelectionBeforeRegistrationReturns|ReaderClosingTests|WindowProgressTests|WindowDestinationTests|ReadingPresentationTests|ReadingHistoryTests|WindowFocusTests|OriginalPositionTests|ReaderRestorationTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'rememberingKeepsTheFocusOfAReaderSelectionBeforeRegistrationReturns|ReaderClosingTests|WindowProgressTests|WindowDestinationTests|ReadingPresentationTests|ReadingHistoryTests|WindowFocusTests|OriginalPositionTests|ReaderRestorationTests|delayedGoKeepsTheOriginalFocusAndYieldsToALaterPeerSelection|ReaderNavigationTests|WindowNavigationTests|WindowContentsTests|WindowFindTests|OpeningNavigationTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'rememberingKeepsTheFocusOfAReaderSelectionBeforeRegistrationReturns|ReaderClosingTests|WindowProgressTests|WindowDestinationTests|ReadingPresentationTests|ReadingHistoryTests|WindowFocusTests|OriginalPositionTests|ReaderRestorationTests|delayedGoKeepsTheOriginalFocusAndYieldsToALaterPeerSelection|ReaderNavigationTests|WindowNavigationTests|WindowContentsTests|WindowFindTests|OpeningNavigationTests|ReaderScrollTests|ReaderActionsTests|WindowProtectionTests|ReaderSelectionTests|ModeSwitchTests|ReaderCanvasTests|ReaderWindowTests|ReadingSurfaceTests|LocalRemovalTests|ReaderBookmarkTests|OriginalReaderTests|WindowBookmarksTests|ReaderRetentionTests|ReaderRecoveryRetentionTests|ReaderMonitoringTests|WindowRecoveryTests|OriginalNavigationTests|ReadingSliceTests|DocumentLifetimeTests|FindSceneTests|OriginalSceneTests|ReaderControlsTests|ReaderScrollDuringExpansion|ReaderFocusTests|ReaderToolbarTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'rememberingKeepsTheFocusOfAReaderSelectionBeforeRegistrationReturns|ReaderClosingTests|WindowProgressTests|WindowDestinationTests|ReadingPresentationTests|ReadingHistoryTests|WindowFocusTests|OriginalPositionTests|ReaderRestorationTests|delayedGoKeepsTheOriginalFocusAndYieldsToALaterPeerSelection|ReaderNavigationTests|WindowNavigationTests|WindowContentsTests|WindowFindTests|OpeningNavigationTests|ReaderScrollTests|ReaderActionsTests|WindowProtectionTests|ReaderSelectionTests|ModeSwitchTests|ReaderCanvasTests|ReaderWindowTests|ReadingSurfaceTests|LocalRemovalTests|ReaderBookmarkTests|OriginalReaderTests|WindowBookmarksTests|ReaderRetentionTests|ReaderRecoveryRetentionTests|ReaderMonitoringTests|WindowRecoveryTests|OriginalNavigationTests|ReadingSliceTests|DocumentLifetimeTests|FindSceneTests|OriginalSceneTests|ReaderControlsTests|ReaderScrollDuringExpansion|ReaderFocusTests|ReaderToolbarTests|DocumentSearchTests|ReadingWarningTests|WindowSessionTests|WindowReadingTests|DocumentContentsTests|ProgressiveReadingTests|PrivateProgressTests|ReaderWarningTests|ViewportTests|RelativePageTests|SourceSelectionTests|PrivateReaderTests|FieldEditorTests|ReaderRequestTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in reader-smoke local-restart bookmarks private-lock private-removal linked-refresh offline-version cold-restart; do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
scripts/ui preview reader
scripts/ui preview find
```

## 30 December 2026 · R1/R3 interrupted navigation and remembered-file publication

- `c017056` · The independent interrupted Next control reproduced seven failures on `af7bdc8`. Reserving a jump before the pending Original page finished mapping could invalidate the physical turn even when switching to Reader cancelled Next. Capture the jump order on input, finish the observed page and check cancellation before reserving another destination. The four focused controls passed five more times. The broader run passed 76 scene, 61 rendering and 71 core tests plus eight scenarios.
- `77096ca` · A second worker reproduced a false saved state during a remembered-file switch. On `c017056`, a real offscreen PDFKit page turn during installation led to 11 failures across success, cancellation and a competing grant renewal. The earlier-turn control passed. Holding storage after commit exposed nine more failures with the initial eight post-commit cases.
- Keep bookmark edits, Forget and explicit revision acceptance protected. Permit observed viewport input on the outgoing PDF during plain resume. A pending mapping or accepted edit invalidates an uncommitted attempt. After commit, finish pending input again without replaying the renewal. Keep actual passage and focus order, but order the departing destination before the new file and revision. If saving fails, retain the outgoing PDF, rejected edit and a destination correction for explicit Retry. The temporary order is absent from the catalog format.
- Added cross-page Original selection and explicit reopening of a peer's newly adopted revision. Removing both ordering protections and the precommit guard locally produced eight scene failures and four grant/position rollback failures. Restored those checks. All six tests passed, including ten parameterized post-commit controls. The wider run passed 95 scene, 67 rendering and 123 core tests and the same eight scenarios. Strict formatting and staged whitespace passed. Filtered results use `.build/M4/r1-interrupted-next-*`, `r1-next-repeat.log` and `r1-install-*`. Independent persistence recheck requested. Actual desktop input, signed cold reopening and owner checks remain open.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'interruptedNextKeepsThePendingOriginalTurn|completedNextSupersedesThePendingOriginalTurn|findWaitingForAnOriginalTurnYieldsToLaterInput|delayedGoKeepsTheOriginalFocusAndYieldsToALaterPeerSelection'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'rememberingKeepsTheFocusOfAReaderSelectionBeforeRegistrationReturns|ReaderClosingTests|WindowProgressTests|WindowDestinationTests|ReadingPresentationTests|ReadingHistoryTests|WindowFocusTests|OriginalPositionTests|ReaderRestorationTests|delayedGoKeepsTheOriginalFocusAndYieldsToALaterPeerSelection|ReaderNavigationTests|WindowNavigationTests|WindowContentsTests|WindowFindTests|OpeningNavigationTests|ReaderScrollTests|ReaderActionsTests|WindowProtectionTests|ReaderSelectionTests|ModeSwitchTests|ReaderCanvasTests|ReaderWindowTests|ReadingSurfaceTests|LocalRemovalTests|ReaderBookmarkTests|OriginalReaderTests|WindowBookmarksTests|ReaderRetentionTests|ReaderRecoveryRetentionTests|ReaderMonitoringTests|WindowRecoveryTests|OriginalNavigationTests|ReadingSliceTests|DocumentLifetimeTests|FindSceneTests|OriginalSceneTests|ReaderControlsTests|ReaderScrollDuringExpansion|ReaderFocusTests|ReaderToolbarTests|DocumentSearchTests|ReadingWarningTests|WindowSessionTests|WindowReadingTests|DocumentContentsTests|ProgressiveReadingTests|PrivateProgressTests|ReaderWarningTests|ViewportTests|RelativePageTests|SourceSelectionTests|PrivateReaderTests|ReaderRequestTests|interruptedNextKeepsThePendingOriginalTurn|completedNextSupersedesThePendingOriginalTurn|findWaitingForAnOriginalTurnYieldsToLaterInput|delayedGoKeepsTheOriginalFocusAndYieldsToALaterPeerSelection'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'RememberedInstallation'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'rememberingKeepsTheFocusOfAReaderSelectionBeforeRegistrationReturns|ReaderClosingTests|WindowProgressTests|WindowDestinationTests|ReadingPresentationTests|ReadingHistoryTests|WindowFocusTests|OriginalPositionTests|ReaderRestorationTests|delayedGoKeepsTheOriginalFocusAndYieldsToALaterPeerSelection|ReaderNavigationTests|WindowNavigationTests|WindowContentsTests|WindowFindTests|OpeningNavigationTests|ReaderScrollTests|ReaderActionsTests|WindowProtectionTests|ReaderSelectionTests|ModeSwitchTests|ReaderCanvasTests|ReaderWindowTests|ReadingSurfaceTests|LocalRemovalTests|ReaderBookmarkTests|OriginalReaderTests|WindowBookmarksTests|ReaderRetentionTests|ReaderRecoveryRetentionTests|ReaderMonitoringTests|WindowRecoveryTests|OriginalNavigationTests|ReadingSliceTests|DocumentLifetimeTests|FindSceneTests|OriginalSceneTests|ReaderControlsTests|ReaderScrollDuringExpansion|ReaderFocusTests|ReaderToolbarTests|DocumentSearchTests|ReadingWarningTests|WindowSessionTests|WindowReadingTests|DocumentContentsTests|ProgressiveReadingTests|PrivateProgressTests|ReaderWarningTests|ViewportTests|RelativePageTests|SourceSelectionTests|PrivateReaderTests|ReaderRequestTests|interruptedNextKeepsThePendingOriginalTurn|completedNextSupersedesThePendingOriginalTurn|findWaitingForAnOriginalTurnYieldsToLaterInput|RememberedInstallation|RelinkTests|LocalReplacementTests|RememberedReplacementTests|SavedReplacementTests|ForgetWindowTests|LocalFilesTests|WindowSaveTests|RememberedFileTests|ReaderFileTests|ReaderSessionTests|ProgressRecoveryTests|PersonalBookmarkTests|LibraryChangesTests|WindowSessionReadingTests|BookmarkVisitTests|RevisionActivationTests|SavedActivationTests|LinkRemovalTests|LocalAccessTests|RestorableReaderTests|PrivateWindowsTests|ReaderProtectionTests|WindowAuthorizationTests|ReaderStatusTests|RegistrationTests|FileRegistrationTests|FileEventTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in reader-smoke local-restart bookmarks private-lock private-removal linked-refresh offline-version cold-restart; do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## 30 December 2026 · R2 an unmatched online response after a withdrawal

- Independent recheck at `54eea7c` confirmed the original Library reconnect, saved-window, repeated-address and waiting-registration cases. It found a different error in both protection scopes. A remained displayed and available offline. A peer accepted B, then received a 304 withdrawing storage. A's check returned different no-store C. The unmatched body was attributed to B. B appeared verified 30 minutes later, A lost its offer and Later failed. Eight assertions failed on `d5b0a59`. The control with B still public passed. Requiring the actual visible offer for deferral reproduced eight issues.
- `8d9fad0` · Only a positive match or a valid 304 can verify specific bytes. Withdrawal already deleted B's digest. Keep B's verification time and advance the publisher check for an unmatched response. Store no restricted body or fingerprint. Preserve the active revisions, allow deferring the online offer in one window and make a fresh, unconditional request on explicit opening. The initial identical withdrawal and rollback controls still pass.
- Six focused tests passed. The wider run passed 35 scene and 172 rendering tests before 43 issues in 224 core tests. [#31](issue-31.md) records the first request failures, serial and parallel comparisons and their limits. Both subsequent 224-test comparisons passed, as did 11 driver scenarios. No changes to deadlines, request counts or release gates. Strict lint and staged whitespace passed. The driver withdrawal state and direct transfer API comparison are separate review items.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'readerOffersChangedOnlineEditionAfterDefaultWasWithdrawn|readerOffersChangedOnlineEditionAfterDefaultStayedPublic|rollbackAfterAnIdenticalWithdrawalKeepsTheListingInSyncWithReaderChoices|readerOnlineUpdateKeepsTheOldPinnedCopyAndNeverOffersTheBodyOfTheCheck|readerOnlineUpdateRemembersLaterOnlyForTheChoosingWindowAndOnlyForThisCheck|approvedAddressResumesTheExactSourceOfflineWithItsExistingConsentAndPosition'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PublisherCheckTests|SavedActivationTests|SavedUpdateTests|ValidatedViewTests|ReaderReconnectTests|SavedReviewTests|FirstLinkViewTests|ApprovedLinkTests|OnlineOpeningTests|RevisionActivationTests|ReaderRevisionTests|WindowLinkTests|PolicyRevocationTests|RevisionChoiceTests|LinkRemovalTests|OnlineCheckTests|RollbackTests|ReaderRecheckTests|ReaderRestorationTests|WindowRecoveryTests|SupersededLinkTests|ReaderLinkTests|LinkedOpenTests|NetworkOpenTests|FirstOpenTests|ReturningPublisherTests|WindowDestinationTests|WindowProtectionTests|LinkDraftTests|ValidatedActivationTests|RevalidationTests|PublisherWithdrawalTests|PublisherRefreshTests|NetworkRefreshTests|LinkedDestinationTests|LibraryChangesTests|LinkedListTests|ReaderWindowTests|WindowLinkStatusTests|SavedLinkSceneTests|LinkUpdateTests|SavedChangeSceneTests|ReaderMonitoringTests|WindowLinkSettingTests|ReaderRetentionTests|OpeningNavigationTests|WindowProgressTests|RevisionLeaseTests|DownloadRetentionTests|LinkSettingsTests|ReaderLibraryTests|ReaderBookmarkTests|WindowBookmarksTests|LibraryPreviewTests|RecentDocumentTests|WindowHistoryTests|LinkedStoreTests|PublisherIdentityTests|CatalogPressureTests|DownloadAdmissionTests|PublisherRouteTests|LinkEntrySceneTests|FirstRegistrationTests|OpeningStatusTests|LinkEntryTests|ReaderUpdateTests|RefreshReservationTests|CheckPublisherTests|ReaderWithdrawnPublisherTests|PolicyJournalTests|ReaderLinkStatusTests|OnlineUpdateTests|PersonalBookmarkTests|RememberedLinkTests|DetachedRevisionTests|LibraryRevisionTests|ordinarySceneLibraryKeepsTheDeferred|ordinarySceneLibraryKeepsTheSavedCopy|ordinarySceneOnlineWithdrawal|ordinarySceneOnlineUpdateTakesNoAction|ordinarySceneSavedLinkNames|ordinaryScenePreviousVersions'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in policy-restart private-lock private-removal linked-refresh linked-storage linked-online offline-version cold-restart linked-schedule bookmarks local-restart; do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## 30 December 2026 · R2 direct requests and withdrawn access in the driver

- The independent follow-up at `54eea7c` distinguished the ability to request a temporary copy from a change that can be deferred. With identical bytes and a new no-store policy, four contract cases failed and eight of twelve separate observations disagreed with the reader. `96388d1` uses the saved item's change flag for the driver's update and Later actions. An explicit online open remains available. All twelve observations, all 25 contracts and six scenarios passed, including rollback, both library scopes and a genuinely changed response.
- An explicit transfer can ask the publisher for a response even when a saved copy is usable. It does not authorize switching editions. In each scope, both direct address and validated document opens accepted a peer's newly selected B during a conditional request for a reader still on A. The four original probes failed. Adding the queued case and checking errors, display and validators produced 20 failed assertions across eight combinations.
- `3ad8639` carries the selected revision and download generation through reservation, response validation and reopening. A waiting reader makes no request after the choice changes. An in-flight response cannot switch that window. The peer stays on B. A publisher returning to A after an unaccepted change can still validate A. Twelve focused tests, 34 scene, 172 rendering and 205 core tests in the wider selection, and eleven driver scenarios passed. Strict lint and staged whitespace checks passed. The independent recheck and full candidate gates remain open.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'DirectTransferChoiceTests|ReturningPublisherTests|ValidatedViewTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PublisherCheckTests|SavedActivationTests|SavedUpdateTests|ValidatedViewTests|ReaderReconnectTests|SavedReviewTests|FirstLinkViewTests|ApprovedLinkTests|OnlineOpeningTests|RevisionActivationTests|ReaderRevisionTests|WindowLinkTests|PolicyRevocationTests|RevisionChoiceTests|LinkRemovalTests|OnlineCheckTests|RollbackTests|ReaderRecheckTests|ReaderRestorationTests|WindowRecoveryTests|SupersededLinkTests|ReaderLinkTests|LinkedOpenTests|NetworkOpenTests|FirstOpenTests|ReturningPublisherTests|WindowDestinationTests|WindowProtectionTests|LinkDraftTests|ValidatedActivationTests|RevalidationTests|PublisherWithdrawalTests|PublisherRefreshTests|NetworkRefreshTests|LinkedDestinationTests|LibraryChangesTests|LinkedListTests|ReaderWindowTests|WindowLinkStatusTests|SavedLinkSceneTests|LinkUpdateTests|SavedChangeSceneTests|ReaderMonitoringTests|WindowLinkSettingTests|ReaderRetentionTests|OpeningNavigationTests|WindowProgressTests|RevisionLeaseTests|DownloadRetentionTests|LinkSettingsTests|ReaderLibraryTests|ReaderBookmarkTests|WindowBookmarksTests|LibraryPreviewTests|RecentDocumentTests|WindowHistoryTests|LinkedStoreTests|PublisherIdentityTests|CatalogPressureTests|DownloadAdmissionTests|PublisherRouteTests|LinkEntrySceneTests|FirstRegistrationTests|OpeningStatusTests|LinkEntryTests|ReaderUpdateTests|RefreshReservationTests|CheckPublisherTests|DirectTransferChoiceTests|ReaderWithdrawnPublisherTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in policy-restart private-lock private-removal linked-refresh linked-storage linked-online offline-version cold-restart linked-schedule bookmarks local-restart
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
python3 Tests/Driver/contract.py .build/debug/unbound-driver --complete
```

## 30 December 2026 · R1 cancelling and retrying a file resume

An independent recheck at `77096ca` passed the 143 prior checks twice and all eight added comparisons three times. Seven new regressions produced the same 42 assertions on three runs. Four affected file installation and recovery. The three delayed navigation paths remain separate work.

- `6e2e26b` · A superseded transaction rolled back, yet pressing Cancel during the outgoing save allowed a fresh grant renewal. Six assertions failed when testing before and after the rollback. Remember cancellation until that transaction's outcome is known. A committed switch finishes. A cancelled retry leaves the old window and its saved passage intact. Twelve consecutive interruptions without cancellation still converge on one commit. Seven focused and 111 wider tests and four scenarios passed. The added post-commit control and both surrounding tests passed.
- `00c37e3` · An obsolete row remained actionable when its writer closed, locked or reauthenticated. The original probes failed twelve assertions. Checking at commit itself added sixteen. Retire the affected listing at commit, then notify observers using their own current permits. A rolled-back replacement retains its row. Sixteen focused and 185 wider tests and eight scenarios passed.
- `a1918d3` · Input that returned to the starting passage could be overwritten by another window's preferred position. The first test presenter also delayed later cold reads. Removing it immediately after the coordinated read isolated eight failures before and after commit. Count accepted changes on the displayed opening, including round trips. Unchanged input still follows the saved default. Thirteen focused tests, 227 wider tests, eight scenarios and four repetitions of the eight-case comparison passed.
- `9ce31c9` · Retrying a failed outgoing page save also replayed a completed relink. Eight assertions failed, including changing the grant twice and overwriting a peer's newer location. Retry now reads the committed grant without selecting a file again. A change before or during that read keeps the outgoing PDF and requires a fresh open. The four cases checked the cold bookmark, access generation, path, outgoing passage and recovery. Ninety scene and 84 core tests passed. One of the 81 rendering tests threw at the declaration of `readerRetentionForgettingTheRequestedFileKeepsOnlyTheDisplayedEditRetry`, line 195. It passed alone. Both the serial and parallel comparisons of those 81 tests passed, followed by eight driver scenarios. The initial throw remains unclassified under independent investigation. No live bookmarks or personal Library were used.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'FileResumeCancellationTests|inputAfterRememberedInstallationCommits|supersededRememberedInstallationRollsBackTheGrantAndWindowPosition'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'FileResumeCancellationTests|FileResumePublicationTests|FileResumeRetryTests|RememberedInstallation|RememberedSwitchTests|ResumeSceneTests|OpeningStatusTests|ReaderClosingTests|WindowProgressTests|WindowDestinationTests|WindowProtectionTests|ReadingHistoryTests|RelinkTests|OpeningNavigationTests|WindowSessionTests|RememberedReplacementTests|ReaderRestorationTests|WindowRecoveryTests|DocumentLifetimeTests|LibraryChangesTests|RememberedFileTests|LocalReplacementTests|FileEventTests|SavedReplacementTests|WindowReadingTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'FileResumePublicationTests|RelinkTests|RememberedReplacementTests|RememberedInstallation|RememberedSwitchTests|FileResumeCancellationTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'FileResumeCancellationTests|FileResumePublicationTests|FileResumeRetryTests|RememberedInstallation|RememberedSwitchTests|ResumeSceneTests|OpeningStatusTests|ReaderClosingTests|WindowProgressTests|WindowDestinationTests|WindowProtectionTests|ReadingHistoryTests|RelinkTests|OpeningNavigationTests|WindowSessionTests|RememberedReplacementTests|ReaderRestorationTests|WindowRecoveryTests|DocumentLifetimeTests|LibraryChangesTests|RememberedFileTests|LocalReplacementTests|FileEventTests|SavedReplacementTests|WindowReadingTests|ReaderRetentionTests|ReaderRecoveryRetentionTests|LibraryPreviewTests|WindowLibraryTests|LibrarySearchTests|ReaderLibraryTests|LocalRemovalTests|LibraryRemovalTests|ReaderRemovalTests|LibraryManagementTests|ForgetLocalTests|LocalRevisionTests|LocalBookmarkTests|PrivateReaderTests|PrivateWindowsTests|ReaderMonitoringTests|WindowBookmarksTests|LibraryRevisionTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'sameFileReopenFollowsTheLastVisibleChoice|RememberedInstallation|RememberedSwitchTests|FileResumeCancellationTests|OpeningNavigationTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'FileResumeCancellationTests|FileResumePublicationTests|ReaderClosingTests|ReaderScrollTests|RememberedInstallation|WindowFindTests|WindowProgressTests|RelinkTests|RememberedSwitchTests|ReadingHistoryTests|WindowDestinationTests|ReadingPresentationTests|RememberedReplacementTests|WindowBookmarksTests|WindowContentsTests|WindowProtectionTests|WindowReadingTests|WindowRecoveryTests|DocumentLifetimeTests|LibraryChangesTests|OpeningNavigationTests|OriginalReaderTests|ReaderCanvasTests|ReaderRestorationTests|ReaderWindowTests|ReaderRetentionTests|LocalRevisionTests|RememberedFileTests|ReaderProgressTests|WindowSessionTests|LocalReviewTests|FileOpeningTests|LocalReplacementTests|RememberedInstallationTests|RememberedLibraryTests|LocalHistoryTests|LocalFileTests|ReaderRecoveryRetentionTests|ReaderLibraryTests|ReaderBookmarkTests|LibraryPreviewTests|WindowLibraryTests|ReaderReopenTests|ReaderRecoveryTests|LocalAccessTests|FileResumeRetryTests|SavedReplacementTests|LocalStoreTests|ResumeSceneTests|RememberedInstallation|LocalFileSceneTests|ReaderMonitoringTests|WindowLinkStatusTests|ReaderRecheckTests|ReaderFindTests|ReaderPreferencesTests|ReadingMotionTests|WindowCommandsTests|ReaderNavigationTests|WindowStyleTests|ReaderScrollTests|ReaderExpansionTests|ReaderModeTests|FindSceneTests|ReaderSelectionTests|OriginalSelectionTests|ReaderFocusTests|OriginalReaderTests|ViewerNavigationTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'retryingALatePositionSaveDoesNotReplayACommittedRelink'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'FileResumeCancellationTests|FileResumePublicationTests|FileResumeRetryTests|RememberedInstallation|RememberedSwitchTests|ResumeSceneTests|OpeningStatusTests|ReaderClosingTests|WindowProgressTests|WindowDestinationTests|WindowProtectionTests|ReadingHistoryTests|RelinkTests|OpeningNavigationTests|WindowSessionTests|RememberedReplacementTests|ReaderRestorationTests|WindowRecoveryTests|DocumentLifetimeTests|LibraryChangesTests|RememberedFileTests|LocalReplacementTests|FileEventTests|SavedReplacementTests|WindowReadingTests|ReaderRetentionTests|ReaderRecoveryRetentionTests|LibraryPreviewTests|WindowLibraryTests|LibrarySearchTests|ReaderLibraryTests|LocalRemovalTests|LibraryRemovalTests|ReaderRemovalTests|LibraryManagementTests|ForgetLocalTests|LocalRevisionTests|LocalBookmarkTests|PrivateReaderTests|PrivateWindowsTests|ReaderMonitoringTests|WindowBookmarksTests|LibraryRevisionTests|FileRemovalTests|ReaderWindowTests|ReaderProblemTests|ContinueReadingTests|ReaderControlsTests|SavedChangeSceneTests|RememberedFileTests|ReaderRecoveryTests|ReaderLinkTests|ReopenTests|WindowContentsTests|SavedReviewTests|ReadingPresentationTests|LibraryKeyboardTests|ReaderRevisionTests|RestorationTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in reader-smoke local-restart bookmarks private-lock private-removal linked-refresh offline-version cold-restart
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
scripts/test-swift --skip-build --filter 'readerRetentionForgettingTheRequestedFileKeepsOnlyTheDisplayedEditRetry'
scripts/test-swift --skip-build --no-parallel --filter 'UnboundRenderingTests.*(FileResumeCancellationTests|FileResumePublicationTests|FileResumeRetryTests|RememberedInstallation|RememberedSwitchTests|ResumeSceneTests|OpeningStatusTests|ReaderClosingTests|WindowProgressTests|WindowDestinationTests|WindowProtectionTests|ReadingHistoryTests|RelinkTests|OpeningNavigationTests|WindowSessionTests|RememberedReplacementTests|ReaderRestorationTests|WindowRecoveryTests|DocumentLifetimeTests|LibraryChangesTests|RememberedFileTests|LocalReplacementTests|FileEventTests|SavedReplacementTests|WindowReadingTests|ReaderRetentionTests|ReaderRecoveryRetentionTests|LibraryPreviewTests|WindowLibraryTests|LibrarySearchTests|ReaderLibraryTests|LocalRemovalTests|LibraryRemovalTests|ReaderRemovalTests|LibraryManagementTests|ForgetLocalTests|LocalRevisionTests|LocalBookmarkTests|PrivateReaderTests|PrivateWindowsTests|ReaderMonitoringTests|WindowBookmarksTests|LibraryRevisionTests|FileRemovalTests|ReaderWindowTests|ReaderProblemTests|ContinueReadingTests|ReaderControlsTests|SavedChangeSceneTests|RememberedFileTests|ReaderRecoveryTests|ReaderLinkTests|ReopenTests|WindowContentsTests|SavedReviewTests|ReadingPresentationTests|LibraryKeyboardTests|ReaderRevisionTests|RestorationTests)'
scripts/test-swift --skip-build --filter 'UnboundRenderingTests.*(FileResumeCancellationTests|FileResumePublicationTests|FileResumeRetryTests|RememberedInstallation|RememberedSwitchTests|ResumeSceneTests|OpeningStatusTests|ReaderClosingTests|WindowProgressTests|WindowDestinationTests|WindowProtectionTests|ReadingHistoryTests|RelinkTests|OpeningNavigationTests|WindowSessionTests|RememberedReplacementTests|ReaderRestorationTests|WindowRecoveryTests|DocumentLifetimeTests|LibraryChangesTests|RememberedFileTests|LocalReplacementTests|FileEventTests|SavedReplacementTests|WindowReadingTests|ReaderRetentionTests|ReaderRecoveryRetentionTests|LibraryPreviewTests|WindowLibraryTests|LibrarySearchTests|ReaderLibraryTests|LocalRemovalTests|LibraryRemovalTests|ReaderRemovalTests|LibraryManagementTests|ForgetLocalTests|LocalRevisionTests|LocalBookmarkTests|PrivateReaderTests|PrivateWindowsTests|ReaderMonitoringTests|WindowBookmarksTests|LibraryRevisionTests|FileRemovalTests|ReaderWindowTests|ReaderProblemTests|ContinueReadingTests|ReaderControlsTests|SavedChangeSceneTests|RememberedFileTests|ReaderRecoveryTests|ReaderLinkTests|ReopenTests|WindowContentsTests|SavedReviewTests|ReadingPresentationTests|LibraryKeyboardTests|ReaderRevisionTests|RestorationTests)'
```

## 30 December 2026 · R2 identical online offers in different windows

- Independent recheck at `3ad8639` confirmed queued transfers, rollback, saved fallback and the unmatched response. Two cases remained. A peer had accepted B before a restricted 200 matched displayed A, or had rolled back to A before a restricted 304 withdrew displayed B. The reader already showing the bytes offered Later and remembered that choice across reopening. At `39cdc85` the review cases failed 12 assertions and the repository regressions failed 16.
- `811811f` · A positive match now uses only existing revision IDs. The displayed reader and the driver agree on Later. The store rejects stale deferral. Another reader can defer and a saved window can fetch the edition again. Unmatched C at the same virtual instant still appears in both windows. Duplicate and legacy catalog controls passed. No restricted body, title, digest or new source is kept for comparison.
- An early version also hid recovery for saved B. Four existing saved-window checks caught this. The new saved-window control initially omitted the position save in two cases. After saving before withdrawal, all 36 focused checks passed with the original recovery expectations. The wider run passed 38 scene, 172 rendering and 227 core tests, 11 scenarios and all 25 driver contracts. The separate review patch passed all nine checks. Strict lint and staged whitespace passed. Independent reassessment and the live rehearsal remain pending.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'SupersededLinkTests|PublisherWithdrawalTests|ReaderWithdrawnPublisherTests|OnlineOpeningTests|RollbackTests|ReturningPublisherTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PublisherCheckTests|SavedActivationTests|SavedUpdateTests|ValidatedViewTests|ReaderReconnectTests|SavedReviewTests|FirstLinkViewTests|ApprovedLinkTests|OnlineOpeningTests|RevisionActivationTests|ReaderRevisionTests|WindowLinkTests|PolicyRevocationTests|RevisionChoiceTests|LinkRemovalTests|OnlineCheckTests|RollbackTests|ReaderRecheckTests|ReaderRestorationTests|WindowRecoveryTests|SupersededLinkTests|ReaderLinkTests|LinkedOpenTests|NetworkOpenTests|FirstOpenTests|ReturningPublisherTests|WindowDestinationTests|WindowProtectionTests|LinkDraftTests|ValidatedActivationTests|RevalidationTests|PublisherWithdrawalTests|PublisherRefreshTests|NetworkRefreshTests|LinkedDestinationTests|LibraryChangesTests|LinkedListTests|ReaderWindowTests|WindowLinkStatusTests|SavedLinkSceneTests|LinkUpdateTests|SavedChangeSceneTests|ReaderMonitoringTests|WindowLinkSettingTests|ReaderRetentionTests|OpeningNavigationTests|WindowProgressTests|RevisionLeaseTests|DownloadRetentionTests|LinkSettingsTests|ReaderLibraryTests|ReaderBookmarkTests|WindowBookmarksTests|LibraryPreviewTests|RecentDocumentTests|WindowHistoryTests|LinkedStoreTests|PublisherIdentityTests|CatalogPressureTests|DownloadAdmissionTests|PublisherRouteTests|LinkEntrySceneTests|FirstRegistrationTests|OpeningStatusTests|LinkEntryTests|ReaderUpdateTests|RefreshReservationTests|CheckPublisherTests|DirectTransferChoiceTests|ReaderWithdrawnPublisherTests|CatalogUpgradeTests|OldCatalogTests|CatalogRecoveryTests|DownloadLimitTests|DownloadUsageTests|PublisherHistoryTests|VersionHistoryTests|CatalogDatabaseTests|PolicyJournalTests|PublisherRevalidationTests|PublisherOfferTests|WindowLinkExpiryTests|StoredBookmarkTests|UpdatePreferenceTests|LinkRemovalSceneTests|DownloadStorageTests|ReaderWithdrawalTests|LinkManagementSceneTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in policy-restart private-lock private-removal linked-refresh linked-storage linked-online offline-version cold-restart linked-schedule bookmarks local-restart
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
python3 Tests/Driver/contract.py .build/debug/unbound-driver --complete
```

## 30 December 2026 · R5 removal and retained publisher hosts

- Four assertions in the removal checkpoint exposed an old host during cleanup. `8353373` first exposed the row lifetime for recovery checks. Its 37 Swift tests and two scenarios passed. Using the row directly for the host then passed the 22 scene and 94 rendering checks but failed two Library preview assertions. An ordinary 304 can retire a cover on a policy change while the publisher remains a valid choice.
- `889658a` separates the lifetime of that download from each listing refresh. All retained rows lose the publisher on Remove Download or Forget Link at commit, even before cleanup wakes the windows. Pin changes retain it. Fresh listings after removal can identify a still-remembered publisher. Forget Link leaves no listing and unrelated hosts stay available. The general listing lookup is internal again.
- Both focused controls, 22 scene, 94 rendering and 56 core tests, six scenarios, strict formatting and staged whitespace checks passed. This covers the store's observer group. Another store still needs the durable generation check.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'committedRemovalWithdrawsPeerClaimsBeforeCleaningDownloads|RememberedLinkTests|WindowProtectionTests|LinkRemovalTests|PublisherWithdrawalTests|LibraryPreviewTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'committedRemovalWithdrawsPeerClaimsBeforeCleaningDownloads|RememberedLinkTests|WindowProtectionTests|LinkRemovalTests|PublisherWithdrawalTests|LibraryPreviewTests|SavedReviewTests|SavedUpdateTests|ReaderLinkTests|ReaderReconnectTests|ReaderRemovalTests|LibraryRemovalTests|LibraryManagementTests|LinkRemovalSceneTests|WindowLibraryTests|LibrarySearchTests|LibraryRevisionTests|LinkedListTests|WindowLinkTests|ReaderLinkStatusTests|ReaderMonitoringTests|PrivateReaderTests|PrivateWindowsTests|LibraryWindowTests|RecentDocumentTests|LinkListTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in linked-storage private-lock private-removal linked-online offline-version linked-refresh
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## 30 December 2026 · R1 retention fixture

At `a1918d3` and with the `9ce31c9` recovery patch, a diagnostic observer delayed one catalog read triggered by the focused save. In the bookmark variant the queued read recreated the catalog during the gap between moving the temporary root and blocking storage. This caused an unexpected throw from the fixture. The earlier redacted failure did not identify its precise branch.

I reproduced this failure at `93598d6` for both ordinary and protected libraries. A temporary barrier on the store actor released the queued work during the first swap. The old checks reported directory recreation and the failed first block in both cases. Both controls passed with the swap serialized on that actor. I removed the probe before the ordinary suite.

`ee5c55f` · Only the disposable retention fixture changed. All ten combinations passed five repeated runs. The wider set passed 81 Swift checks plus four scenarios. Existing failed-write, retry, original position and bookmark assertions remain. Strict lint and staged whitespace passed.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderRetentionTests|ReaderClosingTests|WindowProgressTests|FileResumePublicationTests|ReaderWindowTests|ReaderBookmarkTests|WindowBookmarksTests|LibraryChangesTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in local-restart bookmarks private-lock reader-smoke
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
for pass in 1 2 3 4 5
do
    scripts/test-swift --skip-build --filter 'readerRetentionForgettingTheRequestedFileKeepsOnlyTheDisplayedEditRetry' || exit 1
done
```

## 30 December 2026 · R1/R3 deferred navigation

Three remaining findings from the review of `77096ca` reproduced 18 failed assertions in the isolated implementation checkout. Tests cover choices that occur during page mapping and compare the restored window with the preferred position for a fresh open.

| Integrated change | Regression before repair | Local Swift checks after integration |
| --- | --- | --- |
| `baea07b` · Let the later Original selection supersede a waiting Go. | 3 failed assertions | 98 passed |
| `05a385f` · Find follows the selection it was submitted after. Cancel or a newer selection retires the request. | 12 | 132 passed |
| `54c7c21` · Capture focus and input order at submission for Find, Contents, bookmarks and graphic detours. | 21 | 201 passed |
| `3047a22` · At the same passage, switching to inspect a graphic updates the mode preference without promoting the passage. | 4 | 96 passed |
| `90e0c88` · Register distinct pending inputs in submission order when Remember starts saving progress. | 2 | 154 passed |

Each step also passed the four scenarios below, strict lint and staged whitespace. The original 15 independent checks for these and the resume findings passed three consecutive runs on `90e0c88`. The combined run passed all 239 Swift tests. The 22 timing checks passed five consecutive runs. An independent recheck is underway. Physical input, assistive technology and cold desktop restoration are pending.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'OriginalNavigationTests|ReaderClosingTests|RelativePageTests|ReaderScrollTests|ReadingPresentationTests|ReadingWarningTests|OriginalReaderTests|WindowFindTests|WindowProtectionTests|ReaderWarningTests|WindowProgressTests|DocumentSearchTests|FindSceneTests|FieldEditorTests|ReaderCanvasTests|WindowAuthorizationTests|SourceSelectionTests|CoveredReaderTests|NavigationOrderTests|WindowContentsTests|DocumentContentsTests|WindowBookmarksTests|BookmarkVisitTests|PersonalBookmarkTests|ReaderBookmarkTests|BookmarkSceneTests|ReaderControlsTests|ReadingHistoryTests|WindowReadingTests|OpeningNavigationTests|WindowDestinationTests|ReaderRestorationTests|RememberedSwitchTests|RememberedInstallation|LibraryChangesTests|RelinkTests|RememberedReplacementTests|WindowRecoveryTests|DocumentLifetimeTests|ReaderWindowTests|readerRetentionRelinksOnlyThePendingRequestAndCanRecoverFromAWrongChoice|readerRetentionForgettingAFileCancelsAPeerReadDuringCoordination|readerRetentionKeepsTheFailedEditMadeWhileAnotherPDFWaitsForCoordination|readerRetentionNeverDiscardsAFailedPositionWriteOnAnotherOpen|readerRetentionForgettingTheRequestedFileKeepsOnlyTheDisplayedEditRetry|readerRetentionForgettingAPrivateRestoreSparesANewerSelection|readerRetentionForgettingAQueuedReopenPreservesANewerFileSelection'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in local-restart bookmarks private-lock reader-smoke
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
for pass in 1 2 3 4 5
do
    scripts/test-swift --skip-build --filter 'OriginalNavigationTests|NavigationOrderTests|WindowFindTests|delayedGoKeepsTheOriginalFocusAndYieldsToALaterPeerSelection|interruptedNextKeepsThePendingOriginalTurn|completedNextSupersedesThePendingOriginalTurn|readerClosingPreservesTheOrderOfTheAcceptedOriginalInput|rememberingDuringOriginalMapping' || exit 1
done
```

## 30 December 2026 · R4 incomplete and older passage records

- The second finding at `94434d5` concerned omitted text. The isolated regressions failed seven assertions with a page over the character or line limit or with unmappable lines. `907839a` withholds automatic passage and section suggestions if the search is incomplete. Mapped candidates remain explicit choices. All 91 selected tests passed here.
- The initial check used display warnings. Four controls then showed that a warning can describe a fully mapped page and a page with no usable positions can look empty. `31b0c2f` carries a transient indication of complete extraction, independent of the warning. No stored schema, limits, scoring or display messages changed. All 112 tests passed, including the automated corpus checks. A positive character count with no string takes the conservative path. PDFKit did not produce that combination in the fixtures. Manual scoring stays open.
- `91eff67` reopens authenticated catalogs with older saved passages and bookmarks in both protection scopes. Ten combinations include safe relocation, unknown heading roles, ambiguous clipping and withdrawal of quotations while retaining coordinates. Keeping the newer fields in the implementation agent’s comparison fixtures exposed six automatic moves and twelve bookmark assertion failures. The intended older payloads passed all 100 selected tests.
- Six scenarios, strict formatting and staged whitespace passed at each commit. Cross-window review and actual PDF comparisons remain separate checks.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PassageCoverageTests|PassageContextTests|PassageTests|RevisionMappingTests|BookmarkVisitTests|RevisionChoiceTests|PersonalBookmarkTests|RememberedReplacementTests|LocalReplacementTests|LocalBookmarkTests|RevisionActivationTests|SavedReplacementTests|WindowBookmarksTests|UpdateSceneTests|LinkUpdateTests|SavedReviewTests|SavedUpdateTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PassageCoverageTests|PassageContextTests|PassageTests|RevisionMappingTests|BookmarkVisitTests|RevisionChoiceTests|PersonalBookmarkTests|RememberedReplacementTests|LocalReplacementTests|LocalBookmarkTests|RevisionActivationTests|SavedReplacementTests|WindowBookmarksTests|UpdateSceneTests|LinkUpdateTests|SavedReviewTests|SavedUpdateTests|SourcePDFTests|ReadingPageTests|Corpus|DocumentProofTests|WordScoreTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LegacyPassageTests|PassageContextTests|PassageTests|RevisionMappingTests|SavedActivationTests|SavedUpdateTests|RevisionActivationTests|RevisionChoiceTests|BookmarkVisitTests|PersonalBookmarkTests|WindowBookmarksTests|ReadingHistoryTests|CatalogMigrationTests|CatalogDatabaseTests|StoredRecordTests|RevalidationTests|PolicyRevocationTests|LocalReplacementTests|RememberedReplacementTests|SavedReplacementTests|PassageCoverageTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in bookmarks local-restart linked-storage offline-version policy-restart private-lock
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## 30 December 2026 · R2 repeat requests after withdrawal

Independent review of `811811f` passed the nine earlier cases, cold recovery, journal replay, legacy and changed-response controls. A second request after withdrawal failed. With A still displayed as a peer accepted B, a restricted 200 returning A correctly withdrew its receipt. A peer then fetched identical A again and the first window could defer it as a different edition. The same occurred when rollback preceded a 304. I reproduced 16 assertions from the review patch on `91eff67` and twelve in the new regression.

`7a80981` · Only a window still displaying an already withdrawn revision in that store can confirm identity. Compare the fresh response in bounded chunks in the PDF processing context. Recheck both grants and the displayed source. Keep no new receipt or digest. A match can hide an offer, never change the publisher pointer, advance the previous verification date or authorize storage. A saved window without displayed bytes still needs explicit online recovery. Independent stores do not share live content.

All 27 focused checks passed with the independent probes. The nine repeat and recovery controls passed three additional runs. The wider run passed 453 tests and eleven scenarios. No private captures. Strict formatting and whitespace passed. A fresh independent check is pending.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'withdrawnOnlineEditionIsAnUpdateOnlyForTheOtherReader|repeatedWithdrawalRequiresALiveReadingInTheSameStore|onlineChangeRemembersOnlyPositiveMatchesAcrossDuplicateAndLegacyRecords|anInterruptedDisplayComparisonCannotIdentifyWithdrawnBytes'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PublisherCheckTests|SavedActivationTests|SavedUpdateTests|ValidatedViewTests|ReaderReconnectTests|SavedReviewTests|FirstLinkViewTests|ApprovedLinkTests|OnlineOpeningTests|RevisionActivationTests|ReaderRevisionTests|WindowLinkTests|PolicyRevocationTests|RevisionChoiceTests|LinkRemovalTests|OnlineCheckTests|RollbackTests|ReaderRecheckTests|ReaderRestorationTests|WindowRecoveryTests|SupersededLinkTests|ReaderLinkTests|LinkedOpenTests|NetworkOpenTests|FirstOpenTests|ReturningPublisherTests|WindowDestinationTests|WindowProtectionTests|LinkDraftTests|ValidatedActivationTests|RevalidationTests|PublisherWithdrawalTests|PublisherRefreshTests|NetworkRefreshTests|LinkedDestinationTests|LibraryChangesTests|LinkedListTests|ReaderWindowTests|WindowLinkStatusTests|SavedLinkSceneTests|LinkUpdateTests|SavedChangeSceneTests|ReaderMonitoringTests|WindowLinkSettingTests|ReaderRetentionTests|OpeningNavigationTests|WindowProgressTests|RevisionLeaseTests|DownloadRetentionTests|LinkSettingsTests|ReaderLibraryTests|ReaderBookmarkTests|WindowBookmarksTests|LibraryPreviewTests|RecentDocumentTests|WindowHistoryTests|LinkedStoreTests|PublisherIdentityTests|CatalogPressureTests|DownloadAdmissionTests|PublisherRouteTests|LinkEntrySceneTests|FirstRegistrationTests|OpeningStatusTests|LinkEntryTests|ReaderUpdateTests|RefreshReservationTests|CheckPublisherTests|DirectTransferChoiceTests|ReaderWithdrawnPublisherTests|CatalogUpgradeTests|OldCatalogTests|CatalogRecoveryTests|DownloadLimitTests|DownloadUsageTests|PublisherHistoryTests|VersionHistoryTests|CatalogDatabaseTests|PolicyJournalTests|PublisherRevalidationTests|PublisherOfferTests|WindowLinkExpiryTests|StoredBookmarkTests|UpdatePreferenceTests|LinkRemovalSceneTests|DownloadStorageTests|ReaderWithdrawalTests|LinkManagementSceneTests|SourcePDFTests|WindowAuthorizationTests|DocumentLifetimeTests|PolicyReservationTests|PrivateRemovalTests|ReopenTests|WindowSessionTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in policy-restart private-lock private-removal linked-refresh linked-storage linked-online offline-version cold-restart linked-schedule bookmarks local-restart
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

`dba1c7e` · Integrated `817cdb6` after [PR 60](https://github.com/holmgr/unbound/pull/60) merged. Verified all seven active documents changed only their repository URLs. The PR evidence matches main. The Markdown checker passed 526 links in 64 files and all four controls. No candidate CI result is implied.

## 30 December 2026 · R1/R3 Locate recovery and later input

A separate review of `90e0c88` passed the 15 earlier probes and the 156-test selection. Four new comparisons passed and four failures reproduced three times. Replaying the independent test files on the integration branch reproduced 22 scene and nine core assertions. Checks below include overlapping controls and the independent reproductions.

| Commit | Red before the change | Green after the change |
| --- | --- | --- |
| `2f536ea` | Cancel after rollback and fail the outgoing position save. Retrying could reinstate a cancelled destination over a peer's new access. 16 local and 14 independent assertions. | 43 tests. Both the window action and task cancellation leave the position retry available without the cancelled Locate. |
| `1e824b2` | A committed Locate followed by a failed save and successful retry left an obsolete Open Recent item. Four local and eight independent assertions. | 81 tests. Refresh the writer's menu for the expected generation. The original item remains invalid in focused and background windows. |
| `2e504b1` | A pending Find used the page turn that replaced its omitted selection after submission. Six local and six independent assertions. | 100 tests. Distinguish the turn that supplied the fallback from a center that only confirmed a valid range. |
| `e376cea` | Inspecting or leaving a graphic could overwrite a later style at the same passage. Six local and three independent assertions. | 131 tests. Use the original input for shared preferences and completion for the window. Both save orders keep the later size. The extra order stays in the pending edit. |

All four steps passed the four driver scenarios. The combined eight independent probes and the graphic test passed three consecutive runs. With temporary probes removed, 258 repository tests passed at `e376cea`, followed by three repeats of the four regression tests and the same scenarios. Strict Swift lint and staged whitespace passed. The new implementation has a separate review pending. These simulated windows do not settle live input or installation.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'OriginalNavigationTests|ReaderClosingTests|RelativePageTests|ReaderScrollTests|ReadingPresentationTests|ReadingWarningTests|OriginalReaderTests|WindowFindTests|WindowProtectionTests|ReaderWarningTests|WindowProgressTests|DocumentSearchTests|FindSceneTests|FieldEditorTests|ReaderCanvasTests|WindowAuthorizationTests|SourceSelectionTests|CoveredReaderTests|NavigationOrderTests|WindowContentsTests|DocumentContentsTests|WindowBookmarksTests|BookmarkVisitTests|PersonalBookmarkTests|ReaderBookmarkTests|BookmarkSceneTests|ReaderControlsTests|ReadingHistoryTests|WindowReadingTests|OpeningNavigationTests|WindowDestinationTests|ReaderRestorationTests|RememberedSwitchTests|RememberedInstallation|LibraryChangesTests|RelinkTests|RememberedReplacementTests|WindowRecoveryTests|DocumentLifetimeTests|ReaderWindowTests|readerRetentionRelinksOnlyThePendingRequestAndCanRecoverFromAWrongChoice|readerRetentionForgettingAFileCancelsAPeerReadDuringCoordination|readerRetentionKeepsTheFailedEditMadeWhileAnotherPDFWaitsForCoordination|readerRetentionNeverDiscardsAFailedPositionWriteOnAnotherOpen|readerRetentionForgettingTheRequestedFileKeepsOnlyTheDisplayedEditRetry|readerRetentionForgettingAPrivateRestoreSparesANewerSelection|readerRetentionForgettingAQueuedReopenPreservesANewerFileSelection|FileResumePublicationTests|FileResumeCancellationTests|SavedUpdateTests|SavedReplacementTests|WindowAuthorizationTests|RecentDocumentTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in local-restart bookmarks private-lock reader-smoke
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
for i in 1 2 3
do
    scripts/test-swift --skip-build --filter 'retryingALatePositionSaveDoesNotReplayACommittedRelink|cancelledLocateCannotReturnOnPositionRetry|findOnlyFollowsAnOmittedLineFallbackThatPrecedesIt|inspectingAGraphicAtTheSameAnchor' || exit 1
done
```

## 30 December 2026 · R2 requesting a different withdrawn edition

Independent review of `dba1c7e` passed five prior comparisons and 54 related tests. After withdrawing A while a peer had accepted B, requesting a fresh online view from B could return B. The remaining window on A then lost Check for Changes, Open Online and Later. The reverse sequence after rollback failed too. In ordinary and protected libraries, replaying the reviewer’s requests reproduced 16 failed assertions. The new store regression reproduced eight. A genuinely different C passed. Duplicate and legacy controls initially failed two assertions.

The first fix took Check for Changes away from readers who still had a reusable edition. Two existing rendering checks caught that regression. `8589164` keeps those checks unchanged. Store known matching revision IDs even when the response matches the default. Distinguish the window that can still check from one that has no reusable copy. Preserve the Library’s unchanged-default status, ignore old deferrals, and keep the new choice local to the reader.

51 focused checks including the review probes passed, followed by three repeats of four tests and eleven scenarios. Without the temporary probes, 38 scene, 174 rendering and 241 core tests passed, including the original Check for Changes controls. Strict lint and staged whitespace passed. Independent reassessment is pending.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PublisherCheckTests|SavedActivationTests|SavedUpdateTests|ValidatedViewTests|ReaderReconnectTests|SavedReviewTests|FirstLinkViewTests|ApprovedLinkTests|OnlineOpeningTests|RevisionActivationTests|ReaderRevisionTests|WindowLinkTests|PolicyRevocationTests|RevisionChoiceTests|LinkRemovalTests|OnlineCheckTests|RollbackTests|ReaderRecheckTests|ReaderRestorationTests|WindowRecoveryTests|SupersededLinkTests|ReaderLinkTests|LinkedOpenTests|NetworkOpenTests|FirstOpenTests|ReturningPublisherTests|WindowDestinationTests|WindowProtectionTests|LinkDraftTests|ValidatedActivationTests|RevalidationTests|PublisherWithdrawalTests|PublisherRefreshTests|NetworkRefreshTests|LinkedDestinationTests|LibraryChangesTests|LinkedListTests|ReaderWindowTests|WindowLinkStatusTests|SavedLinkSceneTests|LinkUpdateTests|SavedChangeSceneTests|ReaderMonitoringTests|WindowLinkSettingTests|ReaderRetentionTests|OpeningNavigationTests|WindowProgressTests|RevisionLeaseTests|DownloadRetentionTests|LinkSettingsTests|ReaderLibraryTests|ReaderBookmarkTests|WindowBookmarksTests|LibraryPreviewTests|RecentDocumentTests|WindowHistoryTests|LinkedStoreTests|PublisherIdentityTests|CatalogPressureTests|DownloadAdmissionTests|PublisherRouteTests|LinkEntrySceneTests|FirstRegistrationTests|OpeningStatusTests|LinkEntryTests|ReaderUpdateTests|RefreshReservationTests|CheckPublisherTests|DirectTransferChoiceTests|ReaderWithdrawnPublisherTests|CatalogUpgradeTests|OldCatalogTests|CatalogRecoveryTests|DownloadLimitTests|DownloadUsageTests|PublisherHistoryTests|VersionHistoryTests|CatalogDatabaseTests|PolicyJournalTests|PublisherRevalidationTests|PublisherOfferTests|WindowLinkExpiryTests|StoredBookmarkTests|UpdatePreferenceTests|LinkRemovalSceneTests|DownloadStorageTests|ReaderWithdrawalTests|LinkManagementSceneTests|SourcePDFTests|WindowAuthorizationTests|DocumentLifetimeTests|PolicyReservationTests|PrivateRemovalTests|ReopenTests|WindowSessionTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in policy-restart private-lock private-removal linked-refresh linked-storage linked-online offline-version cold-restart linked-schedule bookmarks local-restart
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## 30 December 2026 · R5 private panels and Library at idle expiry

The isolated Find, Contents and bookmark regressions failed 9, 16 and 10 assertions before repair. With alarm delivery withheld, the harness checks the active presentation at 299 seconds and again at exactly 300. The second sample must hide protected values before other work runs, while leaving the controller untouched. An ordinary window remains usable.

| Integration revision | Observable result | Local tests passed |
| --- | --- | --- |
| `81c2011` | Hide Find text, matches, progress and focus. A command still enforces the deadline. | 23 |
| `b5246d5` | Withhold headings, page input, count and loading status. | 17 |
| `5b11845` | Hide bookmark entries, choices and feedback while tracking unacknowledged edits. | 36 |
| `e512b19` | Hide saved rows, selection, counts and browsing choices without changing an authorized peer. | 37 |
| `95ad600` | Bind Manage and removal confirmation to the opening grant. | 38 |
| `09d57a1` | A Library retained after its reader disappeared could recover a former query on unlock. Clear it on revocation. | 39 |
| `3460b8d` | Observe counts even while hidden so a new load invalidates the view. | 118 |
| `bce9c3d` | A new integration assertion failed because the hidden removal no longer counted as pending. Track it until the command checks authorization and drains. | 97 |

The two isolated implementations supplied individual failing regressions and subsequent passing checks. Integration used matching patch IDs and checked lint and whitespace before every commit. Each panel step passed reader-smoke, private-lock and bookmarks. The first three Library steps passed private-lock, local-restart and linked-storage. The count step passed eight scenarios and the removal follow-up passed private-lock, private-removal and linked-storage. The checks overlap. Use the commands below for combined replay. No private captures. Reader content, retained values, publisher status, native mounting and independent authorization review remain separate.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PanelDeadlineTests|WindowFindTests|WindowContentsTests|WindowBookmarksTests|NavigationOrderTests|ReaderBookmarkTests|BookmarkVisitTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'privateLibrary|privateLinkedLibrary|LinkedListTests|LibraryChangesTests|WindowProtectionTests|WindowAuthorizationTests|RememberedLinkTests|LibraryPreviewTests|LibraryBrowsingTests|LibraryKeyboardTests|LibraryAvailabilityTests|LibraryWindowTests|LinkedLibrarySceneTests|LinkManagementSceneTests|LibraryStorageSceneTests|LinkRemovalTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'privateLibraryWithholds|privateLibraryCannotRevive|LinkedListTests|LibraryChangesTests|WindowProtectionTests|WindowAuthorizationTests|ReaderClosingTests|WindowProgressTests|LinkRemovalTests|ReaderWindowsTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in reader-smoke private-lock private-removal linked-storage linked-refresh linked-schedule offline-version local-restart bookmarks
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

### 2026-12-30 · R5 · Delayed idle alarm, viewport, publisher and Library rows

With the alarm held, reads at 299 seconds were authorized. At exactly 300 the original reviewer’s viewport and publisher probes still observed protected values. Reproduced five additional viewport assertions and four of the original checks, then nine publisher assertions including three from the reviewer. Two retained-row checks also failed on `351c239`, including after another unlock. All used temporary profiles and a controlled clock, with no protected captures.

- `6ef28bd` checks authorization on fresh reads of the snapshot, source name, slice, focus, page and pending expansion. Observation and progress tracking still use the backing values. 125 tests and five driver scenarios passed.
- `351c239` ties publisher activity, errors and settings feedback to the opening grant. Expired feedback cannot invite a retry or a second check. Pending writes remain visible to the drain. 176 tests, three repeats of the focused three and seven scenarios passed. This includes both original reviewer probes, pending and refused responses, interrupted operations and failed settings writes.
- `c8b70d3` checks the original grant and row lifetime on retained dates, update settings and pin state, preserving stable internal sorting. 165 tests and eight scenarios passed, then four focused checks including the saved row’s accessibility value. Three ordinary Library scene tests passed. Inspected 22 Light and Dark previews, including full-size narrow and regular Library windows. Page, availability, recovery actions and selection remained distinguishable. This checks presentation reads, not erasure of values already copied by an authorized caller or a live VoiceOver run.

Further native surface, recovery action, storage panel and independent checks remain open. No release decision changed.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'readingPresentationWithholdsTheViewportBeforeTheIdleAlarm|privatePresentationWithholdsContentAtIdleDeadline|ReadingPresentationTests|ProgressiveReadingTests|PanelDeadlineTests|WindowProtectionTests|WindowAuthorizationTests|WindowProgressTests|WindowFindTests|OriginalNavigationTests|NavigationOrderTests|ReaderClosingTests|ReaderScrollTests|PrivateReaderTests|PrivateWindowsTests|ReaderCanvasTests|ReaderRestorationTests|WindowReadingTests|CoveredReaderTests|PrivateOpeningTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'privatePresentationWithholdsContentAtIdleDeadline|privatePresentationWithholdsOwnPublisherStatusAtIdleDeadline|privatePublisherSettingHidesFeedbackWhileKeepingPendingWork|WindowLinkTests|WindowLinkSettingTests|WindowLinkStatusTests|WindowLinkExpiryTests|WindowProtectionTests|WindowAuthorizationTests|ReaderReconnectTests|ReaderMonitoringTests|ReaderRecheckTests|ReaderClosingTests|ReaderWithdrawnPublisherTests|PublisherCheckTests|PublisherWithdrawalTests|ReaderLinkTests|LinkManagementSceneTests|LinkRemovalTests|ReaderWindowTests|SupersededLinkTests|ScheduledPassTests|WindowRecoveryTests|ReaderLinkSettingsTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'privatePresentationWithholdsContentAtIdleDeadline|privatePresentationWithholdsOwnPublisherStatusAtIdleDeadline|privatePublisherSettingHidesFeedbackWhileKeepingPendingWork'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'privateLibrary|privateLinkedLibrary|LinkedListTests|LibraryChangesTests|WindowProtectionTests|WindowAuthorizationTests|RememberedLinkTests|LibraryPreviewTests|LibraryBrowsingTests|LibraryKeyboardTests|LibraryAvailabilityTests|LibraryWindowTests|LinkedLibrarySceneTests|LinkManagementSceneTests|LibraryStorageSceneTests|LinkRemovalTests|RememberedFileTests|ReaderRetentionTests|WindowRecoveryTests|LibrarySearchTests|RecentDocumentTests|LibraryManagementTests|LinkRemovalSceneTests|ReaderWindowTests|LibraryStorageTests|ReaderRecoveryTests|WindowLinkSettingTests|PrivatePresentationExpiryTests|ReaderWithdrawnPublisherTests|PublisherWithdrawalTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'privateSavedRowWithholdsItsAccessibilityDetailsAtExpiry|privateLibraryWithholdsRowsAndBrowsingBeforeTheIdleAlarm|privateLibraryWithholdsManagementBeforeTheIdleAlarm|privateLibraryCannotReviveBrowsingWhenItOutlivesTheReader'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in reader-smoke private-lock bookmarks local-restart linked-refresh private-removal linked-schedule linked-online linked-storage offline-version
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
scripts/ui preview library
```

## 30 December 2026 · R1/R3 registration and delayed input

The independent recheck at `e376cea` and `90e0c88` cleared 23 earlier probes and found seven additional cases. The new window and mode probes reproduced 25 and five assertions respectively at `c8b70d3`. This entry covers five findings. A cancelled Locate during a failed write and a position-only retry after a committed Locate remain separate. The independent design assessment recommended using the existing progress queue and recording consent before scheduling bookmark work.

- `f80e32c` preserves later preferences at the destination of a delayed jump. The new test failed in both save orders. 126 tests, three repeats and four scenarios passed.
- `c16a9c9` checks the viewport version both at submission and after destination extraction. The isolated Find work reproduced 12 reviewer assertions and 20 new ones. Integration passed 30 tests and four scenarios.
- `623d9e6` preserves the input ordering of a Reader switch while Original finishes a selection. The isolated change reproduced three reviewer assertions and ten new ones. Reissuing the mode at completion could replace a peer’s newer choice. Ordering it at submission also requires the navigation change above. 135 integrated tests and four scenarios passed. Nine original Find, mode, graphic and round-trip checks passed three times together.
- `d621231` captures the initial passage at consent. Six assertions failed across Reader and Original before the change. 116 tests, three repeats and four scenarios passed.
- `c73c36a` stages later inputs while the PDF remains temporary. The four selection, focus and style overlaps failed before staging. 140 tests, three repeats of seven and four scenarios passed, including a selection followed by Find before attachment.
- `9ea40cf` keeps the preferred passage, matching style and final viewport independently. Reproduced three failures in one burst and another after the preferred jump had saved. 181 tests, three repeats of four and six scenarios passed.
- `14d47d4` ties the protected interruption warning to the registration commit. The independent rejection probe at `f80e32c` lost the deliberate selection on retry. With staging, retry passed but two lock assertions detected a false warning for rolled-back registration. Held before commit, after commit before attachment and after attachment before progress. Confirmed no false registration or marker on rollback, one sealed notice after commit, explicit acknowledgment, no stale replay and separate fresh and restored passages. 155 tests, five repeats of five and four scenarios passed. Two combined runs of 17 including the four original registration checks passed after formatting.

All runs used temporary profiles, local PDFs and scripted authorization. No private captures. Counts overlap. The replay below combines the durable selections. Actual keyboard, native selection, hardware authentication and independent persistence review remain gates.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ModeSubmissionTests|NavigationOrderTests|ReaderClosingTests|WindowProgressTests|ReadingHistoryTests|WindowRestorationTests|WindowDestinationTests|SavedUpdateTests|SavedReplacementTests|WindowReadingTests|DelayedNavigationTests|WindowFindTests|OriginalNavigationTests|ReaderRestorationTests|WindowBookmarksTests|WindowContentsTests|ProgressiveReadingTests|ReaderRetentionTests|LocalReplacementTests|ReaderScrollTests|ReaderCanvasTests|FindViewportTests|ReaderModeTests|WindowAuthorizationTests|ReaderModeSwitchTests|ReaderInteractionTests|DocumentSearchTests|findPanelWithholdsSearchAndMatchesBeforeTheIdleAlarm|windowProgressTracksNavigationAndSearchButNeverPromotesBackgroundViewportChanges|aPendingGoSurvivesAnotherReaderScrollDuringExpansion|scrollingWhileFindHasFocusPreservesItsEditorAndHighlightDuringExpansion|choosingTheSamePageOrAnotherFindHitReplacesTheWarningReturn|intentionalNavigationAndLiveScrollingUseDifferentFocusBehavior'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'RegistrationProgressTests|ReaderClosingTests|FileResumeCancellationTests|ReaderRetentionTests|LocalFilesTests|LocalRestartTests|RememberedFileTests|WindowProtectionTests|WindowBookmarksTests|WindowProgressTests|NavigationOrderTests|PrivateReaderTests|WindowAuthorizationTests|ReaderWindowTests|ForgetLocalTests|ForgetWindowTests|ReaderRemovalTests|WindowDestinationTests|BookmarkRestartTests|RememberedSwitchTests|LibraryChangesTests|WindowRestorationTests|WindowReadingTests|ModeSubmissionTests|FindViewportTests|ReaderBookmarksTests|WindowSessionTests|WindowInterruptionTests|LocalRecoveryTests|FileResumePublicationTests|CatalogRecoveryTests|PrivateOpeningTests|BookmarkStorageTests|ReaderScrollTests|LinkedProgressTests|DocumentHistoryTests|WindowLinkTests|SavedRevisionTests|ReadingHistoryTests|WindowFindTests|ProgressiveReadingTests|StorageUpgradeTests|ReaderRestorationTests|RegistrationInterruptionTests|WindowRecoveryTests|InterruptedSavesTests|PrivateRemovalTests|SealedWarningTests|CatalogTests|CatalogDatabaseTests|InterruptedSaveTests|StorageRecoveryTests|LibraryRecoveryTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'rememberKeepsFocusedEditsSeparateFromTheFinalWindowPosition|rememberStartsAtConsentEvenWhenASelectionPrecedesItsWorker|findSubmittedBeforeProgressTracking|rememberingDuringOriginalMapping|rememberingKeepsTheFocus|windowProgressPreservesTheLastFocusedChoiceWhileCoalescingWindowChanges|RegistrationInterruptionTests|delayedJumpToThePreferredPassageHonorsNewerPeerPreferences'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in local-restart bookmarks private-lock private-removal linked-refresh reader-smoke
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## 30 December 2026 · R1 cancelling a rejected Locate and recovering Recent PDFs

- `7029459` checks cancellation before retaining a retry for an uncommitted file change. The synthetic catalog ran out of space before the last movement check. Nine assertions failed, including the saved grant switching to the cancelled location after recovery. Covered window cancellation, worker cancellation and the positive case with no cancellation. 115 tests, three repeats of four and four scenarios passed.
- `233148d` refreshes Recent PDFs once a pending position saves for the same opening and grant. Four assertions failed at `7029459` when Locate committed, the outgoing position failed and the user dismissed the warning before retrying only the position. Both immediate and background saves now publish the new row. The former row stays retired. No second Locate occurs. 233 tests, three repeats of four and four scenarios passed.

Repeated all 38 independent R1/R3 review probes together three times at `233148d`. All passed. These were temporary, test-only additions. The durable regression selections below overlap. Used isolated profiles, synthetic files and scripted authorization throughout. No private captures. Live picker delivery and real file access remain pending.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'FileResumeCancellationTests|FileResumePublicationTests|RememberedSwitchTests|ReaderClosingTests|WindowProgressTests|ReaderRetentionTests|LocalFilesTests|LocalReopenTests|ReaderWindowTests|WindowDestinationTests|ForgetLocalTests|ForgetWindowTests|LocalReplacementTests|RelinkTests|ReaderRemovalTests|WindowRecoveryTests|CatalogPressureTests|ReaderRecoveryTests|WindowAuthorizationTests|RegistrationInterruptionTests|LocalGrantTests|LibraryChangesTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'FileResumeCancellationTests|FileResumePublicationTests|RememberedSwitchTests|ReaderClosingTests|WindowProgressTests|ReaderRetentionTests|LocalFilesTests|LocalReopenTests|ReaderWindowTests|WindowDestinationTests|ForgetLocalTests|ForgetWindowTests|LocalReplacementTests|RelinkTests|ReaderRemovalTests|WindowRecoveryTests|CatalogPressureTests|ReaderRecoveryTests|WindowAuthorizationTests|RegistrationInterruptionTests|LocalGrantTests|LibraryChangesTests|LibraryWindowTests|LinkedListTests|LibraryBrowsingTests|LibraryChangesTests|ReaderRecentTests|RecentDocumentTests|ReaderReconnectTests|LibraryKeyboardTests|readerRecent|ReaderMonitoringTests|privateWindow|LibraryPreviewTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'cancelPreventsRetryWhenTheLocateWriteFailsBeforeCheckingForMovement|cancelledLocateCannotReturnOnPositionRetry|windowCancelPreventsAFreshGrantAfterResumeRollsBack|retryingALatePositionSaveDoesNotReplayACommittedRelink'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in local-restart bookmarks private-lock private-removal
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## 30 December 2026 · R2 re-admission and a second withdrawal

The independent recheck of `8589164` passed 28 controls. Its new ordinary and protected cases reproduced 18 failed assertions at `233148d`. A 304 could offer an identical PDF a second time. After a matching 200, recovery could forget a confirmed match and let the reader defer the same edition. An independent design review recommended preserving the known matches separately and comparing before conditional contact.

- `92e0856` preserves only supplemental opaque IDs through the existing policy journal. Keep the original denial authoritative. Twelve new assertions failed under catalog pressure. Also reproduced a missing supplemental ID and failures for malformed and oversized optional lists. The protected journal still requires authentication. Legacy decoding in both directions, invalid targets, retained duplicates, dates, pinning and cold recovery passed. 33 focused and 461 broader tests passed, with three repeats of four and 11 scenarios. Both recovery probes passed.
- `ad83738` rechecks every matching view as the writer records a denial. Four assertions failed after the last viewer closed or locked between comparison and write. A second authorized window remains sufficient. 77 tests, three repeats of four and 11 scenarios passed.
- `2f1bfc8` separates synchronous reservation from asynchronous preparation. The same 77 tests and 11 scenarios passed again. No transaction or directory lease spans PDF comparison.
- `e13e741` compares displayed withdrawn editions with the current permitted receipt before conditional contact. Waiting for PDF work after receiving a restrictive 304 would delay denial. Twenty-eight assertions failed before the change. The new cases cover different bytes, no-copy PDFs, expiry at exactly 300 seconds, a different store, replacement, close, lock, a second reader, unchanged positions, explicit Later, exact requests and recovery after rejected writes. All five initial tests passed. The full response control also confirms that it cannot inherit a conditional match. 475 tests, three repeats of eight and 11 scenarios passed.

Repeated the five original independent cases three times at `e13e741`. All passed after adapting the test-only inspection to read live revision IDs from the new comparison result. Synthetic fixtures, isolated catalogs and controlled local transport only. No protected captures or live publisher checks. Selections overlap. Independent integration review requested. See [decision 003](../decisions/003-offline-caching.md).

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'WithdrawalRecoveryTests|PolicyJournalTests|PublisherWithdrawalTests|PolicyRevocationTests|RevalidationTests|PublisherRefreshTests|CatalogRecoveryTests|OnlineCheckTests|DisplayMatchTests|WindowAuthorizationTests|RevisionLeaseTests|WindowProtectionTests|LibraryChangesTests|WindowLinkExpiryTests|OnlineOpeningTests|PublisherCheckTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PublisherCheckTests|SavedActivationTests|SavedUpdateTests|ValidatedViewTests|ReaderReconnectTests|SavedReviewTests|FirstLinkViewTests|ApprovedLinkTests|OnlineOpeningTests|RevisionActivationTests|ReaderRevisionTests|WindowLinkTests|PolicyRevocationTests|RevisionChoiceTests|LinkRemovalTests|OnlineCheckTests|RollbackTests|ReaderRecheckTests|ReaderRestorationTests|WindowRecoveryTests|SupersededLinkTests|ReaderLinkTests|LinkedOpenTests|NetworkOpenTests|FirstOpenTests|ReturningPublisherTests|WindowDestinationTests|WindowProtectionTests|LinkDraftTests|ValidatedActivationTests|RevalidationTests|PublisherWithdrawalTests|PublisherRefreshTests|NetworkRefreshTests|LinkedDestinationTests|LibraryChangesTests|LinkedListTests|ReaderWindowTests|WindowLinkStatusTests|SavedLinkSceneTests|LinkUpdateTests|SavedChangeSceneTests|ReaderMonitoringTests|WindowLinkSettingTests|ReaderRetentionTests|OpeningNavigationTests|WindowProgressTests|RevisionLeaseTests|DownloadRetentionTests|LinkSettingsTests|ReaderLibraryTests|ReaderBookmarkTests|WindowBookmarksTests|LibraryPreviewTests|RecentDocumentTests|WindowHistoryTests|LinkedStoreTests|PublisherIdentityTests|CatalogPressureTests|DownloadAdmissionTests|PublisherRouteTests|LinkEntrySceneTests|FirstRegistrationTests|OpeningStatusTests|LinkEntryTests|ReaderUpdateTests|RefreshReservationTests|CheckPublisherTests|DirectTransferChoiceTests|ReaderWithdrawnPublisherTests|CatalogUpgradeTests|OldCatalogTests|CatalogRecoveryTests|DownloadLimitTests|DownloadUsageTests|PublisherHistoryTests|VersionHistoryTests|CatalogDatabaseTests|PolicyJournalTests|PublisherRevalidationTests|PublisherOfferTests|WindowLinkExpiryTests|StoredBookmarkTests|UpdatePreferenceTests|LinkRemovalSceneTests|DownloadStorageTests|ReaderWithdrawalTests|LinkManagementSceneTests|SourcePDFTests|WindowAuthorizationTests|DocumentLifetimeTests|PolicyReservationTests|PrivateRemovalTests|ReopenTests|WindowSessionTests|WithdrawalRecoveryTests|RepublishedWithdrawalTests|ConditionalDisplayTests|DocumentPermissionTests|DisplayMatchTests|HTTPStreamTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'RepublishedWithdrawalTests|ConditionalDisplayTests|WithdrawalRecoveryTests|aNoCopyEditionCanMatchAWithdrawalWithoutExtractingText|DisplayMatchTests|anInterruptedDisplayComparisonCannotIdentifyWithdrawnBytes'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in policy-restart private-lock private-removal linked-refresh linked-storage linked-online offline-version cold-restart linked-schedule bookmarks local-restart
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## 30 December 2026 · R1/R3 private interruption and save order

Independent registration review at `14d47d4` found four defects after 103 repository tests passed. Reproduced its four controls and 20 failures at `119f7cf`. The parallel recheck at `233148d` added graphic and Find examples that reproduced five more assertions at `a77f168`. That recheck also found a stale Locate retry and a cancellation boundary. Both remain open at this checkpoint.

- `188b9d8` ignores capture from a progress queue cleared during the grant check. Fifteen assertions failed before the change. Explicit lock and expiry one nanosecond after the last live sample now leave a usable next opening before commit, between commit and attachment, and after attachment. 90 tests, three repeats of three and four scenarios passed.
- `5ab3b48` checks the grant when deciding whether to enqueue a sealed interruption warning. Expiry before alarm delivery lost two expected observations after commit. A rejected registration and registration with no subsequent edits stay clear. 91 tests, three repeats of four and four scenarios passed.
- `a77f168` coalesces explicit styles by exact passage until the writer knows the preferred position. Four assertions failed under a burst and a rejected write in ordinary and protected libraries. A flushed control passed. 170 tests, three repeats of four and eight scenarios passed.
- `8bdd69b` handles choices saved before a previously submitted jump becomes preferred. Five failures across all six save orders and a graphic jump showed why retaining only the current preferred style was insufficient. A cleanup control also caught activity in another PDF extending a choice. Limit eligibility to earlier submissions for this revision, using weak references. Keep only the mode, style and ordering at each relevant position. No additional quotes. Reject prior-process choices, prune after merging and discard at policy withdrawal. Covered withdrawal, repeated writes, legacy absent fields, separate store instances and unrelated navigation. 228 tests, three repeats of four and eight scenarios passed.

At `8bdd69b` the eight registration checks ran once and the 29 navigation and window probes ran three times. All passed. Two separate test processes also verified an unresolved choice was ignored across launch while retaining the window and shared positions and original PDF bytes. These probes were temporary additions. The durable selections below overlap. The independent design assessment recommended matching by exact position and merging before pruning. See [decision 001](../decisions/001-document-lifecycle.md). Integrated persistence review requested. Scripted authorization, withheld alarms, synthetic data and temporary profiles only. Native input, hardware and CI remain pending.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'RegistrationInterruptionTests|RegistrationProgressTests|WindowProtectionTests|WindowProgressTests|WindowAuthorizationTests|ReaderRetentionTests|ReaderClosingTests|WindowRecoveryTests|RecoveryNotificationTests|ReaderRecoveryTests|WindowSessionTests|PrivatePresentationExpiryTests|ReaderRemovalTests|LocalFilesTests|FileResumeCancellationTests|FileResumePublicationTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'RegistrationInterruptionTests|RegistrationProgressTests|WindowProtectionTests|WindowProgressTests|WindowAuthorizationTests|ReaderRetentionTests|ReaderClosingTests|WindowRecoveryTests|RecoveryNotificationTests|ReaderRecoveryTests|WindowSessionTests|PrivatePresentationExpiryTests|ReaderRemovalTests|LocalFilesTests|FileResumeCancellationTests|FileResumePublicationTests|ReadingHistoryTests|WindowRestorationTests|SavedUpdateTests|SavedReviewTests|WindowDestinationTests|NavigationOrderTests|FindViewportTests|ModeSubmissionTests|RegistrationOrderTests|WindowBookmarksTests|ReaderRevisionTests|ReaderWindowTests|ReadingPresentationTests|RememberedSwitchTests|LocalReplacementTests|LinkedDestinationTests|RevisionActivationTests|SavedActivationTests|DeferredPreferenceTests|WindowHistoryTests|LinkedStoreTests|LocalReopenTests|RelinkTests|LocalRestartTests|BookmarkRestartTests|PolicyRevocationTests|RevalidationTests|PublisherWithdrawalTests|LocalGrantTests|PersonalBookmarkTests|WindowLinkTests|PrivateRemovalTests|WithdrawalRecoveryTests|DownloadRetentionTests|CatalogUpgradeTests|OldCatalogTests|CatalogRecoveryTests|WindowFindTests|ReaderRestorationTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'DeferredPreferenceTests|delayedJumpToThePreferredPassageHonorsNewerPeerPreferences|coalescedStylesPreserveThePassageChosenByAnotherWindow'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in local-restart bookmarks private-lock private-removal linked-refresh reader-smoke offline-version linked-storage
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## 30 December 2026 · R2 withdrawal during a second check

The independent recheck at `e13e741` confirmed journal replay and conditional matches. It found three additional problems. I reproduced all three on the integration branch. A separate design review considered the order of the writer, receipt comparisons and recovery. The changes preserve policy authority and do not retain fingerprints of withdrawn material.

- `8afa565` moves the comparison of previously withdrawn views with known copies before contact. The regression produced 24 failed assertions on the earlier branch. In particular cancellation and lock had left both a prepared opening and a new offline open usable. The replacement probe stops at whichever occurs first, a comparison or the policy checkpoint. The lifetime is retired by authorization. Interruption there or after journaling denies reuse after recovery. Lock during preparation sends zero requests. Conditional and unconditional requests passed. Only when the writer finds no withdrawal target can an unknown full response wait on an optional comparison. 82 tests, three repeats of four and five driver scenarios passed.
- `4c00280` distinguishes content identity from permission at another address. 17 failed assertions covered equal receipts during catalog pressure and after repair, including detached-copy controls. 68 tests, five scenarios and two repeats of the three independent controls passed. The independent copy retained its verification date, storage, pin, reading position and lifetime. Different editions still support Later.
- `bd755de` describes the default revision on the Library row. Eight incorrect badges reproduced after validation of a republished PDF. Both ordinary and private readers kept the explicit online recovery path. 485 tests (38 scene, 180 rendering, 267 core), three repeats of six, and 11 driver scenarios passed. The independent listing, separate-permission and pre-contact probes passed three times (five tests each). The old timing probe requires a late comparison and is superseded by the new two-boundary regression.

Filtered local logs use `.build/M4/r2-{interruption,denial-boundaries,independent-permission,default-badge,replay-listing}*`. The independent checks additionally used the untracked `.build/M4/r2-e13e741-review.patch` with filter `r2OverlapBeforeRequest|r2Independent|r2Listing`. Recheck requested at `bd755de`. Scripted isolation and local transport only. Full candidate lanes, real offline relaunch, positive trusted HTTPS and participant checks remain pending.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'WithdrawalRecoveryTests|PolicyJournalTests|PublisherWithdrawalTests|PolicyRevocationTests|RevalidationTests|PublisherRefreshTests|CatalogRecoveryTests|OnlineCheckTests|DisplayMatchTests|WindowAuthorizationTests|RevisionLeaseTests|WindowProtectionTests|LibraryChangesTests|WindowLinkExpiryTests|OnlineOpeningTests|PublisherCheckTests|WithdrawalInterruptionTests|ConditionalDisplayTests|WithdrawalRecoveryTests|DisplayMatchTests|PolicyJournalTests|PublisherWithdrawalTests|DetachedRevisionTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'WithdrawalInterruptionTests|ConditionalDisplayTests|WithdrawalRecoveryTests|DisplayMatchTests|PolicyJournalTests|PublisherWithdrawalTests|DetachedRevisionTests|RepublishedWithdrawalTests|ReaderWithdrawalTests|PublisherRefreshTests|RevalidationTests|PolicyRevocationTests|LinkManagementSceneTests|OnlineOpeningTests|OnlineCheckTests|WindowLinkExpiryTests|LibraryPreviewTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PublisherCheckTests|SavedActivationTests|SavedUpdateTests|ValidatedViewTests|ReaderReconnectTests|SavedReviewTests|FirstLinkViewTests|ApprovedLinkTests|OnlineOpeningTests|RevisionActivationTests|ReaderRevisionTests|WindowLinkTests|PolicyRevocationTests|RevisionChoiceTests|LinkRemovalTests|OnlineCheckTests|RollbackTests|ReaderRecheckTests|ReaderRestorationTests|WindowRecoveryTests|SupersededLinkTests|ReaderLinkTests|LinkedOpenTests|NetworkOpenTests|FirstOpenTests|ReturningPublisherTests|WindowDestinationTests|WindowProtectionTests|LinkDraftTests|ValidatedActivationTests|RevalidationTests|PublisherWithdrawalTests|PublisherRefreshTests|NetworkRefreshTests|LinkedDestinationTests|LibraryChangesTests|LinkedListTests|ReaderWindowTests|WindowLinkStatusTests|SavedLinkSceneTests|LinkUpdateTests|SavedChangeSceneTests|ReaderMonitoringTests|WindowLinkSettingTests|ReaderRetentionTests|OpeningNavigationTests|WindowProgressTests|RevisionLeaseTests|DownloadRetentionTests|LinkSettingsTests|ReaderLibraryTests|ReaderBookmarkTests|WindowBookmarksTests|LibraryPreviewTests|RecentDocumentTests|WindowHistoryTests|LinkedStoreTests|PublisherIdentityTests|CatalogPressureTests|DownloadAdmissionTests|PublisherRouteTests|LinkEntrySceneTests|FirstRegistrationTests|OpeningStatusTests|LinkEntryTests|ReaderUpdateTests|RefreshReservationTests|CheckPublisherTests|DirectTransferChoiceTests|ReaderWithdrawnPublisherTests|CatalogUpgradeTests|OldCatalogTests|CatalogRecoveryTests|DownloadLimitTests|DownloadUsageTests|PublisherHistoryTests|VersionHistoryTests|CatalogDatabaseTests|PolicyJournalTests|PublisherRevalidationTests|PublisherOfferTests|WindowLinkExpiryTests|StoredBookmarkTests|UpdatePreferenceTests|LinkRemovalSceneTests|DownloadStorageTests|ReaderWithdrawalTests|LinkManagementSceneTests|SourcePDFTests|WindowAuthorizationTests|DocumentLifetimeTests|PolicyReservationTests|PrivateRemovalTests|ReopenTests|WindowSessionTests|WithdrawalRecoveryTests|RepublishedWithdrawalTests|ConditionalDisplayTests|DocumentPermissionTests|DisplayMatchTests|HTTPStreamTests|WithdrawalInterruptionTests|DetachedRevisionTests|RememberedLinkTests|WindowLinkExpiryTests|LibraryPreviewTests|LinkRemovalTests|ReaderReconnectTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in policy-restart private-lock private-removal linked-refresh linked-storage linked-online offline-version cold-restart linked-schedule bookmarks local-restart
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
for pass in 1 2 3
do
    scripts/test-swift --skip-build --filter 'aLibraryBadgeDescribesTheDefault|withdrawalAtAnotherAddress|withdrawnViewsCannotDelayDenial|withdrawingTheSameRepublishedPDF|withdrawingADifferentRepublishedPDF|independentMatchesRequire' || exit 1
done
```

## 30 December 2026 · R1 cancelling Locate and retrying an outgoing position

The independent recheck at `233148d` raised two further Locate cases. The earlier decision allowed an issued write to complete. The controls distinguished a pending writer that could still roll back from an actual commit. A fresh consent choice in a second window also has to survive retry in the first.

- `6c6c64e` invalidates the pending attempt on Cancel even when the passage is stationary. The first test draft used a module-internal menu property and did not compile. Reading the public row instead reproduced five failures. The old file, grant, listing and destination now survive cancellation before the final writer check. The committed control still installs the new file. 135 tests, three repeats of eight and five drivers passed.
- `e805913` identifies the grant before reading the selected file. Five failures reproduced a stale Try Again replacing a newer location after rollback and an interrupted position save. Recovery now saves the outgoing passage but refuses that superseded selection. With the original grant intact, Try Again finishes the requested Locate. The 30 focused and 178 broader tests, three repeats of 13 and five driver scenarios passed. All 45 disposable navigation and recovery checks passed, including the peer reading from the newer file. Results overlap.

Filtered logs under `.build/M4/r1-before-commit-cancel-*`, `.build/M4/r1-locate-generation-*` and `.build/M4/r1-stale-retry-review-1.log`. The latter used the untracked `.build/M4/r1r3-all-and-latest.patch` with filter `ReviewNavigationTests|ReviewResumeTests|ReviewResumeCancellationTests|ReviewRecoveryBoundaries|ReviewNavigationBoundaries|CheckpointFindTests|CheckpointModeTests|CheckpointWindowTests`. Controls used disposable profiles, a coordinated selection and storage barriers. Native sheet ordering, Finder and hardware authentication remain separate checks. Independent recheck pending on the integrated revision.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'FileResumeCancellationTests|FileResumePublicationTests|RelinkTests|LocalReplacementTests|ReadingHistoryTests|WindowProgressTests|LocalProgressTests|ReaderRestorationTests|ReaderMonitoringTests|WindowSessionTests|RememberedFileTests|ReaderReconnectTests|LocalReviewTests|WindowAuthorizationTests|RegistrationInterruptionTests|WindowRecoveryTests|ReaderRetentionTests|LocalBookmarkTests|WindowBookmarksTests|ReaderFileTests|ReaderOpeningTests|OriginalNavigationTests|WindowDestinationTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'FileResumeCancellationTests|FileResumePublicationTests|RelinkTests|SavedReplacementTests|ReaderRestorationTests|LocalReplacementTests|WindowProgressTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'FileResumeCancellationTests|FileResumePublicationTests|RelinkTests|LocalReplacementTests|ReadingHistoryTests|WindowProgressTests|LocalProgressTests|ReaderRestorationTests|ReaderMonitoringTests|WindowSessionTests|RememberedFileTests|ReaderReconnectTests|LocalReviewTests|WindowAuthorizationTests|RegistrationInterruptionTests|WindowRecoveryTests|ReaderRetentionTests|LocalBookmarkTests|WindowBookmarksTests|ReaderFileTests|ReaderOpeningTests|OriginalNavigationTests|WindowDestinationTests|SavedReplacementTests|SavedReviewTests|ReaderRevisionTests|SupersededLinkTests|WindowProtectionTests|FileReviewTests|ReaderOpenTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in local-restart bookmarks reader-smoke private-lock private-removal
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
for pass in 1 2 3
do
    scripts/test-swift --skip-build --filter 'FileResumeCancellationTests|FileResumePublicationTests|RelinkTests' || exit 1
done
```

## 30 December 2026 · R4 restoring earlier local bytes

At `ae21936` a saved window can explicitly locate its earlier edition while another reader keeps the newer default. An independent design review recommended preserving the existing document identity and its per-revision progress. Replacing the default bookmark would redirect new opens. A temporary document would lose the old window's bookmark and position continuity. The opening now carries a transient window and order check. It requires the exact digest and an unclaimed path, with no imported copy or second persistent grant.

The independent regression reproduced four failures on `e805913` for exact and conflicting copies. Additional prepared-opening controls reproduced ten issues across wrong windows and stale positions. 52 focused tests, 130 broader tests, three repeats of nine and five driver scenarios passed. The old window recovered its Original mode, palette, page, offset and bookmarks. The passive open preserved recency, the other window's history, listing and grant. Intentional moves still saved progress. A new open used the newer PDF. Wrong bytes, a selected file already remembered elsewhere, another window and an outdated opening were refused. Filtered results use `.build/M4/r4-{historical-relink,identity-boundary,window-identity}*`. Cross-process replay, the picker and its feedback, and independent integration review remain open.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'HistoricalRelinkTests|RelinkTests|SavedReplacementTests|RememberedFileTests|LocalReplacementTests|LocalReviewTests|SavedReviewTests|LocalProgressTests|LocalBookmarkTests|WindowDestinationTests|FileResumePublicationTests|FileResumeCancellationTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'HistoricalRelinkTests|RelinkTests|SavedReplacementTests|RememberedFileTests|LocalReplacementTests|LocalReviewTests|SavedReviewTests|LocalProgressTests|LocalBookmarkTests|WindowDestinationTests|FileResumePublicationTests|FileResumeCancellationTests|ReaderRestorationTests|SavedReviewTests|WindowAuthorizationTests|LocalFileTests|LocalRemovalTests|LocalRevisionTests|PrivateRemovalTests|ReaderRetentionTests|LocalWindowTests|ReadingHistoryTests|WindowBookmarksTests|WindowSessionTests|WindowProgressTests|LocalMonitorTests|RegistrationInterruptionTests|LocalActivationTests|ReaderMonitoringTests|LibraryPreviewTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in local-restart bookmarks reader-smoke private-lock private-removal
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
for pass in 1 2 3
do
    scripts/test-swift --skip-build --filter 'HistoricalRelinkTests|RelinkTests' || exit 1
done
```

## 30 December 2026 · R4 choosing the file and recovering it after restart

The independent window probes found eight failures in twelve cases on `6c6c64e`. Four Library controls passed. Restoring an existing window recovered its exact older copy after `ae21936`, but File → Open still used the older window's edition instead of the current Library edition. At `cc6a3ee` both explicit opening paths keep the current edition as the target even when correcting a wrong choice. The three paths passed in ordinary and private windows, including Reader and Original restoration. 141 broader checks, three repeats of 17 and five isolated scenarios passed. Wrong bytes and a path owned by another document left the outgoing focus and progress intact.

An independent extension to `local-restart` failed at step one on `918b718` three times with a changed-file refusal. The original four steps passed. At `92e20a7` the extended run passed three times. After the writer exited by SIGKILL, two more processes verified the older window's separate bookmark, progress, mode, appearance and exact bytes alongside the unchanged Library location, newer revision and position. Reader, bookmark and lock controls, the targeted restart contract and all 25 driver contracts passed. Logs use `.build/M4/r4-{reader-locate-red,window-locate-editions,local-restart}*`. This covers synthetic files and controlled authorization. Native sheet delivery, concurrent grant changes, signed relaunch and hardware authentication need separate evidence.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'HistoricalRelinkTests|RelinkTests|SavedReplacementTests|RememberedFileTests|LocalReplacementTests|LocalReviewTests|SavedReviewTests|LocalProgressTests|LocalBookmarkTests|WindowDestinationTests|FileResumePublicationTests|FileResumeCancellationTests|ReaderRestorationTests|SavedReviewTests|WindowAuthorizationTests|LocalFileTests|LocalRemovalTests|LocalRevisionTests|PrivateRemovalTests|ReaderRetentionTests|LocalWindowTests|ReadingHistoryTests|WindowBookmarksTests|WindowSessionTests|WindowProgressTests|LocalMonitorTests|RegistrationInterruptionTests|LocalActivationTests|ReaderMonitoringTests|LibraryPreviewTests|HistoricalLocateSceneTests|ReaderOpeningTests|ReaderMonitoringTests|WindowRecoveryTests|FileAccessTests|RememberedReadingTests|ReaderFileTests|ReaderWindowTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in local-restart bookmarks reader-smoke private-lock private-removal
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
for pass in 1 2 3
do
    scripts/test-swift --skip-build --filter 'historicalLocate|HistoricalRelinkTests|SavedReviewTests' || exit 1
    .build/debug/unbound-driver run local-restart --json || exit 1
done
python3 -B Tests/Driver/contract.py .build/debug/unbound-driver -k local_restart
python3 -B Tests/Driver/contract.py .build/debug/unbound-driver --complete
```

## 30 December 2026 · R2 first redirect without a stored receipt

The independent recheck of `bd755de` confirmed the earlier reservation, replay and Library fixes. It also exposed a false update when a publisher redirected to a new address with the same PDF under a more restrictive policy. The first and repeated requests could offer a duplicate and move a reader back to the beginning. On `ae21936` the integrated regression reported 30 issues and the original probes reported 34.

At `602a3d9` a response without a matching withdrawal target uses its verified size and digest to recognize a permitted copy. The comparison affects only the offer. The permitted copy keeps its policy, pin, reading position and verification date. An actual change still offers Later and acceptance. 156 broader checks, three rounds of ten, eleven isolated scenarios and 132 independent review checks replayed locally passed. These sets overlap. Tests cover both protection scopes with injected credentials and loopback transport. The local review patch is `.build/M4/r2-bd755de-review.patch`. Filtered logs use `.build/M4/r2-{receiptless-redirect-red,replay-redirect-red,redirects-combined,final-redirect-review}*`.

A fresh independent review cleared the redirect objection on `602a3d9`. Its 97 baseline and 179 expanded checks passed, with 22 focused checks repeated three times and nine repository checks after removal of temporary probes. This included journal recovery, preserving Check for Changes and reopening the controlled store. The additional replay and report are in `.build/M4/r2-602a3d9-review.{patch,md}`. Signed offline recovery and trusted TLS remain separate.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'RedirectedWithdrawalTests|WithdrawalInterruptionTests|ConditionalDisplayTests|WithdrawalRecoveryTests|DisplayMatchTests|PolicyJournalTests|PublisherWithdrawalTests|DetachedRevisionTests|RepublishedWithdrawalTests|ReaderWithdrawalTests|PublisherRefreshTests|RevalidationTests|PolicyRevocationTests|LinkManagementSceneTests|OnlineOpeningTests|OnlineCheckTests|WindowLinkExpiryTests|LibraryPreviewTests|ApprovedOpeningTests|OfflineVersionTests|OnlineOfferTests|WindowLinkTests|SavedReviewTests|SavedUpdateTests|SavedActivationTests|ReaderRevisionTests|OfflineRollbackTests|LinkedListTests|OnlineOpeningTests|RepeatedWithdrawalTests|LibraryPreviewTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in policy-restart private-lock private-removal linked-refresh linked-storage linked-online offline-version cold-restart linked-schedule bookmarks local-restart
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
for pass in 1 2 3
do
    scripts/test-swift --skip-build --filter 'RedirectedWithdrawalTests|RepublishedWithdrawalTests|WithdrawalRecoveryTests|ConditionalDisplayTests|WithdrawalInterruptionTests' || exit 1
done
```

## 30 December 2026 · R4 long headings and margin text

Independent review of `5f1d5ad` found 23 issues across four probes. Two differently named headings with the same ending could redirect a saved position and a bookmark to a different instruction. Suppressing a top line shared with an adjacent page's body could also hide a duplicate passage or section. Both affected automatic decisions. Further probes included quoted headings and clipped text, aligned page numbers, wrapped instructions and a small indented continuation.

- `65fa23c` compares the beginning of a preceding heading even when it loses its styling. `a3b86ce` asks when the available excerpts cannot cover a candidate. The two steps passed 167 and 171 integrated checks respectively.
- `383cc00` checks the adjacent line's actual position and size. `57396f8` considers suppressed lines when judging uniqueness. `daba759` and `28bcd75` keep possible wrapping intact at the margins, including mixed sizes. The four steps passed 134, 231, 232 and 232 checks respectively. These include the automated corpus. No reserved sample was opened for tuning.
- The nine isolated scenarios passed per step. The four original probes all passed together on `28bcd75`. Logs use `.build/M4/r4-{heading,header}-*`. Results overlap and concern synthetic reading and revision decisions. Human reading quality and accessibility remain separate.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LegacyPassageTests|PassageContextTests|PassageTests|PassageCoverageTests|RevisionMappingTests|SavedActivationTests|SavedUpdateTests|SavedReviewTests|RevisionActivationTests|RevisionChoiceTests|BookmarkVisitTests|PersonalBookmarkTests|WindowBookmarksTests|ReadingHistoryTests|CatalogMigrationTests|CatalogDatabaseTests|StoredRecordTests|RevalidationTests|PolicyRevocationTests|LocalReplacementTests|RememberedReplacementTests|SavedReplacementTests|LocalBookmarkTests|UpdateSceneTests|LinkUpdateTests|ReaderRevisionTests|ReaderBookmarkTests|BookmarkSceneTests|LibraryRevisionTests|LocalReviewTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PassageCoverageTests|PassageContextTests|PassageTests|LegacyPassageTests|SourcePDFTests|ReadingPageTests|RevisionMappingTests|BookmarkVisitTests|RevisionChoiceTests|PersonalBookmarkTests|RememberedReplacementTests|LocalReplacementTests|LocalBookmarkTests|RevisionActivationTests|SavedReplacementTests|WindowBookmarksTests|UpdateSceneTests|LinkUpdateTests|SavedReviewTests|SavedUpdateTests|SavedActivationTests|DocumentPermissionTests|Corpus|DocumentProofTests|WordScoreTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PassageCoverageTests|PassageContextTests|PassageTests|LegacyPassageTests|SourcePDFTests|ReadingPageTests|RevisionMappingTests|BookmarkVisitTests|RevisionChoiceTests|PersonalBookmarkTests|RememberedReplacementTests|LocalReplacementTests|LocalBookmarkTests|RevisionActivationTests|SavedReplacementTests|WindowBookmarksTests|UpdateSceneTests|LinkUpdateTests|SavedReviewTests|SavedUpdateTests|SavedActivationTests|DocumentPermissionTests|ReadingHistoryTests|WindowProgressTests|LocalProgressTests|PolicyRevocationTests|CatalogMigrationTests|StoredRecordTests|DocumentContentsTests|DocumentSearchTests|ReaderRevisionTests|ReaderBookmarkTests|ReaderLocalTests|RollbackTests|CatalogDatabaseTests|ValidatedActivationTests|SavedLinkSceneTests|BookmarkSceneTests|RevalidationTests|DocumentProofTests|Corpus|WordScoreTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in reader-smoke bookmarks local-restart linked-refresh linked-storage offline-version cold-restart policy-restart private-lock
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

### R4 · A changed quantity between the excerpts

Another independent review at `a3b86ce` found a surviving silent move. A shorter heading could win after a page insertion even when both passages remained. The prefix and suffix of “10 bar” and “100 bar” could also match at 255 and 256 characters. Cold acceptance and bookmark visits then selected the remaining instruction without asking. The two probes reproduced 12 issues on `8959712`. Additional tests compare current, uncounted and legacy encodings. The initial local fixture needed integer font sizes and smaller type to fit a 256-character heading. With that correction three boundary assertions still failed before the production change.

At `94bc370` the saved text context carries only a bounded count where the two excerpts can cover a saturated label. Comparing only the replacement’s length left the original overlap unknown. The change saves no extra text and needs no backfill. It can require another choice for an unchanged older record. A 256-character label with complete current evidence still resolves automatically. The coordinate-only form drops the whole context. The 48 focused checks and 309 broader checks passed, followed by three repeats of five, nine scenarios and both original review probes. Logs use `.build/M4/r4-{length-*,heading-length-original-review}.log`. Independent integration recheck remains pending.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LegacyPassageTests|PassageContextTests|PassageTests|PassageCoverageTests|RevisionMappingTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PassageCoverageTests|PassageContextTests|PassageTests|LegacyPassageTests|SourcePDFTests|ReadingPageTests|RevisionMappingTests|BookmarkVisitTests|RevisionChoiceTests|PersonalBookmarkTests|RememberedReplacementTests|LocalReplacementTests|LocalBookmarkTests|RevisionActivationTests|SavedReplacementTests|WindowBookmarksTests|UpdateSceneTests|LinkUpdateTests|SavedReviewTests|SavedUpdateTests|SavedActivationTests|DocumentPermissionTests|ReadingHistoryTests|WindowProgressTests|LocalProgressTests|PolicyRevocationTests|CatalogMigrationTests|StoredRecordTests|DocumentContentsTests|DocumentSearchTests|ReaderRevisionTests|ReaderBookmarkTests|ReaderLocalTests|RollbackTests|CatalogDatabaseTests|ValidatedActivationTests|SavedLinkSceneTests|BookmarkSceneTests|RevalidationTests|DocumentProofTests|Corpus|WordScoreTests|LibraryRevisionTests|LocalReviewTests|WithdrawalRecoveryTests|PolicyJournalTests|PublisherWithdrawalTests|ReaderWithdrawalTests|ReaderWithdrawnPublisherTests|RetentionTests|DetachedRevisionTests|DatabaseUpgradeTests|LinkRemovalTests|HistoricalLocateSceneTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in reader-smoke bookmarks local-restart linked-refresh linked-storage offline-version cold-restart policy-restart private-lock
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
for pass in 1 2 3
do
    scripts/test-swift --skip-build --filter 'introducingAPageCannotRedirectToAShorterHeading|coldUpdatesAndBookmarksRequireChoiceAfterLengthChange|coldUpdatesAndBookmarksRejectChangedHeadingPrefixes|aStoredHeadingAndItsSuffixNeedNotOverlap|aRestyledHeadingMustMatchItsBeginningAndEnding' || exit 1
done
```

## 30 December 2026 · R1/R4 concurrent Locate

An independent probe on `24e0a8b` and its integration replay on `c6a8720` found 48 failures. In both protection scopes a first or corrected Locate could adopt a peer's grant and replace its path, bookmark and access generation. This affected a missing file, a removed open PDF and a change found through either Library or File → Open. Opening a fresh recovery after the peer acted succeeded. Requiring the stale action to explain that access changed raised the negative total to 64.

At `40dc9f4` each recovery retains the grant it actually observed. Registration, replacement and Locate return the committed identity to the window. A separate lookup after the write could adopt a later grant. No additional bookmark, path or catalog field is saved. The stale route preserves the peer’s data and requires a fresh open. A new control remembers a file, moves it, accepts an update, moves it twice more and checks private lock. 72 initial checks, four focused checks, 201 broader checks, three rounds of 25 and eight driver scenarios passed. Filtered results use `.build/M4/r4-{concurrent-*,current-installed-grant,grant-integrated*}.log`. The real sheet, retained app callbacks, signed profiles and independent persistence recheck remain separate.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ConcurrentLocateTests|HistoricalLocateSceneTests|HistoricalRelinkTests|RelinkTests|SavedReviewTests|ReaderRetentionTests|LocalRevisionTests|FileResumePublicationTests|FileResumeCancellationTests|SavedReplacementTests|RememberedReplacementTests|WindowAuthorizationTests|RegistrationInterruptionTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ConcurrentLocateTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ConcurrentLocateTests|HistoricalLocateSceneTests|HistoricalRelinkTests|RelinkTests|SavedReviewTests|ReaderRetentionTests|LocalRevisionTests|FileResumePublicationTests|FileResumeCancellationTests|SavedReplacementTests|RememberedReplacementTests|WindowAuthorizationTests|RegistrationInterruptionTests|RememberedFileTests|LocalReplacementTests|LocalReviewTests|LocalProgressTests|LocalBookmarkTests|WindowDestinationTests|ReaderRestorationTests|LocalFileTests|LocalRemovalTests|PrivateRemovalTests|LocalWindowTests|ReadingHistoryTests|WindowBookmarksTests|WindowSessionTests|WindowProgressTests|LocalMonitorTests|LocalActivationTests|ReaderMonitoringTests|LibraryPreviewTests|ReaderOpeningTests|WindowRecoveryTests|FileAccessTests|RememberedReadingTests|ReaderFileTests|ReaderWindowTests|ReaderReconnectTests|LibraryFileTests|LibraryLifecycleTests|PrivateWindowsTests|ReaderProtectionTests|ReaderAuthorizationTests|RelinkPublicationTests|ReaderLibraryTests|LocalRetentionTests|DocumentLifecycleTests|WindowNavigationTests|WindowProtectionTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in local-restart bookmarks reader-smoke private-lock private-removal linked-refresh cold-restart offline-version
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
for pass in 1 2 3
do
    scripts/test-swift --skip-build --filter 'ConcurrentLocateTests|HistoricalLocateSceneTests|FileResumePublicationTests|FileResumeCancellationTests|RelinkTests' || exit 1
done
```

## 30 December 2026 · R4 passage choices while a page turns

The local regressions found 13 issues after navigation and four each for pending and immediate Original page turns. The linked controls reproduced 12 stale-choice, four immediate-view and five retry issues. The earlier prompt could act on the passage being left or report a publisher change after the reader alone moved.

- `cb27cd6`, `7c0f76a` and `69299c4` associate a local decision with the reviewed position and focus. The integrated steps passed 18, six and eight checks respectively, with seven scenarios each.
- `cb13161`, `4aaa2f2` and `fda138e` do the same for linked updates and rollback. Retry retires a stale answer but still reports a genuine newer publisher offer. The steps passed 78, 81 and 83 checks respectively, with nine scenarios each.
- At `fda138e`, 408 related checks, three rounds of 16 and twelve isolated scenarios passed. In offscreen ordinary Light and Dark windows I inspected the eight initial, four pending and fourteen final update previews. The new page replaced the old choices with Later and View Update. An immediate review offered the beginning for the newly visible unmatched passage. Original retained its PDF colors. The separate reader preview passed and I inspected the welcome, reading and two recovery layouts in both appearances. Real keyboard, VoiceOver and desktop timing remain open. No private captures. Logs use `.build/M4/r4-{local-*,link-*,choice-*}.log`.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LocalReviewTests|UpdateSceneTests|LocalReplacementTests|RememberedReplacementTests|SavedReplacementTests|SavedChangeSceneTests|LocalMonitorTests|LocalProgressTests|LocalBookmarkTests|LocalOpeningTests|ReaderRetentionTests|ReaderWindowTests|ReadingPresentationTests|ReadingWarningTests|ReaderRevisionTests|ReaderBookmarkTests|WindowProgressTests|WindowFindTests|PrivateReaderTests|WindowSessionTests|OpeningNavigationTests|PassageContextTests|PassageTests|RevisionMappingTests|RevisionActivationTests|RevisionChoiceTests|SavedActivationTests|RollbackTests|BookmarkVisitTests|PersonalBookmarkTests|WindowBookmarksTests|LibraryRevisionTests|SavedReviewTests|ReaderReconnectTests|LinkUpdateTests|SavedLinkSceneTests|PreviousVersionsTests|RelativePageTests|ReaderControlsTests|ViewportTests|OriginalReaderTests|ReaderWarningTests|ReaderClosingTests|ReaderRequestTests|ReaderRestorationTests|(Reader(Revision|Recheck|Reconnect|Request|Window|Closing|Restoration|Bookmark|Link)|SupersededLink|Saved(Review|Activation)|ReadingPresentation|Window(Find|Link|Session|Progress)|Revision(Activation|Choice|Mapping)|ValidatedView|Rollback|LinkedRefresh|LibraryRevision|OpeningNavigation|Passage(Context)?|PrivateReader|LocalReview|OriginalReader|Viewport|LinkUpdate|RelativePage)Tests|ConcurrentLocateTests|HistoricalLocateSceneTests|FileResumePublicationTests|FileResumeCancellationTests|SavedReviewTests|ReaderRevisionTests|SavedChangeSceneTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in local-restart bookmarks linked-refresh offline-version cold-restart reader-smoke private-lock policy-restart linked-online linked-storage linked-schedule private-removal
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
for pass in 1 2 3
do
    scripts/test-swift --skip-build --filter 'localReviewUsesTheVisibleOriginalPageForAnImmediateNewReview|localReviewDropsAnImmediateReviewAfterAnotherTurnOrCancellation|localReviewWithholdsChoicesUntilAnOriginalPageTurnSettles|ordinarySceneUpdateWithholdsOldMatchesWhileOriginalChangesPages|localReviewWithdrawsPassageChoicesWhenTheReaderNavigatesAwayAndBack|localReviewKeepsChoicesThroughRedrawButRechecksThePassageAfterScrolling|localReviewRechecksAQueuedMatchAfterANewSelectionAtTheSameAnchor|ordinarySceneUpdateKeepsTheViewportAndOffersExplicitChoicesInBothAppearances|readerRevision(RejectsAnOldMatch|KeepsAQuestion|ImmediateView|Retry)|readerPreviousVersionsWithholdTheOldQuestion' || exit 1
done
scripts/ui preview reader
run=$(uuidgen)
mkdir -p ".build/OrdinaryScene/$run"
UNBOUND_PREVIEW_RUN="$run" UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneUpdateWithholdsOldMatchesWhileOriginalChangesPages|ordinarySceneUpdateKeepsTheViewportAndOffersExplicitChoicesInBothAppearances'
```

## 30 December 2026 · R1/R4 location changes between read and review

The previous independent review ended before a verdict. It identified a second lookup after a read failed. Holding the coordinated read while a peer moved the saved file reproduced a change of location under the original window's question. That probe reported ten failures. Adding the equivalent direct selection between the two application commands raised the count to fourteen, and exercising its retry raised it to sixteen. Both ordinary and protected fixtures were affected.

At `f9ae725`, a direct selection carries the matched document and grant generation through review and retry. A Library open uses its existing generation at review too. A stale selection leaves the outgoing reading in place, reports the changed access and offers no action on the peer's file. A fresh explicit open can still proceed. Matching just the document or repeating the path lookup loses the identity seen when the reader first chose the file.

The focused 75 and broader 253 tests passed. All 13 timing cases passed on three more runs. Eight driver journeys passed. A fresh independent persistence review is pending. These checks cover application commands, with native sheet interaction still outstanding.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ConcurrentLocateTests|HistoricalLocateSceneTests|HistoricalRelinkTests|RelinkTests|SavedReviewTests|ReaderRetentionTests|LocalRevisionTests|FileResumePublicationTests|FileResumeCancellationTests|SavedReplacementTests|RememberedReplacementTests|WindowAuthorizationTests|RegistrationInterruptionTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ConcurrentLocateTests|HistoricalLocateSceneTests|HistoricalRelinkTests|RelinkTests|SavedReviewTests|ReaderRetentionTests|LocalRevisionTests|FileResumePublicationTests|FileResumeCancellationTests|SavedReplacementTests|RememberedReplacementTests|WindowAuthorizationTests|RegistrationInterruptionTests|RememberedFileTests|LocalReplacementTests|LocalReviewTests|LocalProgressTests|LocalBookmarkTests|WindowDestinationTests|ReaderRestorationTests|LocalFileTests|LocalRemovalTests|PrivateRemovalTests|LocalWindowTests|ReadingHistoryTests|WindowBookmarksTests|WindowSessionTests|WindowProgressTests|LocalMonitorTests|LocalActivationTests|ReaderMonitoringTests|LibraryPreviewTests|ReaderOpeningTests|WindowRecoveryTests|FileAccessTests|RememberedReadingTests|ReaderFileTests|ReaderWindowTests|ReaderReconnectTests|LibraryFileTests|LibraryLifecycleTests|PrivateWindowsTests|ReaderProtectionTests|ReaderAuthorizationTests|RelinkPublicationTests|ReaderLibraryTests|LocalRetentionTests|DocumentLifecycleTests|WindowNavigationTests|WindowProtectionTests|ReaderRequestTests|ReaderRevisionTests|ReaderOpeningTests|ReaderDefaultsTests|LocalFilesTests|SavedChangeSceneTests|ReaderReaderTests|WindowRecoveryTests|FileOpenTests|FileEventsTests|LibraryFileTests|LibrarySceneTests|LocalSelectionTests|LibraryKeyboardTests|UpdateSceneTests|LibraryRevisionTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'readerRetentionBindsAChangedSelectionBeforeLookingUpItsReview|readerRetentionDoesNotSwitchLocationsBetweenReadingAndReview|ConcurrentLocateTests|historicalLocate|readerRetentionForgettingDuringDirectReplacementReview|readerRetentionRetriesADirectSelection|readerRetentionForgettingAPrivateRestore|readerRetentionForgettingAFileCancels'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in local-restart bookmarks reader-smoke private-lock private-removal linked-refresh cold-restart offline-version
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

### Owner CI change

Integrated merged [PR #112](https://github.com/holmgr/unbound/pull/112) at `5a368c5` from `c888fc7`. GitHub reported one successful check on the owner's PR. Main protection readback required Standard suite from app 15368 with strict matching and enforcement for admins. This checkout keeps the candidate rehearsal links. The workflow, plan, agent instructions and issue 41 record match main. No settings were changed here. The link check passed for 537 links in 64 files and all 28 checks in `markdown`, `standard`, `nightly`, `window_tests` and `launch` passed. Full verification remains a separate release requirement. No hosted result for this candidate is implied.

```sh
python3 scripts/check-markdown.py
for check in markdown standard nightly window_tests launch
do
    python3 "Tests/Checks/$check.py" || exit 1
done
```

## 30 December 2026 · R4 repeated instructions under restyled labels

The independent recheck of `94bc370` passed 71 repository tests and three evidence controls. It also found two silent moves. Inserting a page before an older bookmark could send the reader to the general section instead of the individual quay. With newer records, swapping only the heading and paragraph styles could send the reader to the other quay without changing any words. I reproduced all 24 failed assertions from the four additional probes on `5a368c5`, including cold ordinary and protected update and bookmark cases.

- `d10cb15` keeps an earlier heading from supplying the start of an unknown predecessor. Both page orders failed first. The corrected window keeps both plausible destinations for an explicit choice. All 48 focused tests and nine driver scenarios passed. The two independent legacy probes passed twice.
- `d554a73` distinguishes a promoted paragraph from another label with the same ending. The four combinations of title and page order produced eight failures. A new withdrawal check failed at all 18 stored excerpts before the comparison was added. The 50 focused and 329 broader tests passed. Eight sensitive cases passed on three repeats, as did nine driver scenarios. All seven independent tests passed three times.
- `4c4e9b3` handles an edition that removes the original passage and leaves one matching quote with a different label before or after it. The first new test reported three failures. Including records without the comparison and the new stored-field checks produced 23. The 51 focused and 330 broader checks passed. Nine targeted cases passed on three repeats and all nine driver scenarios passed. The seven independent tests passed twice again.

Two labels can have equal lengths and identical excerpts. Guessing from typography or the old coordinates also fails after insertion or reordering. Store only an optional comparison of the full adjacent block where the saved excerpt reaches its limit, using the existing evidence for preceding headings. The existing per-page extraction bound applies. No additional PDF words are stored. A changed neighbor needs independent corroboration. An older clipped neighbor with no comparison cannot establish a match on its own. The withdrawal test checked the focused, per-window and bookmark records in ordinary and protected stores before and after no-store, no-cache and must-revalidate. The coordinates survived and the entire text context was removed. These are isolated synthetic checks. Independent re-review remains open.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PassageNeighborTests|PassageContextTests|LegacyPassageTests|PassageTests|PassageCoverageTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PassageNeighborTests|PassageCoverageTests|PassageContextTests|PassageTests|LegacyPassageTests|SourcePDFTests|ReadingPageTests|RevisionMappingTests|BookmarkVisitTests|RevisionChoiceTests|PersonalBookmarkTests|RememberedReplacementTests|LocalReplacementTests|LocalBookmarkTests|RevisionActivationTests|SavedReplacementTests|WindowBookmarksTests|UpdateSceneTests|LinkUpdateTests|SavedReviewTests|SavedUpdateTests|SavedActivationTests|DocumentPermissionTests|ReadingHistoryTests|WindowProgressTests|LocalProgressTests|PolicyRevocationTests|CatalogMigrationTests|StoredRecordTests|DocumentContentsTests|DocumentSearchTests|ReaderRevisionTests|ReaderBookmarkTests|ReaderLocalTests|RollbackTests|CatalogDatabaseTests|ValidatedActivationTests|SavedLinkSceneTests|BookmarkSceneTests|RevalidationTests|DocumentProofTests|Corpus|WordScoreTests|LibraryRevisionTests|LocalReviewTests|WithdrawalRecoveryTests|PolicyJournalTests|PublisherWithdrawalTests|ReaderWithdrawalTests|ReaderWithdrawnPublisherTests|RetentionTests|DetachedRevisionTests|DatabaseUpgradeTests|LinkRemovalTests|HistoricalLocateSceneTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PassageNeighborTests|anEarlierSectionIsNotALegacyParagraphPrefix|changingLabelStylesCannotMoveARepeatedObservation|withdrawalDropsLongParagraphEvidenceWithTheExcerpt|introducingAPageCannotRedirectToAShorterHeading|coldUpdatesAndBookmarksRequireChoiceAfterLengthChange|coldUpdatesAndBookmarksRejectChangedHeadingPrefixes|aStoredHeadingAndItsSuffixNeedNotOverlap|aRestyledHeadingMustMatchItsBeginningAndEnding'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in reader-smoke bookmarks local-restart linked-refresh linked-storage offline-version cold-restart policy-restart private-lock
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## 30 December 2026 · R1/R4 questions and cancellation after page mapping

The independent review at `5a368c5` ran 52 selected checks and another 70 controls. Its additional 15 synthetic tests produced the same 93 failed assertions on three attempts. I reproduced all 93 at `edf53a6`. The review run stopped before a final verdict. The counts separate 65 failures selecting a local row, 12 showing obsolete matches and 16 interrupting a worker after commit. Row selection is tracked separately. Nothing here clears the independent persistence gate.

- `5e0ee0d` rechecks the saved file and the previous reading order after mapping, immediately before returning a question. The transaction already checked both when an answer opened the PDF, but the question itself returned early. A peer moving the file now requires a fresh selection. Advancing its passage prompts a new review. Unchanged input still offers both matches. Six new assertions failed first. All 141 tests and eight scenarios passed, plus three runs of the three independent direct-open and Library mapping checks.
- `f963ff6` preserves a committed private reading when the opening task is cancelled during progress setup. The window had already cleared the previous surfaces. Preparing a private recovery marker then threw before progress, focus, reading and monitoring were installed. A fresh main-actor task completes only the interrupted binding, after checking the original request, installed opening and permit. No file write or choice is replayed. A precommit cancellation, close, lock or different authorization remains effective. Cancelling the worker reproduced ten new failures. The reviewer did not establish a native button path for this timing. Explicit Cancel after commit already worked.

All 85 focused checks and 308 broader checks passed. The ten independent non-row tests passed three times across the integrated fixes, including earlier-edition and ordinary controls. Eleven timing checks passed on three repeats and eight driver scenarios passed. Private checks used synthetic data without captures or hardware authentication.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ConcurrentLocateTests|HistoricalLocateSceneTests|HistoricalRelinkTests|RelinkTests|SavedReviewTests|ReaderRetentionTests|LocalRevisionTests|FileResumePublicationTests|FileResumeCancellationTests|SavedReplacementTests|RememberedReplacementTests|WindowAuthorizationTests|RegistrationInterruptionTests|LegacyPassageTests|ReaderRevisionTests|LocalReviewTests|RevisionActivationTests|ReadingHistoryTests|SavedActivationTests|SavedUpdateTests|SavedReplacementTests|BookmarkVisitTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'FileResumePublicationTests|FileResumeCancellationTests|RememberedSwitchTests|LocalReviewTests|SavedReviewTests|ReaderRetentionTests|LocalReplacementTests|RememberedReplacementTests|WindowAuthorizationTests|WindowProtectionTests|WindowProgressTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ConcurrentLocateTests|HistoricalLocateSceneTests|HistoricalRelinkTests|RelinkTests|SavedReviewTests|ReaderRetentionTests|LocalRevisionTests|FileResumePublicationTests|FileResumeCancellationTests|SavedReplacementTests|RememberedReplacementTests|WindowAuthorizationTests|RegistrationInterruptionTests|LegacyPassageTests|ReaderRevisionTests|LocalReviewTests|RevisionActivationTests|ReadingHistoryTests|SavedActivationTests|SavedUpdateTests|BookmarkVisitTests|RememberedSwitchTests|LocalReplacementTests|WindowProtectionTests|WindowProgressTests|LinkedListTests|ReaderMonitoringTests|ReaderOpeningTests|ReaderProtectionTests|ReaderWindowTests|ReadingPresentationTests|ReadingProgressTests|ReaderAuthorizationTests|SavedLinkSceneTests|ReaderReconnectTests|ReaderBookmarkTests|RememberedFileTests|ReaderRecoveryTests|WindowRecoveryTests|WindowNavigationTests|WindowDestinationTests|BookmarkSceneTests|PrivateWindowsTests|ReaderRegistrationTests|CommittedOpenTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'FileResumeCancellationTests|FileResumePublicationTests|readerRetentionRechecksTheSavedPassageBeforeOfferingMatches'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in local-restart bookmarks reader-smoke private-lock private-removal linked-refresh cold-restart offline-version
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## 30 December 2026 · R4 checklist steps, quantities and running labels

At `a994d31` all nine independent margin probes reproduced 16 failures. Aligned lines could remove a checklist step, turn a page number into a quantity, change an unrelated paragraph’s wrapping or make a repeated section look unique. A position, bookmark or revision choice could then silently land on the wrong instruction.

- `3e87420` retains explicitly numbered and bulleted steps. `2d72934` keeps an uncertain wrap separate, warns about the layout and counts the possible join as duplicate evidence only. `ac29da5` excludes candidate margins when estimating body size. The isolated worktree reproduced 21, 15 and four failures respectively before these changes.
- `09b7e96` checks recurring labels even when one becomes a block and another is hidden. I combined its single-hit check with the newer legacy and unconfirmed passage rules. `30d4ae5` checks the expected neighboring number at the same row and size, including a mirrored margin. The isolated worktree reproduced three initial label failures, an additional clipped-ending case and twelve number failures. Its standard suite at `76e270b` passed 843 Swift tests and 25 driver contracts.
- I also tested a duplicate with a visible first line on one page and the same line suppressed on the other. Four assertions failed across both page orders and two styles. `01894ce` retains both choices. With a cover before the first numbered page, six assertions failed for a number above or below the instruction. `852f72d` considers the next page only for unresolved numbers that could wrap. Misaligned numbers remain available for genuine continuations. Same-style margins without supporting evidence still depend on layout heuristics.

On this branch 77, 78, 79, 82, 83, 84 and 84 focused tests passed respectively, with nine driver scenarios after each step. The nine independent tests and two supplementary checks for number boundaries, cancellation and authorization expiry passed three times at each of `30d4ae5` and `852f72d`. At `852f72d` all 341 broader tests passed, including the automated corpus. Nineteen focused tests passed on three more runs, followed by the same nine drivers. These runs used the repository fixtures. They do not replace manual fidelity or Original comparisons. Independent integration review remains open.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'MarginRecoveryTests|PassageNeighborTests|PassageCoverageTests|PassageContextTests|PassageTests|LegacyPassageTests|SourcePDFTests|ReadingPageTests|ReadingBlockTests|ReadingLayoutTests|DocumentProofTests|DocumentSearchTests|DocumentContentsTests|RevisionMappingTests|BookmarkVisitTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PassageCoverageTests|PassageContextTests|PassageTests|LegacyPassageTests|SourcePDFTests|ReadingPageTests|MarginRecoveryTests|RevisionMappingTests|BookmarkVisitTests|RevisionChoiceTests|PersonalBookmarkTests|RememberedReplacementTests|LocalReplacementTests|LocalBookmarkTests|RevisionActivationTests|SavedReplacementTests|WindowBookmarksTests|UpdateSceneTests|LinkUpdateTests|SavedReviewTests|SavedUpdateTests|SavedActivationTests|DocumentPermissionTests|ReadingHistoryTests|WindowProgressTests|LocalProgressTests|PolicyRevocationTests|CatalogMigrationTests|StoredRecordTests|DocumentContentsTests|DocumentSearchTests|ReaderRevisionTests|ReaderBookmarkTests|ReaderLocalTests|RollbackTests|CatalogDatabaseTests|ValidatedActivationTests|SavedLinkSceneTests|BookmarkSceneTests|RevalidationTests|DocumentProofTests|Corpus|WordScoreTests|LibraryRevisionTests|LocalReviewTests|WithdrawalRecoveryTests|PolicyJournalTests|PublisherWithdrawalTests|ReaderWithdrawalTests|ReaderWithdrawnPublisherTests|RetentionTests|DetachedRevisionTests|DatabaseUpgradeTests|LinkRemovalTests|HistoricalLocateSceneTests|PassageNeighborTests|ReadingBlockTests|ReadingLayoutTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'MarginRecoveryTests|anEarlierSectionIsNotALegacyParagraphPrefix|changingLabelStylesCannotMoveARepeatedObservation|withdrawalDropsLongParagraphEvidenceWithTheExcerpt|introducingAPageCannotRedirectToAShorterHeading|coldUpdatesAndBookmarksRequireChoiceAfterLengthChange|coldUpdatesAndBookmarksRejectChangedHeadingPrefixes|aStoredHeadingAndItsSuffixNeedNotOverlap|aRestyledHeadingMustMatchItsBeginningAndEnding|PassageNeighborTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in reader-smoke bookmarks local-restart linked-refresh linked-storage offline-version cold-restart policy-restart private-lock
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## 30 December 2026 · R1/R4 selecting an edition while a peer commits

At `9a818f7` a Library, Continue Reading or ordinary Open Recent selection now carries the listed file generation before the first read, including while a failed outgoing save waits for retry. A lookup by document ID alone could adopt another window’s moved file or new edition and persist it as this window’s destination. Treating every click as a successful Locate would also refresh unrelated entries or offer Locate without a confirmed file. The request keeps the two states separate.

The isolated worker at `fae96ae` reproduced the 65 independent failures and 24 failures in two permanent tests covering eight selections. It verified the five original probes and six controls, ran the combined timing checks three times and passed 178 broader tests, eight driver journeys and its standard suite (855 Swift tests and 25 driver contracts).

The integrated patch matched the worker patch. All 205 focused tests and eight scenarios passed. The two new tests and all 15 independent checkpoint tests passed together on three runs. This resolves the three reproduced groups from the review of `5a368c5` at the application layer. The earlier review stopped before a verdict. Native menu and file-panel delivery, live authentication and independent release review remain separate.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LocalSelectionTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LocalSelectionTests|ConcurrentLocateTests|HistoricalLocateSceneTests|ReaderRetentionTests|ReaderRequestTests|ReaderRestorationTests|LocalReviewTests|LibraryChangesTests|LinkedListTests|OpeningNavigationTests|FileResumeCancellationTests|FileResumePublicationTests|RelinkTests|HistoricalRelinkTests|SavedReplacementTests|RememberedReplacementTests|RememberedFileTests|LocalReplacementTests|LocalMonitorTests|LocalProgressTests|LocalFileTests|LocalBookmarkTests|ReadingHistoryTests|WindowAuthorizationTests|WindowDestinationTests|WindowSessionTests|WindowProgressTests|WindowRecoveryTests|RegistrationInterruptionTests|readerSavedChange|openedFileIsMonitoredWhenPreparationIsInterrupted|RememberedSwitchTests|SavedReviewTests|WindowProtectionTests|ReaderLibraryTests|LibrarySceneTests|ReaderRecoveryTests|LibraryFileTests|ReaderMonitoringTests|RecentDocumentTests|ReaderRecentsTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in local-restart bookmarks reader-smoke private-lock private-removal linked-refresh cold-restart offline-version
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## 30 December 2026 · R4 matching older excerpts and changing only typography

The independent recheck of `edf53a6` passed the 51 passage and 86 related tests, 11 supplemental controls and three driver journeys. It found two silent moves, also present on `94bc370`. I reproduced all 40 failures across the three new tests on `27914b0`. These included a reopened synthetic store, ordinary and private windows, a linked update, a saved position and an older bookmark.

- `4c8c882` requires a matching paragraph alongside an older incomplete excerpt. A reused heading alone cannot identify the survivor after the original is removed. Four failures reproduced in the permanent regression before the fix. Both historical shapes and fresh records passed afterwards, including positive controls for a complete adjacent paragraph. All 85 focused tests, nine scenarios, the independent deletion probe twice and 11 supplemental controls twice passed.
- `143ef82` retains both alternatives when only the style of the same subheading changes. The permanent test exposed nine failures across short and long labels, with and without enclosing titles. The first adjustment broke two positive controls where different paragraphs had the same ending. Comparing the complete paragraph before assessing the role change preserved those distinctions. All 86 focused and 343 broader tests passed. All 21 selected checks and the three independent probes passed on three consecutive runs, as did 11 supplemental controls on two runs and nine driver scenarios on both focused and broader runs.

No new fields, additional stored text or fallback by page number. These checks cover extracted text and synthetic storage, including a round trip through a reopened store. The separate margin review and native presentation checks remain open.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'MarginRecoveryTests|PassageNeighborTests|PassageCoverageTests|PassageContextTests|PassageTests|LegacyPassageTests|SourcePDFTests|ReadingPageTests|ReadingBlockTests|ReadingLayoutTests|DocumentProofTests|DocumentSearchTests|DocumentContentsTests|RevisionMappingTests|BookmarkVisitTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PassageCoverageTests|PassageContextTests|PassageTests|LegacyPassageTests|SourcePDFTests|ReadingPageTests|MarginRecoveryTests|RevisionMappingTests|BookmarkVisitTests|RevisionChoiceTests|PersonalBookmarkTests|RememberedReplacementTests|LocalReplacementTests|LocalBookmarkTests|RevisionActivationTests|SavedReplacementTests|WindowBookmarksTests|UpdateSceneTests|LinkUpdateTests|SavedReviewTests|SavedUpdateTests|SavedActivationTests|DocumentPermissionTests|ReadingHistoryTests|WindowProgressTests|LocalProgressTests|PolicyRevocationTests|CatalogMigrationTests|StoredRecordTests|DocumentContentsTests|DocumentSearchTests|ReaderRevisionTests|ReaderBookmarkTests|ReaderLocalTests|RollbackTests|CatalogDatabaseTests|ValidatedActivationTests|SavedLinkSceneTests|BookmarkSceneTests|RevalidationTests|DocumentProofTests|Corpus|WordScoreTests|LibraryRevisionTests|LocalReviewTests|WithdrawalRecoveryTests|PolicyJournalTests|PublisherWithdrawalTests|ReaderWithdrawalTests|ReaderWithdrawnPublisherTests|RetentionTests|DetachedRevisionTests|DatabaseUpgradeTests|LinkRemovalTests|HistoricalLocateSceneTests|PassageNeighborTests|ReadingBlockTests|ReadingLayoutTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'MarginRecoveryTests|anEarlierSectionIsNotALegacyParagraphPrefix|changingLabelStylesCannotMoveARepeatedObservation|withdrawalDropsLongParagraphEvidenceWithTheExcerpt|introducingAPageCannotRedirectToAShorterHeading|coldUpdatesAndBookmarksRequireChoiceAfterLengthChange|coldUpdatesAndBookmarksRejectChangedHeadingPrefixes|aStoredHeadingAndItsSuffixNeedNotOverlap|aRestyledHeadingMustMatchItsBeginningAndEnding|PassageNeighborTests|aSharedLabelChangingStyleCannotPickAnotherCopy'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in reader-smoke bookmarks local-restart linked-refresh linked-storage offline-version cold-restart policy-restart private-lock
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## 30 December 2026 · R4 sections hidden by running headers

The independent integration review of `852f72d` passed 43 controls and exposed four remaining issues across ten new tests, with 28 diagnostic hits on each of three runs. I reproduced all 28 on `143ef82`. They concern the body-size estimate near margins, suppression of labels, printed page numbers and checklist markers. Only the label finding is addressed here.

- `86d5179` treats a suppressed leading line as possible section evidence up to the next visible heading. This also covers saving while the header was already hidden. Eight new assertions failed before the change. All 87 focused tests and nine scenarios passed. The two permanent regressions, four independent header probes and all prior controls passed together three times, 49 tests per run. These include the deferred linked update where a choice must precede changing the default, and a visible-heading control that should reopen automatically.
- I also tested changing the selected line itself between heading and body styles. Five assertions failed with all words and offsets unchanged. `06760f5` checks that line alongside the preceding label. All 89 focused tests and nine scenarios passed. The combined older, restyled and hidden label checks, including independent recovery and withdrawal probes, passed three times with 65 functions per run.

All verification used synthetic fixtures and isolated profiles. No stored evidence or catalog shape changed. The other three margin findings and the final candidate review are pending.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'aHeaderHiddenAtCaptureOrBeyondTheFirstLineCannotPickACopy|aVisibleHeadingEndsTheInfluenceOfAHiddenLabel|changingTheStyleOfTheSavedLineCannotSelectAnotherChapter'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'MarginRecoveryTests|PassageNeighborTests|PassageCoverageTests|PassageContextTests|PassageTests|LegacyPassageTests|SourcePDFTests|ReadingPageTests|ReadingBlockTests|ReadingLayoutTests|DocumentProofTests|DocumentSearchTests|DocumentContentsTests|RevisionMappingTests|BookmarkVisitTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in reader-smoke bookmarks local-restart linked-refresh linked-storage offline-version cold-restart policy-restart private-lock
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## 30 December 2026 · R5 recovery controls and saved publisher decisions

The original independent Try Again and committed Forget Link tests reproduced 29 failures together on `06760f5`. The control displayed for a local retry could start a later publisher request, including after reauthentication. A separate recovery bar outlived removal while the store was still finishing cleanup.

- `eb96ed9` binds each button to the displayed problem and grant. Even an identical subsequent error is a different decision. All 67 focused tests and five scenarios passed.
- `ce06f96` renews the actions on changes in a peer window. Keep the error explanation and allow a fresh request while rejecting an old callback. All 68 focused tests and the same scenarios passed.
- `602f47f` observes the download lifetime before the last removal check. Committed Forget Link and Remove Download in a shared store retire standalone notices and actions together. Different stores continue to use generation checks. All 69 focused tests and the five scenarios passed.

The three isolated commits were `5d300d2`, `14bca14` and `edf4f14`. All additions and deletions matched integration, including the first patch with different context. The worker reported 744 Swift tests, 24 driver contracts and 19 script checks in its standard run. On integration, I replayed both independent probes with the two button captures changed to the new view action, alongside the five permanent controls. All seven passed three times. All 160 broader tests passed. I inspected the eight ordinary previews in Light and Dark. Narrow and regular recovery messages left Open PDF, Try Again and Dismiss available without covering the text. No private captures. Passive deadline reads, native delivery and human review still require verification.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'retainedLocalRetryCannotAuthorizeReconnect|readerReconnectDoesNotReplayTryAgainAfterAnIdenticalFailure|standaloneRecoveryRenewsConsentWithoutLosingAPublisherFailure|committedRemovalWithdrawsStandaloneRecoveryBeforeCleanup|standaloneReconnectFollowsRestoredAccessWithoutChoosingForTheReader|ReaderReconnectTests|ReaderRecoveryRetentionTests|ReaderMonitoringTests|WindowRecoveryTests|LinkRemovalTests|ReaderRemovalTests|ReaderLinkTests|RecentDocumentTests|FileResumePublicationTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'retainedLocalRetryCannotAuthorizeReconnect|readerReconnectDoesNotReplayTryAgainAfterAnIdenticalFailure|standaloneRecoveryRenewsConsentWithoutLosingAPublisherFailure|committedRemovalWithdrawsStandaloneRecoveryBeforeCleanup|standaloneReconnectFollowsRestoredAccessWithoutChoosingForTheReader'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderReconnectTests|ReaderRecoveryRetentionTests|ReaderLinkTests|SavedLinkSceneTests|ReaderWindowTests|ReaderRecoveryTests|ReaderRemovalTests|WindowRecoveryTests|WindowProtectionTests|ReaderRevisionTests|ReaderRecheckTests|LinkRemovalTests|LibraryPreviewTests|WindowLinkTests|WindowLinkSettingTests|SavedActivationTests|ReaderMonitoringTests|LibraryRemovalTests|LinkRecoveryTests|ReaderWithdrawnPublisherTests|FileResumePublicationTests|retainedLocalRetryCannotAuthorizeReconnect|readerReconnectDoesNotReplayTryAgainAfterAnIdenticalFailure|standaloneRecoveryRenewsConsentWithoutLosingAPublisherFailure|committedRemovalWithdrawsStandaloneRecoveryBeforeCleanup|standaloneReconnectFollowsRestoredAccessWithoutChoosingForTheReader'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in linked-refresh linked-storage linked-online offline-version private-lock
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
scripts/ui preview reader
```

## 30 December 2026 · R5 native deadline and reopening checks

- `481b36d` enforces overdue idle deadlines before AppKit updates private windows. A redraw does not extend the grant. Covering one private window leaves a peer with a current grant usable. All 40 focused tests and both driver scenarios passed.
- `588b250` requires a live grant to mount or restore the private reader. This covers the gap between the deadline and alarm delivery while leaving the session untouched during a presentation read. All 42 focused tests and both scenarios passed.
- `5d297b7` checks the opening and grant before native layout, deferred sizing, focus, selection and navigation. Reopening the same revision cannot revive callbacks from an earlier opening. Denied surfaces release their content. All 134 broader tests, seven selected deadline tests and both scenarios passed.

The independent implementation used failing regressions before the fixes in `02a3e9b`, `ca0af7b` and `8ebbde1`. Its standard run passed 741 Swift tests and 24 contracts. The three integrated patches matched. All eight new ordinary previews matched `602f47f` byte for byte. I visually checked Light and Dark reading, narrow and regular recovery and Welcome. No private captures. The [ordinary native retry](issue-5.md#30-december-2026--m4-retry-after-native-reader-changes) failed while XCTest enabled automation. This leaves real input, accessibility, composited transitions and hardware authentication unverified. Release review remains open.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'privateWindowsEnforceIdle|privateReaderAppUpdate|privateReaderDoesNotRebuild|privateCanvas|WindowProtectionTests|WindowAuthorizationTests|PrivateWindowsTests|PrivateReaderTests|PrivateOpeningTests|ReaderCanvasTests|ReaderRestorationTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'privateWindowsEnforceIdle|privateReaderAppUpdate|privateReaderDoesNotRebuild|privateCanvas|privateCanvas|PrivateWindowsTests|PrivateReaderTests|PrivateOpeningTests|WindowProtectionTests|WindowAuthorizationTests|ReaderCanvasTests|ReaderScrollTests|OriginalReaderTests|ReaderWindowTests|ReaderClosingTests|ReaderControlsTests|ReaderFitTests|WindowReadingTests|ReadingPresentationTests|WindowProgressTests|ReaderKeyboardTests|ReaderRestorationTests|DocumentLifetimeTests|ReaderPreferencesTests|ReaderFocusTests|OriginalSelectionTests|ReaderSelectionTests|ReaderSceneTests|ReaderExpansionTests|ReaderModeTests|FindSceneTests|BookmarksSceneTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'privateWindowsEnforceIdle|privateReaderAppUpdate|privateReaderDoesNotRebuild|privateCanvas'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in private-lock reader-smoke
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
scripts/ui preview reader
```

## 30 December 2026 · R4 printed numbers, checklists and paragraph assembly

The remaining three findings from the independent margin review were reproduced in two isolated checkouts from `4c8c882`. The unmodified controls passed there. The number and checklist probes produced ten and two diagnostic hits respectively. The three body-size probes produced eight. The earlier label fixes account for the rest of the 28 on integration.

- `49da3fd` and `a0cc2b8` compare printed values after a cover and check the second row in from a running line. The isolated regressions recorded 32 failures on the cover sample and 30 on the completed running-line sample. In both cases the number could turn unrelated words into an instruction. Require matching inset and rendered height within one point. Only canonical positive decimal values up to five digits are compared, and only at a possible wrap. The two adjoining pages, two rows per edge and existing character bound limit the work. Other layouts, such as padded or Roman numbers, still need fidelity review.
- `db7c922` keeps repeated parenthesized and empty checkbox steps, including their original offsets. The permanent and independent probes recorded 12 combined failures before this change. The three patches matched `44c582c`, `96d3c29` and `4a702bd`. Each integrated step passed the focused selection and nine driver scenarios, with 90, 92 and 93 Swift tests respectively. The worker's final standard run passed 872 Swift tests and 25 contracts.
- `9adf1fd` preserves an unchanged wrap when moving a line into a margin would split the paragraph or turn it into two titles. Reinstating every margin in the median would bring back the small-footer failure. Instead one sort bounds the possible change. Uncertain runs are counted once as potential duplicates, without offering unmapped text. The permanent suite first reported 22 and then 27 issues as coverage grew. The isolated `d79f37f` also checked disjoint runs and a 1,999-line sample, then passed 873 standard Swift tests and 25 contracts. The matching integrated patch passed 98 focused tests and all nine scenarios.

At `9adf1fd` the combined selection of 80 checks passed three times with both independent test sets, including all ten new margin probes. The wider 355-test run passed (41 scene, 80 rendering and 234 core), including eight automatically scored corpus entries with zero errors over 4,271 reference words. Twelve entries in this run were manual. The 33 selected regressions passed three times, followed by another nine scenario passes. These results do not settle real-document fidelity, PDFKit performance or independent release acceptance.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'MarginRecoveryTests|PassageNeighborTests|PassageCoverageTests|PassageContextTests|PassageTests|LegacyPassageTests|SourcePDFTests|ReadingPageTests|ReadingBlockTests|ReadingLayoutTests|DocumentProofTests|DocumentSearchTests|DocumentContentsTests|RevisionMappingTests|BookmarkVisitTests|MarginParagraphTests|PrintedNumberTests|ChecklistMarginTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PassageCoverageTests|PassageContextTests|PassageTests|LegacyPassageTests|SourcePDFTests|ReadingPageTests|MarginRecoveryTests|RevisionMappingTests|BookmarkVisitTests|RevisionChoiceTests|PersonalBookmarkTests|RememberedReplacementTests|LocalReplacementTests|LocalBookmarkTests|RevisionActivationTests|SavedReplacementTests|WindowBookmarksTests|UpdateSceneTests|LinkUpdateTests|SavedReviewTests|SavedUpdateTests|SavedActivationTests|DocumentPermissionTests|ReadingHistoryTests|WindowProgressTests|LocalProgressTests|PolicyRevocationTests|CatalogMigrationTests|StoredRecordTests|DocumentContentsTests|DocumentSearchTests|ReaderRevisionTests|ReaderBookmarkTests|ReaderLocalTests|RollbackTests|CatalogDatabaseTests|ValidatedActivationTests|SavedLinkSceneTests|BookmarkSceneTests|RevalidationTests|DocumentProofTests|Corpus|WordScoreTests|LibraryRevisionTests|LocalReviewTests|WithdrawalRecoveryTests|PolicyJournalTests|PublisherWithdrawalTests|ReaderWithdrawalTests|ReaderWithdrawnPublisherTests|RetentionTests|DetachedRevisionTests|DatabaseUpgradeTests|LinkRemovalTests|HistoricalLocateSceneTests|PassageNeighborTests|ReadingBlockTests|ReadingLayoutTests|MarginParagraphTests|PrintedNumberTests|ChecklistMarginTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'MarginRecoveryTests|anEarlierSectionIsNotALegacyParagraphPrefix|changingLabelStylesCannotMoveARepeatedObservation|withdrawalDropsLongParagraphEvidenceWithTheExcerpt|introducingAPageCannotRedirectToAShorterHeading|coldUpdatesAndBookmarksRequireChoiceAfterLengthChange|coldUpdatesAndBookmarksRejectChangedHeadingPrefixes|aStoredHeadingAndItsSuffixNeedNotOverlap|aRestyledHeadingMustMatchItsBeginningAndEnding|PassageNeighborTests|aSharedLabelChangingStyleCannotPickAnotherCopy|MarginParagraphTests|PrintedNumberTests|ChecklistMarginTests|changingTheStyleOfTheSavedLineCannotSelectAnotherChapter'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in reader-smoke bookmarks local-restart linked-refresh linked-storage offline-version cold-restart policy-restart private-lock
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## 30 December 2026 · R1/R5 interrupted selection, scroll and page turns

The earlier independent registration review stopped without a verdict. Its accepted-input probe exposed stale focus on an empty window after reauthentication. The separate implementation reproduced six failures across mode changes and selection, two when scrolling to the edge of a prepared range and four more during Original position capture. The changes do not discard previously committed positions or treat passive redraw as new input.

- `cc6568b` checks the presentation after progress capture. A synchronous lock cannot republish focus or deliver an expired selection.
- `ed645f7` leaves expansion clear if the scroll lost access. Authorized scrolling still prepares the next page.
- `c62e8ff` confirms the submitting focus still exists after sampling input, before queuing a page turn or selection in Original.

The patches matched `d42ee2f`, `14de45a` and `981c2e1`. All 63, 64 and 68 focused tests passed on the respective integration steps, with three driver scenarios on each step. The four permanent functions plus all four independent probes passed together on three runs. These include bookmark warning and private Find controls. All used temporary synthetic profiles. This resolves the reproducible stale-focus finding. It does not substitute for an independent persistence verdict, real authentication or live input.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'originalMappingIsNotQueuedAfterAccessEndsAtTheFocusSample|scrollingToTheSliceEdgeOnlyRequestsMorePagesWhileAuthorized|expiryDuringSelectionOrModeChangeLeavesNoFocusAfterUnlock|losingAccessAtTheFocusSampleLeavesTheNextOpeningUsable'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'originalMappingIsNotQueuedAfterAccessEndsAtTheFocusSample|scrollingToTheSliceEdgeOnlyRequestsMorePagesWhileAuthorized|expiryDuringSelectionOrModeChangeLeavesNoFocusAfterUnlock|losingAccessAtTheFocusSampleLeavesTheNextOpeningUsable|interruptedRegistrationRetries|failedProgressAfterRemember|lockingDuringRemember|idleExpiryOnlyWarns|coalescedStylesPreserve|lockingAfterRegistration|readerRestore|displayedLocalFileStays|visiblePrivateStateClears|intentionalNavigationAndLiveScrolling|aPresentationRetains|cancelledAndOutdatedViewport|cancellingPreparationAfter|readingPresentationWithholds|ReadingWarningTests|windowProgress|focusedPreferencesPreserve|lateAppearanceSaves|privateLifecycle|returningToReaderKeeps|aDelayedReaderSwitch|goWaitingForAnOriginal|goSubmittedAfterAnAdjacent|findStartsAtTheAdjacent|findWaitingForOriginal|findOnlyFollowsAnOmitted|cancellingFindDuringAnAdjacent|delayedNavigationKeeps|inspectingAGraphicAtTheSame|findSubmittedBeforeProgress|delayedJumpToThePreferred|returningToTheStartingPassageDuringFind|findChecksForARoundTrip|findUsesTheViewport|findUsesTheCurrentAnchor|anEarlierFindCannot|turningAPageDuringFind|findSubmittedDuringAnOriginal|findUsesThePendingOriginal|findWaitingForAnOriginal|newFindInputAndLock|firstProgressiveFrame|progressionStopsOnReplacement|trailingEdgeFillsAreBounded'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in private-lock reader-smoke local-restart
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

### 2026-12-30 · R5 · Keep review and menu reads passive at expiry

The original alarm was deliberately withheld. At 299 seconds review still worked. At 300 the private window must stop presenting the review without synchronously locking during a view read. Ordinary windows, extended access, peer windows and actual commands serve as separate controls. These were synthetic, capture-free checks with isolated profiles and local transport.

- `4466ce8` and `48ede58` integrated `fcc075c` and `eda97cf`. The local question, recheck, update and monitoring state leaked six assertions. Linked Later activity, a write problem, a superseded notice and a Previous Versions read that could lock failed four. The fixes retained queued writes for shutdown. Integration passed 133 and 237 overlapping tests, each with eight driver scenarios.
- `05eb26a` corrected two more failures when time ran out between checking the Pin or Later activity and deciding whether to show Retry. Read both activities before the final presentation check. All 101 focused tests and five scenarios passed.
- `226c8c7` added a read-only presentation permit for preparing recovery actions. Crossing expiry during preparation used to synchronously lock. Pressing a button still validates the original authority. The regression and 139 related tests passed with five scenarios.
- `1b0b58a` uses passive availability for Add Bookmark and Show Bookmarks. Both reads could trigger the same lock. Edits still require authorization. All 103 tests and six scenarios passed. Inspected ten ordinary bookmark previews across both appearances, including consent, empty state, confirmation, saved rows and increased contrast.
- `74003d5` and `0aa790d` integrated `5ec41d5` and `7ed5631`. Bind the file monitor before publishing a warning so a new unlock cannot reveal an old unbound failure. Close an interrupted linked fixture even when initial setup throws. The warning failed once before repair. The two steps passed 38 and six tests respectively with eight scenarios each.

An initial separate broad parallel run failed ten checks, including nine linked checks at declaration and a first-slice wait. No request phase identified a cause. Keep the failure unclassified. Focused serial and parallel checks, 56 admission checks, 167 tests in both modes and the worker's standard run passed on its branch. Integration at `0aa790d` passed 171 overlapping checks, nine timing tests three times and all eight scenarios. The independent local passage and recheck probe passed twice. No timeouts or concurrency limits changed. Live authentication, native menu interaction and release approval remain open.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LocalReviewDeadlineTests|LocalReviewTests|LocalMonitorTests|LocalReplacementTests|RememberedReplacementTests|SavedReplacementTests|ReaderMonitoringTests|ReaderRetentionTests|LocalBookmarkTests|WindowProtectionTests|WindowAuthorizationTests|PanelDeadlineTests|ReaderRevisionTests|PrivatePresentationExpiryTests|UpdateSceneTests|OriginalNavigationTests|WindowProgressTests|LocalProgressTests|SavedReviewTests|ReaderRestorationTests|ConcurrentLocateTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LinkReviewDeadlineTests|LocalReviewDeadlineTests|LocalReviewTests|ReaderRevisionTests|SavedReviewTests|ReaderMonitoringTests|ReaderRetentionTests|ReaderRecoveryRetentionTests|ReaderReconnectTests|ReaderRecheckTests|ReaderLinkTests|PrivatePresentationExpiryTests|WindowProtectionTests|WindowAuthorizationTests|WindowLinkTests|WindowLinkStatusTests|WindowLinkSettingTests|WindowLinkExpiryTests|WindowRecoveryTests|DownloadRetentionTests|PublisherWithdrawalTests|ReaderWithdrawnPublisherTests|OriginalNavigationTests|RevisionActivationTests|RevisionChoiceTests|SavedActivationTests|SavedUpdateTests|ValidatedActivationTests|LinkUpdateTests|LinkStatusTests|UpdateSceneTests|SavedLinkSceneTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LocalReviewDeadlineTests|LocalReviewTests|LocalMonitorTests|LocalReplacementTests|RememberedReplacementTests|SavedReplacementTests|ReaderMonitoringTests|ReaderRetentionTests|LocalBookmarkTests|WindowProtectionTests|WindowAuthorizationTests|PanelDeadlineTests|ReaderRevisionTests|PrivatePresentationExpiryTests|UpdateSceneTests|OriginalNavigationTests|WindowProgressTests|LocalProgressTests|SavedReviewTests|ReaderRestorationTests|ConcurrentLocateTests|LinkReviewDeadlineTests|LocalFileTests|ReaderOpeningTests|WindowSessionTests|ReaderWindowTests|ReadingPresentationTests|RegistrationInterruptionTests|WindowRecoveryTests|ReaderLibraryTests|LibraryChangesTests|WindowLinkExpiryTests|ReaderReviewBoundaryTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderReviewBoundaryTests|LinkReviewDeadlineTests|PrivatePresentationExpiryTests|ReaderRecheckTests|WindowLinkExpiryTests|SavedReviewTests|ReaderReconnectTests|ReaderLinkTests|ReaderRevisionTests|WindowProtectionTests|WindowAuthorizationTests|CommittedRemovalRecoveryTests|WindowSessionTests|PrivateReaderTests|PrivateCanvasTests|WindowRecoveryTests|WindowBookmarksTests|WindowFindTests|WindowContentsTests|WindowLibraryTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderReviewBoundaryTests|ReaderBookmarkTests|WindowBookmarksTests|BookmarkSceneTests|RememberedSwitchTests|ForgetWindowTests|PersonalBookmarkTests|BookmarkVisitTests|LocalBookmarkTests|RegistrationInterruptionTests|WindowProtectionTests|WindowAuthorizationTests|PanelDeadlineTests|PrivatePresentationExpiryTests|ReaderRevisionTests|DocumentPermissionTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in reader-smoke private-lock local-restart linked-refresh linked-storage linked-online offline-version bookmarks private-removal
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
scripts/ui preview bookmarks
```

### 2026-12-30 · R5 · Forget PDF and download limits

- `488e357` and `5e56147` integrate `3b4e988` and `074da80` with reader-level coordination. The isolated checks found ten assertions across four removal stages and 21 across five storage stages at the withheld idle deadline. Three additional failures on an intermediate fix showed that the next unlock could revive a detached storage review. Bind the display and action to the original grant. A retained prompt returns the public default instead of the proposed limit after expiry. Only the original reviewed value can reach the command.
- Each worker patch passed its integration selection (51 and 53 tests and three scenarios). One new assertion per operation still failed. The window had been using the now-hidden spinner to decide whether there was work to drain. Count actual writes for closing and switching PDFs. The combined fixes passed 104 and 106 overlapping tests respectively, with five scenarios each. All three deadline functions passed three additional runs at `5e56147`. Both expired actions left the synthetic saved state intact.
- `164428e`, `8b01da3` and `8314bba` integrate `85af44c`, `aba891e` and `95de0e7`. The previous Cancel button dismissed another question twice. After isolating the sheet setter without changing behavior, three stale setters dismissed a new question and missed observation, six assertions in total. Observe and capture the review identifier on construction. Require the exact review at dismissal, including after unlocking and reviewing the same PDF again.
- The three steps passed 26, 26 and eight checks with two scenarios each. A combined 33 passed. The Library preview and ordinary removal preview each passed three checks. Inspected 22 Library and ten removal images across both appearances. Confirm, Cancel, retry, stale, unavailable and unsaved feedback stayed readable. Private checks were capture-free with disposable profiles. Real keyboard, sheet transitions and VoiceOver remain open. The separate private-library removal gate is under review.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PrivateOperationDeadlineTests|privateLibraryWithholds|libraryStorage|privatePressureAction|linkManagement|readerRemoval|readerReinspection|DownloadUsageTests|DownloadRetentionTests|DownloadLimitTests|ForgetLocalTests|ForgetWindowTests|ordinarySceneLibraryStorage|ordinarySceneDownloadPressure|ordinarySceneRemoval|privateLibraryStorage|privateLibraryManagesAnUnavailable|privateLinkManagement|CommittedRemovalRecoveryTests|WindowAuthorizationTests|WindowProtectionTests|ReaderRetentionTests|ReaderReviewBoundaryTests|ReaderOpeningTests|ReaderLibraryTests|LibraryChangesTests|WindowRecoveryTests|ReaderCloseTests|PrivatePresentationExpiryTests|ReaderWindowTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'privateForgetFile|ordinarySceneRemoval|ordinarySceneLibraryKeyboardCancelsForget|privateLibraryManagesAnUnavailableFifthFile|privateFileRemovalWithholdsReviewBeforeTheIdleAlarm|readerRemoval|forgetLocal|forgetWindow|privateForgetFile|ordinarySceneLibraryRestoresTheScrolledSelectionAndRecoversAfterForgettingIt|ordinarySceneForgettingFromAnotherWindowClearsTheRestorationTokenAndList|privateLibraryWithholdsManagementBeforeTheIdleAlarm|privateStorageWithholdsUsageBeforeTheIdleAlarm|scrollingDuringForget|nativeMovementDuringForget'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in private-lock linked-storage local-restart private-removal linked-refresh
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
scripts/ui preview library
UNBOUND_PREVIEW_RUN="$(uuidgen)" UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter ordinarySceneRemoval
```

### 2026-12-30 · R5 · Removal confirmation and Unlock

The independent review of `ca704b2` exposed a race before the private-library confirmation first mounted. A synthetic application update at the 300-second deadline locked the session, but the unanswered question displaced Unlock. The pre-mount case failed four assertions and the mounted control passed. No deletion occurred.

- `00bb5f9` retires the question when the owner window is covered. Waiting for the confirmation view to observe a change from unlocked missed initial presentation in the locked state. The new mounted and pre-mount test failed six checks before repair, including passive presentation and immediate ability to ask again. Both independent probes then passed three times. All 62 related checks, four timing checks three times and four scenarios passed.
- `280bb5e` binds the buttons to the visible step. A retained accessibility press of Confirm or Cancel could consume another question after dismissal or lock. All four combinations failed before repair. All 63 overlapping checks, five timing checks three times and four scenarios passed. A question requested directly from the locked gate still works. Existing two-window, in-flight and interrupted cleanup checks remain in the selection.

The offscreen scenes used disposable stores, an injected owner and no capture. They do not prove external accessibility behavior or a provisioned hardware challenge. The same review also identified private text and Original accessibility, retained publisher retries and an Open URL transition. Those are separate release findings.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PrivateReaderTests|PrivateGateTests|PrivateWindowsTests|WindowProtectionTests|WindowAuthorizationTests|PrivateRemovalTests|RemovalSceneTests|CommittedRemovalRecoveryTests|PrivateOperationDeadlineTests|PrivatePresentationExpiryTests|PrivateCanvasTests|PrivateOpeningTests|PrivateWindowTests|ReadingPresentationTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'privateRemovalRequestedJustBeforeLockYieldsToUnlock|privateWindowsCancelAnUnlockedQuestionOnLockAndReturnBothWindowsToSetupAfterRemoval|privateReaderDoesNotRebuildAnExpiredSceneWhenAConfirmationCloses|privateGateCanCancelRemovalWithoutUnlockingOrAuthenticating|privateRemovalRespondsOnlyToTheQuestionOnScreen'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in private-lock private-removal bookmarks local-restart
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

### 2026-12-30 · R5 · Covered and active publisher decisions

The independent review of `ca704b2` found a reconnect button that could discard an unsent address before the next view update. A previous retry could also replace the displayed PDF after a peer changed its reading position or settings. Replaying all eight probes and controls together on `280bb5e` failed eight scene assertions and 64 rendering assertions. All contacts here were through synthetic loopback publishers.

- `89b50c9` retires the action when Open URL or Library covers the problem. Keep the explanation for Cancel. Reject the prior button, a button captured behind the overlay and a direct retry while editing. Permit a fresh choice on return. The new tests failed 28 and two checks before repair. All 214 related tests and seven scenarios passed. All three original transition and control probes passed twice, including the offscreen accessibility press.
- `bdb4407` uses the reviewed document for both an active online copy and a revision requiring revalidation. Neither needs a restoration target. Renew the decision when a peer changes this document. Keep the same explanation and allow fresh consent. The two new tests failed 36 checks before repair. All five independent checks passed three times, including an unrelated document changed or removed on the same host. Seven related checks and seven driver scenarios also passed.

The first parallel comparison at `bdb4407` failed 93 assertions in the 102-test rendering selection. The 31 core tests passed. Other test processes were active. The filtered log includes no transport phase, so the cause remains unclassified. Preserve the failure alongside [the linked-PDF investigation](issue-31.md). The same 133 checks passed serially and then in a separate parallel comparison. See the local filtered logs under `.build/M4/r5-peer-*`. No retry was added to a test and no deadline changed. Live input and hosted checks are still pending.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderRetryConsentTests|ReaderReconnectTests|ReaderRecheckTests|ReaderRecoveryRetentionTests|ReaderReviewBoundaryTests|ReaderWindowTests|ReaderOpeningTests|LinkDraftTests|ReaderLinkTests|PrivatePresentationExpiryTests|ReaderRevisionTests|ReaderLinkRecoveryTests|WindowAuthorizationTests|CommittedRemovalRecoveryTests|LinkEntrySceneTests|LinkStatusTests|SaveRecoveryTests|SavedLinkSceneTests|SupersededLinkTests|SavedReviewTests|ReaderRestorationTests|WindowRecoveryTests|ReaderRetentionTests|LibraryChangesTests|ReaderBookmarkTests|UpdateSceneTests|LinkUpdateTests|PublisherWithdrawalTests|ReaderWithdrawnPublisherTests|RevisionActivationTests|ValidatedActivationTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderRetryConsentTests|standaloneRecoveryRenewsConsentWithoutLosingAPublisherFailure|readerReconnectDoesNotReplayTryAgainAfterAnIdenticalFailure|privatePresentationWithholdsOwnPublisherStatusAtIdleDeadline'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderRetryConsentTests|ReaderReconnectTests|ReaderRecheckTests|CommittedRemovalRecoveryTests|ReaderRevisionTests|ReaderLinkTests|SupersededLinkTests|ReaderReviewBoundaryTests|ReaderWithdrawnPublisherTests|RevisionChoiceTests|RevisionActivationTests|ValidatedActivationTests|LinkRemovalTests|WindowLinkExpiryTests|LibraryChangesTests|WindowAuthorizationTests|DocumentPermissionTests|WindowRecoveryTests|OnlineOpeningTests|OfflineVersionTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in linked-refresh linked-storage linked-online offline-version private-lock bookmarks local-restart
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
scripts/test-swift --skip-build --no-parallel --filter 'ReaderRetryConsentTests|ReaderReconnectTests|ReaderRecheckTests|CommittedRemovalRecoveryTests|ReaderRevisionTests|ReaderLinkTests|SupersededLinkTests|ReaderReviewBoundaryTests|ReaderWithdrawnPublisherTests|RevisionChoiceTests|RevisionActivationTests|ValidatedActivationTests|LinkRemovalTests|WindowLinkExpiryTests|LibraryChangesTests|WindowAuthorizationTests|DocumentPermissionTests|WindowRecoveryTests|OnlineOpeningTests|OfflineVersionTests'
```

### 2026-12-30 · R5 · Library rows and the address editor

- `734168d` hides the error and update choice in an expired Open URL draft. The isolated test failed twice before repair. Submission still uses the explicit preference. Integration passed 47 checks.
- `541995e` and `acca967` bind inspection identity and failure to the original grant. Six assertions exposed stale feedback before the alarm. Four more exposed delayed work replacing fresh results after unlock. The two integration selections passed four and 150 checks.
- `b637865` rejects a row from another window before cancelling a valid thumbnail request. The ordinary and protected check failed four assertions before repair. Identity alone also missed expiry. The isolated run found displaced status or artwork, without returning the other window's artwork. The 235 integration checks passed. These four patches matched `2fa789c`, `1f5dd9e`, `04d2bbe` and `39645e0` respectively. Each passed private-lock, linked-storage, linked-refresh and local-restart.
- `dcb98fd` moves the row check to Library membership. A shared file lifetime and matching name and revision still authorized the wrong window for Continue Reading, Library and Open Recent. Eleven checks failed before correction. The current row still works and private Open Recent stays unavailable. Link inspection identifiers already require a matching grant to survive a reload. All 117 checks, seven checks three more times and six scenarios passed.
- `c7bc3b9` masks the private Library token and draft instance while retaining the backing state for cleanup. Both overlays failed at 300 seconds with a delayed alarm. The new check passed with 112 others, 13 checks repeated three times and six scenarios. Both original independent overlay probes passed twice. Retained dismissal and submission did not affect new overlays after unlock.

These were isolated and capture-free for private profiles. Live panel interaction, VoiceOver and hardware authentication remain open. Selections overlap.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LinkDraftTests|privateAddressEntry|linkDraft|PublisherURLTests|ApprovedLinkTests|FirstLinkViewTests|ReaderLinkTests|LinkedOpenTests|PublisherIdentityTests|WindowProtectionTests|WindowAuthorizationTests|linkEntry|addressUsesOneEditableAccessibilityElementAndRestoresTheSharedEditor|emptyLinkPanel|LibraryDownloadDeadlineTests|libraryDownload|LinkedListTests|linkedList|LibraryChangesTests|RememberedLinkTests|RememberedFileTests|LibraryPreviewTests|LibraryBrowsingTests|LibraryKeyboardTests|LibraryAvailabilityTests|LibraryWindowTests|LinkedLibrarySceneTests|LinkManagementSceneTests|LibraryStorageSceneTests|LinkRemovalTests|RecentDocumentTests|ReaderRetentionTests|WindowRecoveryTests|PrivatePresentationExpiryTests|privateSavedRowWithholdsItsAccessibilityDetailsAtExpiry|LocalFileTests|LocalBookmarkTests|RememberedReplacementTests|RelinkTests|ForgetLocalTests|LocalReviewTests|RecentMenuTests|ReaderRestorationTests|LocalProgressTests|RememberedSwitchTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LibraryDownloadDeadlineTests|ReaderRestorationTests|RecentMenuTests|WindowRecoveryTests|LibraryChangesTests|RememberedSwitchTests|ReaderOpeningTests|RecentDocumentTests|PrivatePresentationExpiryTests|LibraryDownloadTests|LibraryAvailabilityTests|LocalFileTests|ReaderLocalTests|ReaderRetentionTests|LocalBookmarkTests|RememberedReplacementTests|RelinkTests|ForgetLocalTests|ReaderReconnectTests|LibraryManagementTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PrivateOperationDeadlineTests|ReaderRetryConsentTests|PrivatePresentationExpiryTests|ReaderReviewBoundaryTests|ReaderRecheckTests|ReaderBookmarkTests|WindowAuthorizationTests|WindowProtectionTests|ReaderOpeningTests|LinkDraftTests|LinkEntrySceneTests|PrivateReaderTests|PrivateGateTests|ReaderLinkTests|LibraryDownloadDeadlineTests|ReaderRestorationTests|WindowLibraryTests|LibraryChangesTests|ReaderRetentionTests|ReaderLinkRecoveryTests|WindowRecoveryTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in private-lock linked-storage linked-refresh local-restart reader-smoke bookmarks
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## 30 December 2026 · R5 mounted Reader and text input

The independent private reading review reproduced three late replies from a mounted Reader at the five-minute deadline before the alarm ran. The main accessibility value alone did not cover selected, plain or attributed text. `cc7b437` binds replies to the live opening and grant, checks again after layout and conversion, and uses the command path for actions. In the integration checkout 105 selected checks, all four drivers below and the original selection probe with nine controls passed. The ten review functions passed three times. Eight ordinary Reader previews showed the welcome screen, reading text and recovery controls in both appearances.

Three additional failures showed that looking up a selection or viewport, or resizing, could synchronously lock the session inside layout. `63444c4` reads only already-mounted flow with a live grant. The 117-check run, 14 repeated three times and the drivers passed. The measured line displacement was 0.25 pt or less.

A text-input client also receives attributed text, ranges and geometry outside accessibility. Six assertions failed. An intermediate fix returned the first source position on expiration during selection and lost selection under a cover during reflow in both scopes. `3678e0f` separates internal selection preservation from external replies and clears the original backing store on lock. The 120-check run, 14 repeated three times and the drivers passed. A disposable offscreen probe shifted expiration through 18 call paths with 140 synthetic invocations. It completed with no late text or position replies, stalls or uncleared stores after close. A rendering command could enforce the lock, while passive queries left the alarm pending.

The earlier experimental approach of changing the backing string or dropping storage during a TextKit operation stalled when layout held a nonempty range. That uncommitted experiment is excluded. AppKit's in-process storage remains coherent until cleanup. Guarding the UI cannot recall a copy already delivered to an authorized client. The tests use synthetic documents and controlled clocks. No private captures. Live accessibility and physical input remain pending.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'MountedPassageTests|NativeReaderTests|PrivateReaderTests|PrivateWindowsTests|ReaderCanvasTests|PrivateCanvasTests|WindowAuthorizationTests|WindowProtectionTests|ReadingPresentationTests|NativeSelectionTests|SelectionTests|ReaderBookmarkTests|TextSelectionTests|ReaderSceneTests|OriginalReaderTests|WindowFindTests|TextKitTests|ReaderReviewBoundaryTests|ReaderRetentionTests|ViewportTests|ReaderViewportTests|PassageLayoutTests|ReadingWindowTests|ReadingSliceTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'MountedPassageTests|ViewportTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'MountedPassageTests|NativeReaderTests|PrivateCanvasTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in reader-smoke private-lock bookmarks local-restart
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
scripts/ui preview reader
```

## 30 December 2026 · R5 Original, retained elements and Copy

- Reviewer reproduction on the implementation branch had six late PDF text replies. Clearing the PDFView alone left an earlier page element usable. Flattening the document to a string would lose navigation and selection. `4b64ac0` wraps private PDFKit elements for one opening and forwards reading and selection only while authorized. Ordinary PDFs keep the native hierarchy.
- Low zoom exposed a separate blank-margin traversal problem and six incorrect scroll target or parent assertions. `ec16751` binds those hits too. `04d3f5c` preserves typed navigation order after the scroll area failed its protocol check in all three transitions. Offscreen traversal had previously stopped a test process on an array cast. The regression checks conformance before the typed traversal. The three commits each passed 52 selected integration tests and four scenarios. The implementation checkout also passed 25 driver contracts.
- Three failures on reading the page index and delivering page or selection notifications led to `83760c7`. PDFKit observes the displayed opening without synchronously locking inside layout. 163 tests and four scenarios passed.
- A covered Original offered Copy in both scopes. `75b11ab` requires a visible, current selection through text preparation in both modes. The test stops before writing to the clipboard. 165 tests and ten checks repeated three times passed. At that commit all 17 independent review functions passed three times, including retained nodes, confirmation, and publisher retries. Inspected eight fresh ordinary previews across Light and Dark. Welcome, heading, body, and recovery actions remained legible. The earlier hidden toolbar artifact still needs a live window check. No private captures. Review of the integrated changes, physical scrolling, keyboard delivery and VoiceOver remain separate.

**Unresolved restart failure.** During Copy verification on `83760c7` with only rendering and rendering tests modified, reader-smoke and private-lock passed. The bookmarks scenario failed at step one, `recoverBookmarks`, with an assertion. The aggregate lacked the inner reason. The run stopped before local-restart. Twelve isolated bookmarks runs and two full sequences of the four scenarios passed unchanged. The driver uses Core and Fixtures without Rendering. This is the second first-step failure after the one recorded under R1/R3 ordering. Retain the failed result and investigate separately. No retries in the gate.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'MountedPassageTests|NativeReaderTests|PrivateReaderTests|PrivateWindowsTests|ReaderCanvasTests|PrivateCanvasTests|WindowAuthorizationTests|WindowProtectionTests|ReadingPresentationTests|NativeSelectionTests|SelectionTests|ReaderBookmarkTests|TextSelectionTests|ReaderSceneTests|OriginalReaderTests|WindowFindTests|TextKitTests|ReaderReviewBoundaryTests|ReaderRetentionTests|ViewportTests|ReaderViewportTests|NativeSelectionTests|PassageLayoutTests|ReadingWindowTests|ReadingSliceTests|ProtectedOriginalAccessibilityTests|OriginalCanvasTests|DocumentLifetimeTests|OriginalFocusTests|OriginalPageTests|ReaderRevisionTests|PrivateOperationDeadlineTests|ReadingWindowTests|ReadingSurfaceTests|LocalReviewTests|ReadingFocusTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'MountedPassageTests|ProtectedOriginalAccessibilityTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in reader-smoke private-lock bookmarks local-restart
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
scripts/ui preview reader
```

## 30 December 2026 · Lock during bookmark navigation and cancellation at commit

- An independent check of `cc7b437` reported 163 repository tests, 20 earlier controls and four scenarios passing. Its new focus callback test had ten failures here on `75b11ab`. Explicit lock or idle expiry while checking focus could install a failed panel after the old one had been cleared. The old passage remained hidden, but reopening bookmarks after unlock was blocked. The review stopped without a verdict. The additional stopped-process probe recovered the committed passage, with one notice after the warning drained and none if the process died before the warning reached disk. Keep that boundary and normal termination under review.
- Four permanent cases had nine failures before `75f24d8`. Recheck panel identity, phase and membership after the focus callback, including dismissal and removal. 93 checks and four scenarios passed. Six focused tests and four including the independent cases each passed three times.
- Fourteen separate bookmark recovery runs on the earlier `83760c7` base passed. Seven instrumented runs measured 73–118 ms for writer and 160–460 ms for inspector. Controlled wrong mode gave ready with no inner error. A synthetic directory collision gave empty and restartFailed. Both returned step 1 assertion and exit 1. Neither explains the earlier failure. Preserve state, error and elapsed time on recurrence. Three controls showed Foundation using a different root from the contract's TMPDIR. Their actual profiles were removed. The contract check needs correction.
- Independent local persistence review of `a5e4a8a` confirmed the three previous fixes. The new 16-test probe had 106 failures across nine functions in each of three runs and again here on `75f24d8`. Seven control functions passed. The review requested changes for stale answers, precommit Cancel, per-window preferences, grant changes during active review and retry of a failed initial destination lookup. The next two commits address Cancel.
- On both sides of the commit barrier, check the installed reading, durable default and fresh restoration in both scopes. A live or restored local choice ignored window Cancel before commit (24 failures). Cancelling a child task broke the original writer's cancellation check. `beddf0e` instead signals the original transaction and checks that signal at its last activation checkpoint. 20 tests and three scenarios passed. Four independent cancellation cases and the new repository test passed three times.
- The equivalent linked offline rollback had eight failures. `36a2cf5` uses the same signal, keeping a committed rollback visible even on late Cancel. 106 tests passed, with six focused checks three more times. The final formatting pass reran all six. Eight scenarios passed on both passes. These are controller calls, with no physical Cancel button or signed launch. The other four persistence findings and release decision remain open.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'WindowBookmarksTests|ReaderBookmarkTests|BookmarkVisitTests|PersonalBookmarkTests|ReaderRetentionTests|AppBookmarkTests|WindowAuthorizationTests|WindowProtectionTests|ReadingPresentationTests|RegistrationInterruptionTests|LocalBookmarkTests|PrivateOperationDeadlineTests|BookmarkSceneTests|BookmarkDeadlineTests|BookmarkSelectionTests|BookmarkEditTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'cancellingAFileChoiceRespectsTheCommit|committedReplacementRemainsVisibleAfterLateInput|RememberedReplacementTests|ActivationBoundaryTests|FileResumeCancellationTests|LocalSelectionTests|FileResumePublicationTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'cancellingAnOfflineRollbackRespectsTheCommit|ReaderRevisionTests|SupersededLinkTests|SavedReviewTests|ReaderMonitoringTests|ActivationBoundaryTests|RevisionActivationTests|ValidatedActivationTests|SavedActivationTests|DownloadRetentionTests|LocalAcceptanceTests|RememberedReplacementTests|OfflineVersionTests|ReaderReviewBoundaryTests|LocalReviewTests|WindowAuthorizationTests|SavedReplacementTests|FileResumeCancellationTests|FileResumePublicationTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'cancellingAnOfflineRollbackRespectsTheCommit|cancellingAFileChoiceRespectsTheCommit|ActivationBoundaryTests|rememberedReplacementHonorsCancellationAtTheTransactionBoundary|committedReplacementRemainsVisibleAfterLateInput'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in local-restart bookmarks private-lock reader-smoke linked-refresh linked-storage linked-online offline-version
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## 30 December 2026 · Decisions that outlive a file read

- `2334654` addresses the first local persistence objection. Six local cases had 36 failures during a coordinated read. Two linked cases failed eight checks, including the cold wait, while validating the newer copy. Reselecting the same character, navigating away and back, or changing modes twice invalidates the old answer even when anchor and mode compare equal. Check both the focus identities and accepted position sequence before committing a displayed revision. A cancelled turn or a redraw can retain a valid question. Ten focused and 172 adjacent checks passed, followed by three repeats of ten. Three independent tests including retry and unchanged/away controls and two permanent tests passed three times.
- `75170fa` addresses the third objection. Acknowledged mode or type edits disappeared from the display, window record and next restore in both scopes (12 failures). Count preferences separately from navigation so they survive reopening the same passage but cannot redirect a request for another passage or advance the shared reading order. 128 checks and three repeats of nine passed. The independent reopens, retries and controls plus the two permanent checks passed three times.
- `3cf0289` addresses the fourth objection. A different window relocating the registered file during mapping left a question on screen in both scopes. Two failures, with peer navigation controls passing. Recheck the stored grant before returning a question. The consenting window still owns its passage. 113 checks and three repeats of ten passed. Three independent read, retry and control checks plus the permanent check passed three times.
- All three integration passes also ran the eight scenarios below. Each used synthetic temporary profiles. The first cold destination failure remains open. A separate independent review on `408b4fb` found a possible quit before Remember's receipt confirms. Eleven existing checks passed but none paused at that boundary. Investigate before clearing persistence.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'cancellingAnOfflineRollbackRespectsTheCommit|ReaderRevisionTests|SupersededLinkTests|SavedReviewTests|ReaderMonitoringTests|ActivationBoundaryTests|RevisionActivationTests|ValidatedActivationTests|SavedActivationTests|DownloadRetentionTests|LocalAcceptanceTests|RememberedReplacementTests|OfflineVersionTests|ReaderReviewBoundaryTests|LocalReviewTests|WindowAuthorizationTests|SavedReplacementTests|FileResumeCancellationTests|FileResumePublicationTests|LocalReplacementTests|OpenTicketTests|ReaderNavigationTests|WindowSessionTests|OpeningNavigationTests|WindowProgressTests|LocalSelectionTests|ReaderRetentionTests|LocalMonitorTests|ReadingPresentationTests|WindowProtectionTests|ReaderRestorationTests|LocalProgressTests|FileResumeTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LocalAcceptanceTests|OpeningNavigationTests|WindowProgressTests|LocalProgressTests|WindowSessionTests|WindowFindTests|ReadingHistoryTests|WindowDestinationTests|ReadingPresentationTests|OriginalReaderTests|WindowAuthorizationTests|LocalReviewTests|WindowProtectionTests|ReaderRestorationTests|WindowRecoveryTests|FileResumeCancellationTests|FileResumePublicationTests|ReaderRetentionTests|LocalSelectionTests|RememberedFileTests|RememberedReplacementTests|LinkProgressTests|ReopenTests|ReaderPreferencesTests|ReaderWindowTests|ReadingStyleTests|ReaderPreferencesSceneTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LocalAcceptanceTests|LocalReplacementTests|LocalReviewTests|SavedReplacementTests|SavedReviewTests|ReaderRetentionTests|LocalProgressTests|LocalSelectionTests|RememberedReplacementTests|LocalMonitorTests|WindowAuthorizationTests|ReaderMonitoringTests|WindowSessionTests|RememberedFileTests|ReaderRestorationTests|HistoricalRelinkTests|ReaderWindowTests|ReadingHistoryTests|WindowProtectionTests|RegistrationInterruptionTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in local-restart bookmarks private-lock reader-smoke linked-refresh linked-storage linked-online offline-version
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## 30 December 2026 · Normal termination and unresolved window restoration

- The protected-storage reviewer identified an interval after SQLite commits and before registration confirmation. Lock could detach the reader while a warning was present only on its receipt. Quit then saw no pending work. The previous 11 tests all passed. A new scene test stops on either side of commit, locks or closes the window and checks termination before yielding. The first run failed 18 assertions including the missed storage failure.
- `8bba854` arms the receipt before the final grant check. When a staged edit is interrupted, the store counts its sealed warning immediately. The same serial store checks the final receipt after the transaction exits. It drops a rollback and keeps a failed append for retry. A lock never waits on disk. A successful registration without subsequent edits owes no warning. Keep no PDF, key or edit on the receipt. Waiting on the original reader would miss a closed window. An unconditional marker could falsely report rollback.
- 14 focused checks passed, followed by 155 adjacent checks, three more passes of 14 and four scenarios on both runs. The ten new combinations include staged navigation, style alone, failure and retry, untouched and rollback. Fresh authorization and store reconstruction verified the original passage, the exact marker count and no second notice after acknowledgement. These checks exercise the termination coordinator. Forced stop before an unacknowledged warning reaches disk can still restore the last saved position without a notice. A real signed quit or storage dialog remains unverified.
- `65f59f1` addresses the fifth local persistence finding. Two failures when storage was unavailable at the first lookup. Tie retry to the still-empty window, original grant and exact error presentation. Retry reads that window’s destination again, even when the shared default points to another page. Another selection or lock retires the retry. 163 checks, three repeats of eight and eight scenarios passed. The two independent persistence suites (16 and 15 functions) ran together with nine permanent checks. All 40 passed three times. No native panel, human interaction or signed install is claimed.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'readerClosingTracksTheRegistrationOutcomeBeforeItsReceiptArrives|readerClosingWaitsForSealedWarningsOnlyWhenQuitting|lockingDuringRememberKeepsOnlyCommittedProgress|losingAccessAtTheFocusSampleLeavesTheNextOpeningUsable|idleExpiryOnlyWarnsAboutStagedEditsAfterCommit|lockingAfterRegistrationCommitsButBeforeAttachmentWarnsAboutStagedEdits|localProgressRejectsLateProtectedWritesAndExposesInterruptedSavesOnlyAfterUnlock|readerClosingRevokesUnmappedPrivateInputBeforeCloseOrQuit|RecoveryNoticeTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'RegistrationInterruptionTests|ReaderClosingTests|WindowProtectionTests|PrivateWindowsTests|RecoveryNoticeTests|ReaderRetentionTests|LocalProgressTests|WindowProgressTests|RememberedFileTests|FileResumeCancellationTests|WindowDestinationTests|WindowRecoveryTests|ForgetLocalTests|PrivateRemovalTests|WindowAuthorizationTests|BookmarkEditTests|PrivateOperationDeadlineTests|ReadingHistoryTests|LocalAcceptanceTests|ReaderRestorationTests|SavedReviewTests|WindowBookmarksTests|PersonalBookmarkTests|PrivateSettingsTests|WindowSessionTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LocalSelectionTests|ReaderRestorationTests|WindowRecoveryTests|WindowDestinationTests|ReaderWindowTests|ReadingHistoryTests|WindowAuthorizationTests|ReaderMonitoringTests|ReaderRetentionTests|LocalAcceptanceTests|ReaderRecoveryTests|ReaderRecoveryActionTests|RecoveryActionsTests|RecoveryNoticeTests|ReaderClosingTests|SavedReviewTests|SavedReplacementTests|HistoricalRelinkTests|ReaderReconnectTests|ReaderReviewBoundaryTests|ReaderLinkTests|PrivateOperationDeadlineTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'retryingTheInitialLookupRestoresOnlyTheFailedWindow|ReaderRestorationTests|WindowDestinationTests|readerRecovery.*(Action|Retry)|readerSavedChangeDropsTheOfferAndAllChoicesOnPrivateLock'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in local-restart bookmarks private-lock reader-smoke linked-refresh linked-storage linked-online offline-version private-removal
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## 30 December 2026 · R3 quit recheck and R4 passage identity

An independent static review of `2f6e952..8bba854` found no remaining blocker in the normal quit receipt. It examined the ten regression combinations, the durable outcome check, discard on rollback and retry after a failed warning append. The ordinary PR selection excludes this scene. The reviewer did not repeat the runtime checks. Signed quit and abrupt termination before marker durability remain open.

A separate reviewer on `9adf1fd` passed the 39 earlier probes and controls and reproduced 68 failed assertions in ten new functions three times. Four examples moved the reader to the wrong text. Checking a box also made an instruction disappear from Reader and Find. The fixtures included local changes, ordinary and protected stores reopened with saved positions and bookmarks, shifted chapters, and two-page number sequences after a cover. The reviewer's 142 combined controls included cancellation, authorization at additional sampling points, the bounded page count and selectable alternatives.

The integration preserved each implementation patch separately. Counts include the nine rendering tests in each focused Swift selection. Before each commit the integration repeated strict formatting, filtered Swift tests and all nine driver scenarios below.

| Integrated | Prior observation in isolated tests | Change | Passing Swift functions |
| --- | --- | --- | ---: |
| `8f229fc` | 24 assertions. A mirrored number in the second row came third from PDFKit. Reader and Find treated it as a quantity. | Rank up to three lines at either edge by height to find two candidates. Keep body order and the neighbor bound. | 110 |
| `eeb61f2` | 24 assertions. Repeated checked steps were silently hidden. | Preserve explicit `[x]` and `[X]` steps alongside empty boxes. Keep negative controls for other labels and joined text. | 112 |
| `ddfd1e7` | Four assertions. Changing the style of a subheading separated from the quote by another paragraph could switch chapters. | Look back as far as the nearest visible heading for that label. | 113 |
| `591b24b` | Three assertions. Exposing a formerly hidden line favored the other copy. | Keep the previously hidden label as possible context. | 114 |
| `c5d1ad7` | Six assertions in five functions after checking the legacy encodings. | Require independent evidence alongside an incomplete older excerpt. Keep multiple plausible choices selectable. | 115 |

### Compatibility decision

A deleted instruction followed by a restyled heading and a surviving instruction next to ordinary text could leave byte-identical complete older records. The proof compared sorted JSON including section where present, position, block, offset and bounds. Current records distinguished the histories. The integration reproduced twelve failed recovery assertions on `591b24b` including the earlier positive neighbor case and all eleven saturated lengths from 96 through 283 characters. The 95-character control still moved. There is no reliable way to recover the omitted role from the new PDF alone. We changed two related automatic expectations in the checked-in tests after observing both histories. Requiring confirmation for every missing role also lost four choice controls and five complete initial headings. Keep the choices and check the original start of the selected block against the complete first heading and its line break. No schema, source coordinate or search budget change.

On `c5d1ad7` the unchanged historical selection **failed** with 11 issues in 81 functions, all at `R4EvidenceProbe.swift:143`. That assertion still expects an automatic move for the indistinguishable histories above. A separate comparison changing only those expectations to require confirmation passed all 81 three times. This comparison does not count as a pass of the historical selection. The unchanged five-finding reproductions, sample guards and additional collision and matching probes passed all 18 functions three times. Independent review of the compatibility decision is pending.

The integrated run passed 386 functions (41 scene, 98 rendering, 247 core) and the timing selection passed 42 three more times. Eight automatic transcripts had zero word errors in 4,271 words. Twelve require manual scoring. All nine drivers passed again. These synthetic checks do not establish fidelity for arbitrary revisions, physical reading or human acceptance. The independent extraction checkout also encountered a linked standard-suite failure, recorded separately in [issue 31](issue-31.md).

### Tracked replay

The first filter applies to the number step, the second from the checkbox step onward and the third to the full change. Repeat the last filter three times with `--skip-build` after a strict build. The independent temporary files are outside the tracked selections.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'MarginRecoveryTests|PassageNeighborTests|PassageCoverageTests|PassageContextTests|PassageTests|LegacyPassageTests|SourcePDFTests|ReadingPageTests|ReadingBlockTests|ReadingLayoutTests|DocumentProofTests|DocumentSearchTests|DocumentContentsTests|RevisionMappingTests|BookmarkVisitTests|MarginParagraphTests|PrintedNumberTests|ChecklistMarginTests|PrintedNumberOrderTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'MarginRecoveryTests|PassageNeighborTests|PassageCoverageTests|PassageContextTests|PassageTests|LegacyPassageTests|SourcePDFTests|ReadingPageTests|ReadingBlockTests|ReadingLayoutTests|DocumentProofTests|DocumentSearchTests|DocumentContentsTests|RevisionMappingTests|BookmarkVisitTests|MarginParagraphTests|PrintedNumberTests|ChecklistMarginTests|PrintedNumberOrderTests|CheckedStepTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PassageCoverageTests|PassageContextTests|PassageTests|LegacyPassageTests|SourcePDFTests|ReadingPageTests|MarginRecoveryTests|RevisionMappingTests|BookmarkVisitTests|RevisionChoiceTests|PersonalBookmarkTests|RememberedReplacementTests|LocalReplacementTests|LocalBookmarkTests|RevisionActivationTests|SavedReplacementTests|WindowBookmarksTests|UpdateSceneTests|LinkUpdateTests|SavedReviewTests|SavedUpdateTests|SavedActivationTests|DocumentPermissionTests|ReadingHistoryTests|WindowProgressTests|LocalProgressTests|PolicyRevocationTests|CatalogMigrationTests|StoredRecordTests|DocumentContentsTests|DocumentSearchTests|ReaderRevisionTests|ReaderBookmarkTests|ReaderLocalTests|RollbackTests|CatalogDatabaseTests|ValidatedActivationTests|SavedLinkSceneTests|BookmarkSceneTests|RevalidationTests|DocumentProofTests|Corpus|WordScoreTests|LibraryRevisionTests|LocalReviewTests|WithdrawalRecoveryTests|PolicyJournalTests|PublisherWithdrawalTests|ReaderWithdrawalTests|ReaderWithdrawnPublisherTests|RetentionTests|DetachedRevisionTests|DatabaseUpgradeTests|LinkRemovalTests|HistoricalLocateSceneTests|PassageNeighborTests|ReadingBlockTests|ReadingLayoutTests|MarginParagraphTests|PrintedNumberTests|ChecklistMarginTests|PrintedNumberOrderTests|CheckedStepTests|LocalAcceptanceTests|LocalSelectionTests|HistoricalRelinkTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'MarginRecoveryTests|anEarlierSectionIsNotALegacyParagraphPrefix|changingLabelStylesCannotMoveARepeatedObservation|withdrawalDropsLongParagraphEvidenceWithTheExcerpt|introducingAPageCannotRedirectToAShorterHeading|coldUpdatesAndBookmarksRequireChoiceAfterLengthChange|coldUpdatesAndBookmarksRejectChangedHeadingPrefixes|aStoredHeadingAndItsSuffixNeedNotOverlap|aRestyledHeadingMustMatchItsBeginningAndEnding|PassageNeighborTests|aSharedLabelChangingStyleCannotPickAnotherCopy|MarginParagraphTests|PrintedNumberTests|ChecklistMarginTests|changingTheStyleOfTheSavedLineCannotSelectAnotherChapter|aRestyledSubheadingStillMattersBeyondItsFirstParagraph|aDemotedHeadingAndAnIndependentParagraphCanHaveIdenticalLegacyRecords|aSurvivingSectionCannotHideAChangedPrecedingLabel|PrintedNumberOrderTests|CheckedStepTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in reader-smoke bookmarks local-restart linked-refresh linked-storage offline-version cold-restart policy-restart private-lock
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## 30 December 2026 · Driver profile evidence and archive exclusion

The bookmark investigation identified an independent blind spot in the test contract. A temporary directory supplied through `TMPDIR` did not always contain the generated profile. The integration reproduced two deliberate leftovers with disposable empty profiles. The old check passed both, on normal success and expected assertion failure. This does not establish a leak in the normal driver or explain the earlier intermittent bookmark result.

- `36f6cc9` reports the generated name and parent device and inode to the contract through a private inherited pipe. Only the exact entry is checked after exit, under a recognized temporary parent. No host directory inventory, profile selection or new JSON data. A stock binary with no observation failed the new check. Both deliberate leftovers were rejected. A disconnected observer without signal protection terminated a disposable mutation with signal 13 and left a directory. With protection the same test exited 0 with cleanup complete.
- `4b34889` handles an omitted command in the harness. The first implementation reproduced an index error on this input. The public driver returns the existing invalid-input result and creates no profile. Both commits passed all 25 contracts and the completeness check separately. The independent edge controls and integration replay matched the stock bytes for eight normal and eight observed responses, checked five unique profiles, ten presence and malformed observation cases and seven invalid or non-pipe descriptors.
- `1d710e7` adds the development-only marker to the archive exclusions. A disposable re-signed archive containing only the added fixture marker escaped the previous resource checks. The same mutation was then rejected. The prior clean local archive, ten archive checks including all scenario and restart worker mutations, three personal build checks and eight driver scenarios passed. The first combined command used a nonexistent personal test filename after archive success. The corrected command below ran the entire set. No Release launch, signing identity change or installation. A fresh archive is required on the final candidate.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in local-restart bookmarks private-lock reader-smoke linked-refresh linked-storage linked-online offline-version
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
python3 -B Tests/Driver/contract.py .build/debug/unbound-driver --complete
python3 -B Tests/Checks/standard.py StandardChecks.test_complete_contract_rejects_empty_skipped_and_failed_runs
release=.build/Unbound.xcarchive/Products/Applications/Unbound.app
testApp=.build/DerivedData/Build/Products/UITest/Unbound.app
python3 scripts/check-archive.py "$release"
python3 -B Tests/Checks/archive.py "$release" "$testApp"
python3 -B Tests/Checks/personal_build.py
```

## 30 December 2026 · R5 opening and Remember at the private deadline

Two isolated implementations used a controlled clock, a withheld idle alarm and synthetic ordinary and protected windows. Integration compared additions and removals, preserving the existing reported-problem identity and queued Original update when resolving two adjacent edits. Strict formatting and the affected drivers passed after each change.

| Integrated | Prior failure | Verified response |
| --- | --- | --- |
| `7bc031f` | Registration remained visible at 300 seconds. | Hide activity while keeping the outstanding write for shutdown and lock. 34 Swift functions and four drivers passed. |
| `2965659` | Nine further issues after the activity change. A retained confirmation could register another opening. | Bind the request, Cancel, dismissal and confirmation to the original opening and single-use prompt. Recheck the grant at activation. 49 functions and four drivers passed. |
| `042c8be` | Six issues twice. A drop survived expiry and reading availability could trigger a lock during presentation. | Check presentation passively and acquire a grant on drop, paste or link entry. 15 functions including the real 15-second drop timeout and three drivers passed. |
| `3a75cec` | Eight issues. A former Cancel stopped a newer request. | Check the opening request and original grant before cancellation. 28 functions and three drivers passed. |
| `4f3d676` | Two issues at the one-second transition from 299 to 300. The menu's negative activity checks enabled both commands and late delivery skipped revocation. | Use the same affirmative eligibility checks for Open and View Library as for presentation. Command delivery checks the original grant even when the menu is disabled. Preserve the final sheet grant check. 53 functions and five drivers passed, followed by 16 focused functions. |

At `3a75cec`, replaying the original nine deadline probes with the new Cancel and Remember callbacks left two failures in the single saved local review case. An initial temporary callback expression hit a Swift frontend assertion when calling a closure directly on a require macro. Calling the optional action and requiring the created prompt separately allowed the unchanged assertions to run. The old saved review could still accept a different replacement after reauthentication. Keep R5 open alongside the new persistence review on `65f59f1`. Its 16 original tests passed and its additional 17 tests reported 108 issues in twelve functions three times. The integration reproduced 108 at `1d710e7`. The outstanding cases cover stale queued and retried choices, direct commands, previously displayed controls and peer relocation.

At `4f3d676` four offscreen scenes passed. Inspected 26 new ordinary images in both appearances. Recovery text wrapped clear of the buttons at narrow width. The address, publisher and update choice were readable, and bookmark consent and removal were distinct. The reader-only fixture has Open URL disabled. The address fixture enables it. Native menus, alert ordering, window focus, physical drops, VoiceOver and real private locking remain unverified. No private captures.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'RememberConsentTests|readerRetention|readerClosingWaitsForOptIn|readerClosingKeepsTheConsentedPositionAcrossFailedRegistration|readerClosingRevokesPrivateWorkSynchronously|interruptedRegistrationRetriesOnlyTheVisiblePassage|failedProgressAfterRemember|lockingDuringRemember|lockingAfterRegistrationCommits|losingAccessAtTheFocusSample|rememberStartsAtConsent'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'RememberConsentTests|readerRetention|readerClosingWaitsForOptIn|readerClosingKeepsTheConsentedPositionAcrossFailedRegistration|readerClosingRevokesPrivateWorkSynchronously|interruptedRegistrationRetriesOnlyTheVisiblePassage|failedProgressAfterRemember|lockingDuringRemember|lockingAfterRegistrationCommits|losingAccessAtTheFocusSample|rememberStartsAtConsent|rememberingDuringOriginalMapping|rememberingKeepsTheFocus|readerBookmarksRequireFileConsent|readerClosingWarnsWhenPrivateLockPrecedesBookmarkRegistration|privateLifecycleExpiresWorker|readerLockDrops|privateReaderTracksRemember|ordinarySceneBookmarksRequireConsent'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'OpeningControlsTests|fileDrop|browserDrop|welcomePaste|readerLockDropsFailedFileGrants|readerReviewsWebLocations|readerBookmarksRequireFileConsent|readerPreviousVersionsNeedFreshConsent|readerOpensOnlySubmittedAddresses'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'OpeningControlsTests|openingStatusWithdraws|stoppingAnOpeningTransfer|abandonedOpens|failedOpenCanBeRetried|readerRequestKeeps|readerLockDropsFailedFileGrants|readerReviewsWebLocations|committedReplacementRemainsVisibleAfterLateInput|readerRevisionViewUpdateCanBeCancelled|readerClosingRevokesPrivateWorkSynchronously|windowCancelPreventsAFreshGrant|privateOpening|externalEvents|ordinarySceneTransferReports|ordinarySceneFileDrop|transferSummary'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'privateOpening|OpeningControlsTests|FileEventTests|readerBookmarksRequireFileConsent|ReaderLibraryTests|LibrarySceneTests|ReaderStorageTests|ReaderManagementTests|ReaderRecoveryTests|ReaderDeadlineProbeTests|RememberConsentTests|readerRemember|readerRetention|readerLinks|readerLinkDraft|ReaderLinkDraftTests|privateReaderReopens|readerMenu|readerCloses|libraryPanel|openRecentMenu'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'privateOpening|OpeningControlsTests|RememberConsentTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in reader-smoke private-lock local-restart bookmarks linked-refresh
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
scripts/ui preview reader
scripts/ui preview open-url
scripts/ui preview bookmarks
```

## 30 December 2026 · R5 native recovery, private Original and selected passages

The independent offscreen recheck passed the earlier 17 reviewer functions and ten repository controls twice. Reading selection and text ranges at overdue expiry, existing guarded PDF descendants and covered recovery commands held. Three more failures remained in native controls, plus a selection problem in both scopes. All permanent changes below were tested in isolated checkouts and then replayed on integration. Only synthetic windows and an injected owner were used. Private coverage stayed capture-free.

- `f686db0`. The old model action was inert but a native Try Again button retained across an accessibility traversal could send a fourth request after a peer changed a publisher decision. Twelve failed assertions across both scopes and no-cache and no-store. Rebuild the buttons for each recovery identity and restore keyboard focus if the prior recovery had it. Nine functions and four drivers passed.
- `b07765e`. Four retained answers changed a new private removal question. A retained Escape responder in the scrolling fallback could also cancel its replacement. Tie the view to the panel's existing decision in both layouts. The current Confirm still reached working, failed safely with a rejecting owner and allowed Try Again and Cancel. No real prompt or removal. Sixteen functions and four drivers passed. Offscreen AppKit did not expose the fallback accessibility buttons. Its native cancellation path passed.
- `afe9fdc`. PDFKit could install a new or replacement bar after zoom. Six original assertions and fourteen in the dedicated regression failed. Observe either scroller assignment, preserve native tracking and require the current presentation, attachment and live grant before routing a hit. Observing installation alone left a stale control after reopening. Both axes also needed the passive idle check. Three tracked functions and two drivers passed.
- `80a973f` and `d524e63`. The singular accessibility setter reported the correct selection then AppKit scrolled it into view. The line above replaced its source anchor, so Original opened at a different passage. Ten reviewer and ten initial permanent assertions failed. Suppress only the selection's own reveal as a navigation event. A subsequent reveal of an existing range exposed eight more failures. Preserve the selection identity and use the exact start for that viewport observation. Ignoring every reveal lost sixteen assertions. The first deliberate scroll, caret movement, changed length and viewport expansion remain active. Each step passed 54 functions and four drivers. Measured reflow differences were 0 or 0.250 points.

At `d524e63` the integrated seven-file independent replay with the dedicated regressions passed 43 functions (35 scene and eight rendering) three times. The reader preview passed. Inspected eight new ordinary Light and Dark images. Welcome, recovery at both widths and the reader were byte-identical to the previous menu checkpoint. These checks do not cover actual dragging, Full Keyboard Access, VoiceOver or a signed app. The separate passage review on `c5d1ad7` passed the five previous reproductions but reported a promoted subheading, two visual-row counterexamples and a 96-character legacy boundary case. Keep R4 open.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'retainedRecoveryButtonsCannotAnswerANewPublisherDecision|ReaderRetryConsentTests|readerReconnectAllowsAPublisherRequestOnlyFromTheCurrentOffer|readerReconnectDoesNotReplayTryAgainAfterAnIdenticalFailure|standaloneRecoveryRenewsConsentWithoutLosingAPublisherFailure|ordinarySceneRecoveryMovesFocusToRetryAndBackToThePassage'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'retainedRemovalButtonsCannotAnswerAReplacementQuestion|retainedEscapeCannotCancelAReplacementScrollingQuestion|privateRemovalRequestedJustBeforeLockYieldsToUnlock|privateRemovalRespondsOnlyToTheQuestionOnScreen|privateReaderDoesNotRebuildAnExpiredSceneWhenAConfirmationCloses|privateReaderTracksRememberWhileTheRemovalQuestionIsVisible|privateGateCanCancelRemovalWithoutUnlockingOrAuthenticating|retainedRecoveryButtonsCannotAnswerANewPublisherDecision|ReaderRetryConsentTests|readerReconnectAllowsAPublisherRequestOnlyFromTheCurrentOffer|readerReconnectDoesNotReplayTryAgainAfterAnIdenticalFailure|standaloneRecoveryRenewsConsentWithoutLosingAPublisherFailure|ordinarySceneRecoveryMovesFocusToRetryAndBackToThePassage'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'zoomedPrivateOriginalGuardsNewAndReplacedScrollers|protectedOriginalAccessibilityBelongsToOneOpening|observingMountedOriginalCannotLockDuringLayout'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderPassageSelectionTests|AccessibilitySelectionScrollTests|MountedPassageTests|NativeReaderTests|PrivateCanvasTests|ReaderCanvasTests|ReaderScrollTests|ReaderWarningTests|ViewportTests|manualReaderSelectionSupersedesFindAcrossModeAndWarningReturns|quickBookmarkCapturesTheVisibleReaderSelectionWithoutYielding|quickBookmarkUsesAnAlreadyDrawnPassageWhileReaderExpands|privateReaderClearsUnrememberedTextSearchAndRecentNamesOnLock'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in private-lock private-removal linked-refresh linked-storage reader-smoke local-restart bookmarks
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
scripts/ui preview reader
```

## 30 December 2026 · R7B bind answers to the local PDF under review

The persistence recheck at `65f59f1` showed that a decision about B could install C. A new review can have the same location, document ID, visible choices and even the same authorization. C passed its own digest check, but the original button had never been presented for C. The independent recheck counted 36 failed assertions for this part. The other parts of the recheck cover accepted navigation, question publication, and a peer changing access.

- `a918eeb` binds live actions to the specific offer, notice, authorization and presentation. The isolated worktree reproduced 39 controller assertions and ten accessibility assertions before changes. The model checks passed with the token while four initial native combinations still failed. The integration passed 40 tracked functions and four driver scenarios.
- `289dafa` retires the SwiftUI buttons with each new decision. The expanded scene had nine failures before this step. Twenty combinations cover the five actions across replacement in each scope, private reauthentication and cancellation. The integration passed 92 functions and the four scenarios again.
- `e105dbd` uses the reported problem's decision identity and original grant for saved local choices, cancellation and opening the Locate panel. Require the exact offered resolution. In both scopes, deliberately changing page one while keeping match coordinates yielded twelve failed assertions before this fix. The early test draft needed testable access to compare the stored grant's revision. Two additional failures came from a real retained Open or Cancel action in an ordinary offscreen window. Fresh buttons remain functional. Direct application commands are still available independently of a presented button.

The original button probes referenced the former unbound commands. For replay, only the captured callback expressions changed to use the new action objects, including the earlier deadline probes' Remember and Cancel. All original assertions remained. The integrated selection of 17 independent and permanent functions passed three times. The broader tracked comparison passed 168 functions (58 scene, 75 rendering, 35 core) and eight drivers. Seven focused ordinary scenes passed. Inspected 34 Light and Dark images. The updated-file, superseded, duplicate, section and missing-passage controls fit at minimum width. The long name truncates in the middle and Original keeps its colors. A live file panel's eventual callback and physical keyboard or VoiceOver behavior need separate coverage.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LocalUpdateActionsTests|LocalReviewTests|LocalReviewDeadlineTests|LocalAcceptanceTests|readerRetentionForgettingALiveReplacementWithdrawsItsFailedRetry|UpdateSceneTests|WindowAuthorizationTests|LocalReplacementTests|RememberedReplacementTests|ActivationBoundaryTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LocalUpdateActionsTests|LocalReviewTests|LocalReviewDeadlineTests|LocalAcceptanceTests|readerRetentionForgettingALiveReplacementWithdrawsItsFailedRetry|UpdateSceneTests|WindowAuthorizationTests|LocalReplacementTests|RememberedReplacementTests|ActivationBoundaryTests|RetainedFileUpdateTests|ReaderRetentionTests|LocalSelectionTests|ReadingPresentationTests|LocalMonitorTests|OpeningNavigationTests|WindowProtectionTests|ReaderRestorationTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'readerSavedControlsBelongToOneQuestion|retainedSavedControlsCannotAnswerAReplacementOffer'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LocalUpdateActionsTests|LocalReviewTests|LocalReviewDeadlineTests|LocalAcceptanceTests|readerRetentionForgettingALiveReplacementWithdrawsItsFailedRetry|UpdateSceneTests|WindowAuthorizationTests|LocalReplacementTests|RememberedReplacementTests|ActivationBoundaryTests|RetainedFileUpdateTests|ReaderRetentionTests|LocalSelectionTests|ReadingPresentationTests|LocalMonitorTests|OpeningNavigationTests|WindowProtectionTests|ReaderRestorationTests|SavedReviewTests|SavedChangeSceneTests|RetainedPublisherDecisionTests|RetainedRemovalDecisionTests|HistoricalLocateSceneTests|ReaderRetryConsentTests|SavedReplacementTests|ReaderRecoveryTests|ReaderClosingTests|SavedLinkSceneTests|LocalProgressTests|RevisionMappingTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in local-restart bookmarks reader-smoke private-lock linked-storage linked-refresh linked-online offline-version
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
UNBOUND_PREVIEW_RUN="$(uuidgen)" UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneSavedChange|ordinarySceneUpdate'
```

## 30 December 2026 · R7A, C and D navigation and access at question time

The independent recheck at `65f59f1` confirmed all 16 earlier reproductions had cleared. Its new probes found 108 assertions across twelve functions, repeated three times. Thirty-six concerned retained answers (R7B above). The remaining failures reached a queued answer or retry after scrolling back, a direct session without a presentation, or a peer's retired file access. Synthetic inputs only, in both protection scopes.

- `073e3a9` counts accepted jumps, selections, viewport movement and mode changes even without a presentation. Find and same-edition restoration retain their own position and preference sequences. In a direct session, switching modes and back or targeting the same passage during a coordinated read previously installed B and promoted it in the catalog (twelve new assertions). Invalid Go, redraw and no-input controls still accept the original answer. All 115 surrounding tests passed, with three timing tests and the two independent direct-answer functions each passing three more times.
- `865a68f` checks the open ticket, grant and reviewed passage before returning a question. That path skips the accepting transaction. Six assertions reproduced questions after a round trip or cancelled linked activation. The saved default was unchanged. All 117 surrounding tests passed, with five timing tests and nine independent functions each passing three times.
- `1e3e177` carries the accepted navigation version and focus from review through submission and retry. The same focus and anchor can survive a round trip. A fresh request for the page already visible in Original takes its version when that turn settles. Two new functions failed 32 assertions before the change. All 185 surrounding tests passed, with eleven timing tests and ten independent functions each passing three times. Neither the saved window nor the future default moved, and no new validation was sent for a withdrawn answer. A valid retry, a redraw and a cancelled Original turn retained their expected behavior.
- `983469d` ties remembered local questions to the listing lifetime already withdrawn at commit. A peer relink previously left both the live and restored questions visible. The final transaction rejected the stale answer. No loss of file ownership was observed. The new test recorded ten issues before repair. All 221 surrounding tests passed, with ten timing checks passing three times. Retained answers and Locate cannot follow the old access. A visible question can report changed access, and a quiet deferral stays quiet. The transaction still checks the exact stored grant. The in-memory lifetime covers windows sharing the store and carries no file data.

The same eight driver scenarios passed before each commit. On the combined tree the seventeen independent reproductions and controls, plus fifteen related deadline, button and scene checks, passed on three consecutive runs (32 per run). These were offscreen, with test authentication, disposable libraries and a controlled local publisher. The same-process fresh-store checks complement the restart scenarios. An independent persistence recheck at `983469d` remains pending. No hardware authentication, native input, hosted CI or release acceptance is implied.

Replay the tracked checks in order. The broad filter includes the earlier tracked regression groups. For a timing sweep, repeat the second filter three times with `--skip-build` after the strict build.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LocalAcceptanceTests|OpeningNavigationTests|LocalSelectionTests|cancellingAnOfflineRollbackRespectsTheCommit|selectingTheSamePassageDuringValidationWithdrawsTheLinkedAnswer|LocalReviewTests|SavedReviewTests|RememberedReplacementTests|SavedReplacementTests|LocalReplacementTests|RevisionActivationTests|ValidatedActivationTests|ActivationBoundaryTests|FileResumeCancellationTests|FileResumePublicationTests|WindowAuthorizationTests|ReaderRestorationTests|ReaderRevisionTests|OpeningControlsTests|WindowSessionTests|WindowFindTests|ProgressContinuationTests|ReaderPreferenceTests|LocalReopenTests|ReaderPreferencesTests|ReadingPresentationTests|ReaderReconnectTests|LocalRecoveryRecheckTests|ReaderRetentionTests|OpeningControlsTests|FileUpdateTests|SavedChangeSceneTests|LibraryChangesTests|LocalProgressTests|LocalFilesTests|LocalReopenTests|HistoricalLocateTests|RegistrationInterruptionTests|LocalSelectionTests|LibraryPreviewTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'onlyAcceptedNavigationRetiresADirectAnswer|aNewFocusWithdrawsAnAnswerDuringTheFileRead|selectingTheSamePassageDuringValidationWithdrawsTheLinkedAnswer|aFileQuestionExpiresWhenTheReaderScrollsAwayAndBack|cachedMappingReturnsOnlyTheCurrentQuestion|scrollingBackCannotReviveA(File|Linked)Answer|readerRevisionImmediate|readerRevisionKeepsAQuestion|readerRevisionRejectsAnOldMatch|readerRevisionRetryStaysWithTheReviewed|localReviewKeepsChoices|localReviewWithholdsChoices|readerPreviousVersionsWithhold|movingTheSavedFileWithdrawsAnExistingQuestion|anActiveQuestionRequiresTheSameFileGrantAfterMapping|selectingAFileRequiresAFreshChoiceAfterPeerAcceptance|retryingAFileRowSavesTheOutgoingPageWithoutFollowingAPeerMove|rememberedReplacementChangesOnlyTheConsentingReaderAndFutureOpens|readerRetentionForgettingAFileCancelsAPeerReadDuringCoordination|readerSavedChange|readerSavedControls|liveRecheckRetainedAnswer'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in local-restart bookmarks reader-smoke private-lock linked-storage linked-refresh linked-online offline-version
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## 30 December 2026 · Cancellation after native control replacement

At `437cacf` Opening Status uses the identity of the request whose cancellation it offers. The previous action already checked the request and its permit. An accessibility traversal could still make SwiftUI give a retained element the newer callback, including when a lock and reauthentication appeared in a single redraw. The offscreen worker reproduced five issues twice before `560c425`. The transferred patch is identical. In eight combinations, a retired control left the next drop and grant alone. The visible Cancel still cancelled or enforced the overdue deadline.

All 40 surrounding tests and four driver scenarios passed here. The retained-button, current Escape and same-request progress tests passed together on three runs. Only the retained-button test is permanent. The Escape control used the hosting view's responder. It does not prove physical key delivery. Two focused ordinary scenes passed, and the eight new Light and Dark previews showed the drop frame, empty view, transfer with visible Cancel and a recoverable missing publisher PDF at minimum width. No protected capture. The independent recheck, native interaction, actual VoiceOver and authentication remain separate.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'retainedOpeningCancel|OpeningControlsTests|openingStatusWithdraws|stoppingAnOpeningTransfer|abandonedOpens|failedOpenCanBeRetried|readerRequestKeeps|readerLockDropsFailedFileGrants|readerReviewsWebLocations|committedReplacementRemainsVisibleAfterLateInput|readerRevisionViewUpdateCanBeCancelled|readerClosingRevokesPrivateWorkSynchronously|windowCancelPreventsAFreshGrant|privateOpening|externalEvents|ordinarySceneTransferReports|ordinarySceneFileDrop|transferSummary|fileDrop|browserDrop|welcomePaste|readerThrottlesTransferUpdates|publisherFailuresKeepTheReading'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in reader-smoke private-lock local-restart linked-refresh
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
UNBOUND_PREVIEW_RUN="$(uuidgen)" UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneTransferReports|ordinarySceneFileDrop'
```

## 30 December 2026 · R4 passage identity and the two outside rows

The independent review at `c5d1ad7` cleared its five assigned examples but found two additional silent moves, a genuine wrap lost under a displaced guide line and a recoverable old paragraph at the excerpt boundary. Its eleven failing functions recorded 71 issues including diagnostic assertions. No public or held-out material was used to develop the changes. Two worktrees owned different parts of extraction. All four patches were transferred unchanged.

- `f1242d5` (worker `ffd684b`) keeps a copy under a newly promoted subheading in contention when its preceding heading can still be the saved section. The two inlets can have identical stored evidence, even when only one shows the saved section label now. Keep both choices. A further intervening heading is a separate control. All 116 focused tests and nine scenarios passed here.
- `34e876f` (worker `1c7ea87`) preserves the old record's automatic match at exactly 96 characters when the first body paragraph, line break and saved block start account for the entire source prefix. The new block can have a different position. Both positive offsets failed before the change. Clipped prefixes, a changed first character and indentation added to code still require a decision. All 118 focused tests and nine scenarios passed.
- `f9da7ff` (worker `648c049`) ranks the current margin using all existing line bounds. A mirrored number or the guide outside it can follow an entire body column in PDFKit order. All 119 focused tests and nine scenarios passed.
- `42cea06` (worker `ab6c23a`) inspects adjoining physical margins with bounded range and geometry reads. A second-row number cannot silently join an instruction to form a new quantity in the tested cases. With a guide above it, a third-row continuation stays searchable at the exact source position. The worker's first attempt missed crowded and partly clipped rows. The final fifteen-function regression set was red with 123 issues on the old extraction and passed after both changes. All 123 focused tests and nine scenarios passed here. On a thirty-line synthetic page the worker measured a Debug median of 133 to 151 microseconds per warm read. This is diagnostic only.

The combined historical and supplemental replay had **13 issues in 84 functions**. The unchanged historic probe expected automatic movement on ten longer legacy prefixes (97, 159–161, 192, 254–257 and 283). Those histories can encode both an unchanged paragraph and deletion of its beginning identically. The later collision probe expected refusal at 96 even with full coverage. Two diagnostic preconditions expected an automatic move on the original symmetric inlet pair. The separate comparison used 96 as the last complete prefix and required both choices on that pair. It included the original controls for the destination after swapping labels and a proof comparing the saved records. All 83 functions passed on three consecutive runs. The contrary historical expectations remain recorded here. No tracked gate or threshold changed.

At `42cea06`, 401 wider tests passed, with 50 sensitive tests passing on three more runs and all nine driver scenarios passing. The 20 reported corpus entries covered 120 pages and 362 passages. Eight automatic scores had zero errors across 4,271 reference words. Twelve entries still require manual judgment. This does not resolve figure meaning, continuous reading, VoiceOver or reference-machine performance. Independent recheck pending.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'MarginRecoveryTests|PassageNeighborTests|PassageCoverageTests|PassageContextTests|PassageTests|LegacyPassageTests|SourcePDFTests|ReadingPageTests|ReadingBlockTests|ReadingLayoutTests|DocumentProofTests|DocumentSearchTests|DocumentContentsTests|RevisionMappingTests|BookmarkVisitTests|MarginParagraphTests|PrintedNumberTests|ChecklistMarginTests|PrintedNumberOrderTests|CheckedStepTests|PassageIdentityTests|VisualNumberRowTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PassageCoverageTests|PassageContextTests|PassageTests|LegacyPassageTests|SourcePDFTests|ReadingPageTests|MarginRecoveryTests|RevisionMappingTests|BookmarkVisitTests|RevisionChoiceTests|PersonalBookmarkTests|RememberedReplacementTests|LocalReplacementTests|LocalBookmarkTests|RevisionActivationTests|SavedReplacementTests|WindowBookmarksTests|UpdateSceneTests|LinkUpdateTests|SavedReviewTests|SavedUpdateTests|SavedActivationTests|DocumentPermissionTests|ReadingHistoryTests|WindowProgressTests|LocalProgressTests|PolicyRevocationTests|CatalogMigrationTests|StoredRecordTests|DocumentContentsTests|DocumentSearchTests|ReaderRevisionTests|ReaderBookmarkTests|ReaderLocalTests|RollbackTests|CatalogDatabaseTests|ValidatedActivationTests|SavedLinkSceneTests|BookmarkSceneTests|RevalidationTests|DocumentProofTests|Corpus|WordScoreTests|LibraryRevisionTests|LocalReviewTests|WithdrawalRecoveryTests|PolicyJournalTests|PublisherWithdrawalTests|ReaderWithdrawalTests|ReaderWithdrawnPublisherTests|RetentionTests|DetachedRevisionTests|DatabaseUpgradeTests|LinkRemovalTests|HistoricalLocateSceneTests|PassageNeighborTests|ReadingBlockTests|ReadingLayoutTests|MarginParagraphTests|PrintedNumberTests|ChecklistMarginTests|PrintedNumberOrderTests|CheckedStepTests|LocalAcceptanceTests|LocalSelectionTests|HistoricalRelinkTests|PassageIdentityTests|VisualNumberRowTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'MarginRecoveryTests|anEarlierSectionIsNotALegacyParagraphPrefix|changingLabelStylesCannotMoveARepeatedObservation|withdrawalDropsLongParagraphEvidenceWithTheExcerpt|introducingAPageCannotRedirectToAShorterHeading|coldUpdatesAndBookmarksRequireChoiceAfterLengthChange|coldUpdatesAndBookmarksRejectChangedHeadingPrefixes|aStoredHeadingAndItsSuffixNeedNotOverlap|aRestyledHeadingMustMatchItsBeginningAndEnding|PassageNeighborTests|aSharedLabelChangingStyleCannotPickAnotherCopy|MarginParagraphTests|PrintedNumberTests|ChecklistMarginTests|changingTheStyleOfTheSavedLineCannotSelectAnotherChapter|aRestyledSubheadingStillMattersBeyondItsFirstParagraph|aDemotedHeadingAndAnIndependentParagraphCanHaveIdenticalLegacyRecords|aSurvivingSectionCannotHideAChangedPrecedingLabel|PrintedNumberOrderTests|CheckedStepTests|PassageIdentityTests|VisualNumberRowTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in reader-smoke bookmarks local-restart linked-refresh linked-storage offline-version cold-restart policy-restart private-lock
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## File sheet completion and the saved location · 2026-12-30

- `4b26384` characterizes ordinary and protected Open versus Locate on a copy of the same PDF. Open starts the unrecognized copy at page 1 and leaves the reference alone. Locate reconnects the reference and resumes page 2. `3209315` routes panel completion through a testable reader callback. The same 50 tests and four drivers (local restart, Reader, private lock and bookmarks) passed before and after the extraction.
- With a delayed selection, the earlier callback could answer a repeated recovery question for the same document, replace a later reading or survive an intervening open followed by cancellation. After correcting a test compile error, three regression tests produced 16 redacted issues. `1df5668` consumes each Open or Locate result once and compares the original authorization, installed opening, recovery decision and Locate target. A key-window requirement on completion would reject legitimate sheets while they have focus. Cancelling or superseding a sheet retires it. Fresh selections still work.
- 177 strict tests passed (32 scene, 129 rendering and 16 core), then five focused checks passed three more times. All eight drivers below passed. Five ordinary offscreen checks generated 16 inspected images in light and dark appearances. The Continue Reading, missing-file and recovery controls and the passage choices remained visible. A native file sheet, physical input and VoiceOver remain pending. The separate sheet investigation returned no final verdict. These results are integration evidence.
- **Standard suite failed** at clean `1df5668021068069234352b676089739069e02ec`. Markdown, 11 and 8 script checks, 8 scene and 625 core tests passed. The 336-test rendering run reported a single issue at `LinkedListTests.swift:364` in the rollback and lock assertion. No network or checkpoint timeout diagnostic accompanied it. Keep this failure open for isolation. The separate independent revision review at `983469d` accepted the prior local reproductions and raised two linked decisions and one retained Cancel issue. On this newer head the supplementary replay still had 34 issues in the linked cases and none from the Cancel tests. M4 remains on hold.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'SavedReviewTests|SavedChangeSceneTests|FileEventTests|readerRetentionRelinksOnlyThePendingRequestAndCanRecoverFromAWrongChoice|LocalSelectionTests|HistoricalLocateSceneTests|PrivateOpeningTests|FileResumePublicationTests|FileResumeCancellationTests|LocalAcceptanceTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'SavedReviewTests|SavedChangeSceneTests|FileEventTests|readerRetentionRelinksOnlyThePendingRequestAndCanRecoverFromAWrongChoice|LocalSelectionTests|HistoricalLocateSceneTests|PrivateOpeningTests|FileResumePublicationTests|FileResumeCancellationTests|LocalAcceptanceTests|ReaderRetentionTests|LocalReviewTests|OpeningControlsTests|ReaderRestorationTests|ContinueReadingTests|LocalReviewDeadlineTests|LibraryChangesTests|WindowAuthorizationTests|RememberedReplacementTests|RelinkTests|ReaderReconnectTests|OpeningNavigationTests|HistoricalLocateTests|OpeningStatusTests|RetainedOpeningCancelTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'fileSelectionBelongsToThePresentingReview|aNewOpeningWithdrawsTheOldFilePanel|readerFileSelectionDistinguishesOpenFromLocate|renewingThePrivateWindowDoesNotRenewItsFileSheet|onlyTheCurrentFilePanelCanDeliverOneSelection'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in local-restart bookmarks reader-smoke private-lock linked-storage linked-refresh linked-online offline-version
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
UNBOUND_PREVIEW_RUN="$(uuidgen)" UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneContinueReadingShowsRelink|ordinarySceneSavedChangeSupportsCancel|ordinarySceneUpdateExplainsADeletedFile|ordinarySceneRecoveryMovesFocus|ordinarySceneContinueReadingWindowToolbar'
scripts/test
```

## 30 December 2026 · A reviewed passage and the publisher queue

The independent review of `983469d` accepted the previous local selection, position, grant, commit and lookup controls. It reproduced three additional behaviors in ordinary and protected readers. The first integration replay at `1df5668` produced 34 failures for linked answers and requests. The retained local Cancel case already passed with `437cacf`, including a second answer submitted before the next redraw. A separate native review at `437cacf` also reproduced a linked answer changing the saved default after a new question. The native review's label, Remember and reflow findings are tracked separately.

- **Contact after navigation.** After a reader selected a passage again or scrolled away and back while a peer held the publisher slot, the original answer or retry sent another conditional request. The original PDF stayed active. The new direct-session check failed four request counts across the queue and pre-transfer stages. Two further checks distinguished a reserved attempt from an answer still waiting.
- **Rejected experiment.** Cancelling the entire validation task when the reader moved stopped the extra request. It also let the caller return before the update was available again when the request was already on the wire. `ReaderRevisionTests.swift:868` failed in both scopes. Temporary assertions found the link inspecting, with no error. The same choice returned after inspection. Restoring the previous code restored the original wire test and reproduced the six earlier issues.
- **Adopted in `05433f1`.** Capture the opening ticket and original reading visit. Recheck after the peer finishes and before resolving, connecting and sending, including each redirect and retry. A response already requested still follows its normal response and cache policy checks. Deliberate activation retains its own final check. Removing just the pre-contact checks produced 16 failures across the four dispatch stages. Restoring them passed the 12 combinations including a queued jump and unchanged redraw. Peers still finished, the correct PDF survived, and only an already reserved attempt recorded interruption.
- **Verified locally.** 103 rendering and 66 core tests passed, then six timing-sensitive functions passed three times. The independent four queue and two Cancel functions passed three times. All eight drivers passed. These checks use a synthetic loopback publisher.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PublisherCheckTests|ReaderRevisionTests|OpeningNavigationTests|WindowAuthorizationTests|ValidatedActivationTests|RevisionActivationTests|ActivationBoundaryTests|ReaderReconnectTests|DirectTransferChoiceTests|LocalAcceptanceTests|ReaderRestorationTests|WindowSessionTests|ReadingPresentationTests|PublisherReservationTests|SavedUpdateTests|FirstLinkViewTests|OnlineOpeningTests|ValidatedViewTests|PublisherRefreshTests|ReaderRetentionTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'navigatingRetiresOnlyTheDisplayedUpdateBeforeItsPublisherRequest|queuedViewRechecksTheReadersDecisionBeforeContactingThePublisher|selectingTheSamePassageDuringValidationWithdrawsTheLinkedAnswer|readerRevisionViewUpdateCanBeCancelledAndCannotOutliveAuthorization|scrollingBackCannotReviveALinkedAnswer|queuedForegroundValidationNeedsItsOwnResponseAndCanBeRevoked'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in local-restart bookmarks reader-smoke private-lock linked-storage linked-refresh linked-online offline-version
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## 30 December 2026 · Lock at the revision writer

- The independent rollback investigation reproduced the standard failure at `1df5668` seven times. The original assertion requires a stale grant on lock. The new window cancellation signal in `36a2cf5` could report a voluntary cancellation first. Local replacement had the same classification problem. The original and new integration tests failed once each before the fix. Eight independent controls produced three issues for rollback, Cancel followed by lock and local replacement before commit. Durable revision, grant and peer state followed the commit boundary.
- `491bb20` checks the transaction's captured permit after observing cancellation and releasing the signal lock. A valid grant still reports voluntary cancellation. Normal activation has no extra clock read, and the final transaction check and postcommit publication are unchanged. The two tracked tests and the independent eight passed three times. A broader run passed 10 scene, 130 rendering and 29 core tests. Seven targeted checks then passed three times and all eight drivers passed. Real authentication, physical locking and an integrated standard rerun are separate.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LinkedListTests|LocalAcceptanceTests|RememberedReplacementTests|RevisionActivationTests|ValidatedActivationTests|SavedReplacementTests|ActivationBoundaryTests|FileResumeCancellationTests|FileResumePublicationTests|ReaderRevisionTests|WindowAuthorizationTests|DownloadRetentionTests|LocalRevisionTests|LocalReviewTests|SavedReviewTests|WindowSessionTests|PrivateLibraryTests|LibraryChangesTests|RegistrationInterruptionTests|SupersededLinkTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'linkedListFollowsARollbackWhenTheWriterLocksAtCommit|lockingDuringLocalReplacementReportsAWithdrawnGrant|linkedListFollowsOnlyCommittedSettingsAfterTheWriterLocks|cancellingAnOfflineRollbackRespectsTheCommit|cancellationOnEitherSideOfTheCommitKeepsAll|cancellingAFileChoiceRespectsTheCommit|rememberedReplacementHonorsCancellationAtTheTransactionBoundary'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in local-restart bookmarks reader-smoke private-lock linked-storage linked-refresh linked-online offline-version
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## 30 December 2026 · Repeated linked passage questions

- Two reviewers independently reproduced a cached answer changing the saved default after a new review. The callback captured the edition but looked up the current question on delivery. The same inspection can serve several questions, even on the same passage. Six retained callback cases returned a task before the change. Two native cases still failed with callback checks alone when cancellation and resubmission shared a redraw.
- `579d13e` captures the presenting question, visit, grant and inspection. `752b563` replaces the SwiftUI controls when the decision changes, including Later, Keep Reading and the deferred View Update button. The File menu can still request a fresh review. Current buttons switch only the consenting window and future default. Repeated questions, navigation, cancellation, renewal and a changed inspection reject retained controls.
- The two integration steps passed 44 and 45 focused tests respectively, with eight driver scenarios on each. A combined independent replay preserved the native tests from both reviewers. The controller replay captures the new displayed action at presentation, in place of its former direct command. No store, request-count or displayed-state expectation changed. The 13 functions cover answer delivery, the publisher queue, grant changes and retained Cancel. They passed on three consecutive runs.
- Three ordinary scenes produced 12 inspected Light and Dark previews of available, deferred, ambiguous, verification-required and failed-check states. Physical keyboard, pointer, delivery by VoiceOver, hardware authentication and final release checks remain pending.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LinkUpdateActionsTests|ReaderRevisionTests|LinkReviewDeadlineTests|ReaderReviewBoundaryTests|RevisionActivationTests|ValidatedActivationTests|RetainedLinkUpdateTests|LinkUpdateTests|RetainedPublisherDecisionTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in local-restart bookmarks reader-smoke private-lock linked-storage linked-refresh linked-online offline-version
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
UNBOUND_PREVIEW_RUN="$(uuidgen)" UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLinkUpdate'
```

## 30 December 2026 · Remember and retained private status labels

The native recheck at `437cacf` accepted the five earlier issues, including the Original and Reader controls, and the proposed additional checks. It also reproduced the linked approval issue above, two more native lifetime errors and a separate position drift when resizing and changing type size together. Its baseline comparison also reproduced the issues at `75b11ab`.

- **Remember.** The original captured command refused another PDF. A retained native button could instead inherit the current command and ask the reader about a new file, including another opening of the same PDF. No registration started without confirmation. Four independent and eight new assertions failed. `3408db4` replaces the file toolbar controls with each installed opening. The retained object is inert, the new button asks once, and dismissing saves nothing. Both scopes passed the three hosted functions three times. Another 178 selected tests and four drivers passed. Inspected eight ordinary Light and Dark previews of reading, missing-file recovery and Welcome. The toolbar assertions used the offscreen window's actual controls, separately from these images.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'retainedRememberMustNotAskAboutAnotherOpening'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'RetainedRememberButtonTests|ReaderClosingTests|ReaderControlsTests|ReaderRetentionTests|RegistrationInterruptionTests|LocalAcceptanceTests|OpeningStatusTests|PrivateOpeningTests|PrivateReaderTests|RememberedSwitchTests|RestorationTests|LocalSelectionTests|RetainedOpeningCancelTests|SavedReviewTests|WindowAuthorizationTests|ReaderReconnectTests|LocalReviewDeadlineTests|RememberDeadlineTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in local-restart reader-smoke bookmarks private-lock
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
scripts/ui preview reader
```

- **Private status.** The independent offscreen checks reproduced 18 stale reads from retained accessibility elements. The implementation checkout recorded 37 issues with the new checks included. Static text could answer with a saved filename, an opening host or a recovery publisher after the model had already withdrawn the value. `d674819` keeps the visual text and publishes the private value through an AppKit element with a weak reader reference. It checks visibility and the original presentation, obtains only the authorized current value and drops the callback when removed. Ordinary labels still use SwiftUI. The app target includes the helper through its existing synchronized group.
- The three capture-free functions passed together three times, covering active text, replacement in the same grant, expiry, locking and reauthentication. The integration run passed 70 scene, 113 rendering and five core tests, plus eight isolated drivers. The implementation checkout also passed 25 driver contracts and compared 16 ordinary previews byte for byte with baseline. Inspected 16 fresh ordinary Light and Dark previews of status, recovery and local passage choice on integration. Publisher disclosure, truncated filenames and the current controls remain visible. These are offscreen observations. Physical toolbar behavior, live VoiceOver, a provisioned lock trial, a native file panel and independent recheck remain open.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'RetainedStatusLabelTests|SavedChangeSceneTests|RetainedOpeningCancelTests|OpeningStatusTests|RetainedPublisherDecisionTests|PrivateOpeningTests|PrivateReaderTests|PrivateWindowsTests|ReaderControlsTests|CoveredReaderTests|SavedLinkSceneTests|RetainedRememberButtonTests|RetainedLinkUpdateTests|SavedReviewTests|LinkReviewDeadlineTests|ReaderRevisionTests|ReaderRetentionTests|LocalSelectionTests|PrivateOpeningTests|WindowAuthorizationTests|ReaderReconnectTests|LocalReviewDeadlineTests|LinkUpdateTests|LinkStatusTests|LibraryDownloadDeadlineTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in local-restart bookmarks reader-smoke private-lock linked-storage linked-refresh linked-online offline-version
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
UNBOUND_PREVIEW_RUN="$(uuidgen)" UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneSavedChangeSupportsCancelSupersessionAndATwoWayChoice|ordinarySceneSavedLinkNamesTheHostBeforeReconnectingAndOffersRetry|ordinarySceneTransferReportsThePublisherAndCanCancelOrRetryAtMinimumWidth'
```

## 30 December 2026 · Scope through the Mac release decision

At `b227b4d` the local follow-on plan listed reference extensions and EPUB, with no route to the approved [roadmap](https://github.com/holmgr/unbound/issues/62). Reconciled the implementation plan, engineering boundaries and agent guidance with #62 and the native dependencies. Keep #46 and the three research exercises isolated. An existing grant or eligible cache entry cannot be treated as an independent saved copy. Storage characterization, mobile changes and local sync experiments await #63, and #47 also needs #46. No new target, shipping capability or schema was adopted.

The documentation changes passed `python3 scripts/check-markdown.py` (544 local links in 64 files), `python3 Tests/Checks/markdown.py` (4 checks) and `git diff --cached --check`. The app and release gates are unchanged. Continue the integrated review and record the decision in the tracker.

## 30 December 2026 · Automatic passage recovery

The independent matcher review at `ea434ba` reproduced a wrong chapter after a title disappeared or changed style, and a refusal of older positions after a complete 96-character paragraph at a boundary. Nine checks on `0d984d1` reported 66 issues. `f8917f6` preserves an alternate match under a demoted or suppressed title. Seven related checks passed three times. The nine-check comparison still had 22 issues. `b227b4d` allows complete predecessor evidence at page end or before an unchanged heading. All nine then passed three times. The standard suite at that intermediate revision passed 8 scene, 338 rendering and 627 core tests plus 25 driver contracts. The first wide worker run ended after only 41 scene and 262 core checks. Rendering in isolation and the complete 413-test rerun passed.

`8b7464c` keeps a promoted copy selectable when a competing ordinary copy proves the preceding paragraph was complete. A lone or clipped heading still cannot choose for the reader. Both local and linked automatic resume use that evidence. The worker passed 420 broader tests, 138 focused tests and 25 contracts, with overlap. Integration passed 125 focused tests and nine then-current driver scenarios. The independent patch and replay logs are local, including `.build/M4/r8-match-before-1.log` and `.build/M4/r8-match-promotion.log`.

`4078a31` finishes TextKit layout before a simultaneous width and type change can replace the selected point. Independent checks failed eight times before the change. The worker passed 24 supplied and 16 additional cases three times each, 67 focused and 261 scene tests plus 25 contracts. Its older base had the previously recorded rollback failure at LinkedListTests line 364 and nine publisher failures, which passed in isolation. Keep those observations separate from integrated verification. Nine integration tests and six driver scenarios passed. The eight ordinary Reader previews were byte-identical to the inspected controls from `00f10c9`.

Independent persistence and authorization review of `b990358` cleared the queued publisher contact, retained answers and local Cancel, lock versus cancellation, automatic progress, default revision and independent restoration objections. A remaining P2 also reproduced on `1df5668`. Moving one character during extraction left the right document and position but reported “The update changed.” The regression failed twice before `3cce80e`. Reinspect the offer and report withdrawal quietly only when identity and reuse still agree. A real supersession still requires review. All 84 adjacent tests, five scenarios and four independent replay functions covering cached and online movement, response changes and both privacy scopes passed. See the redacted `.build/M4/resume-status-verify.log` and `.build/M4/resume-status-independent-1.log`.

Replay at the revisions above. The first historical driver list includes the retired scenario.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'MarginRecoveryTests|PassageNeighborTests|PassageCoverageTests|PassageContextTests|PassageTests|LegacyPassageTests|SourcePDFTests|ReadingPageTests|ReadingBlockTests|ReadingLayoutTests|DocumentProofTests|DocumentSearchTests|DocumentContentsTests|RevisionMappingTests|BookmarkVisitTests|MarginParagraphTests|PrintedNumberTests|ChecklistMarginTests|PrintedNumberOrderTests|CheckedStepTests|PassageIdentityTests|VisualNumberRowTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for name in reader-smoke bookmarks local-restart linked-refresh linked-storage offline-version cold-restart policy-restart private-lock; do .build/debug/unbound-driver run "$name" --json; done
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'readerSelectionKeepsTheExactPassageInOriginal|revealingAnAccessibilitySelectionStillAllowsTheNextScrollToMoveTheReader|reflowPreservesTheCurrentLineAcrossNeighborExtractionStyleAndResize|readerClosingKeepsTheVisibleReaderScrollDuringExpansion|coveringAShortFinalPageDoesNotPromoteTheLineAboveTheDestination|ordinarySceneContinueReadingShowsActualRecordsAndReopensTheSelectedPassage|switchingToOriginalKeepsTheVisibleReaderScrollDuringExpansion|aLaterSelectionSupersedesTheVisibleReaderScrollDuringExpansion|ordinarySceneToolbarNavigatesBetweenPagesAndHidesWhenCovered'
for name in reader-smoke local-restart cold-restart linked-refresh offline-version private-lock; do .build/debug/unbound-driver run "$name" --json; done
scripts/ui preview reader
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ReaderRevisionTests|ReaderReviewBoundaryTests|RevisionMappingTests|RevisionChoiceTests|LinkedListTests|SavedLinkSceneTests'
for name in linked-refresh offline-version policy-restart linked-online linked-storage; do .build/debug/unbound-driver run "$name" --json; done
```

## 30 December 2026 · Retire reader-created bookmarks

The owner selected automatic progress and resume without personal bookmarks. `00f10c9` removes the panel, shortcuts, toolbar entry, feedback and bookmark instructions from the Mac app. The standard offscreen selection now requires reopening a passage through Continue Reading. Opening Library on a short final page and returning with Escape must preserve the exact selection and still permit the next scroll. Keep explicit Remember consent. No existing records, user files, permissions or keys were removed. The underlying model and compatibility tests remain, including catalog kind 6, authenticated record contexts, recovery and policy-based text withdrawal. A security-scoped file bookmark is still required to reopen the original file. Historical UI links point to the earlier source.

The first five checks failed in 14 places including the old UI and copy. A second run found 12 issues after looking up the toolbar in the window. Two test assumptions about pressing the wrapped toolbar item remained after the change. The final tests require actual Done focus and send Escape. All 13 focused tests passed. Inspected eight Reader and 14 confirmation, recovery and removal images in Light and Dark. Text remained readable and retry, cancel and destructive actions remained distinct. Private checks were capture-free. UI script tests passed 3, standard selection 11 and window verification 9. Native `RememberedReadingTests` passed all four cases on `00f10c9`. This was before the reflow and publisher changes. No full native or spoken review is inferred.

`d646007` updates the [study](../testing/save-study.md) and [manual trials](../testing/library-rehearsal.md). `f192404` verifies both local revision identities directly. `a508edc` replaces the development bookmark commands with [automatic passage recovery](../../Sources/UnboundDriver/Scenarios/passage-resume.json). The old commands and expectation are rejected. Three contract tests first failed in the worker. Swapping expected identities and omitting the same-page save each broke recovery. All 13 scenarios passed there, including 19 steps in passage-resume. Its standard run stopped on the removed scenario’s documentation link, corrected during integration. The integrated strict driver build passed all 26 contracts. The archive test initially accepted two new resources, PassageRestart and passage-resume.json. Added both exclusions, retaining the old names too. Ten archive and three personal build tests passed against existing local control bundles. This did not build or sign a new release.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneToolbarNavigatesBetweenPagesAndHidesWhenCovered|coveringAShortFinalPageDoesNotPromoteTheLineAboveTheDestination|ordinarySceneLinkManagementSeparatesRemovalFromForgettingAndKeepsActionsAccessible|ordinarySceneRemovalShowsTheSpecificPDFAndAllowsRetryAfterAWriteFailure|ordinarySceneContinueReadingShowsActualRecordsAndReopensTheSelectedPassage|ordinarySceneLibraryToolbarHidesUnderlyingActionsAndEscapeWorksDuringSearch|readerClosingKeepsTheVisibleReaderScrollDuringExpansion|readerClosingTracksTheRegistrationOutcomeBeforeItsReceiptArrives|privateReaderClearsUnrememberedTextSearchAndRecentNamesOnLock|readingControlsStayVisibleWhenTheWindowNarrows|ordinarySceneRemoval|ordinarySceneLibraryReturnsToTheSameManualAfterReadingChangesItsRank'
scripts/ui preview reader
UNBOUND_ORDINARY_PREVIEWS=1 UNBOUND_PREVIEW_RUN="$(uuidgen)" scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ordinarySceneLinkManagementSeparatesRemovalFromForgettingAndKeepsActionsAccessible|ordinarySceneRemovalShowsTheSpecificPDFAndAllowsRetryAfterAWriteFailure'
for check in ui standard window_tests markdown; do python3 "Tests/Checks/$check.py"; done
scripts/verify ui RememberedReadingTests
swift build -Xswiftc -warnings-as-errors --product unbound-driver
python3 -B Tests/Driver/contract.py .build/debug/unbound-driver --complete
set -euo pipefail
release=.build/Unbound.xcarchive/Products/Applications/Unbound.app
testApp=.build/DerivedData/Build/Products/UITest/Unbound.app
python3 scripts/check-archive.py "$release"
python3 -B Tests/Checks/archive.py "$release" "$testApp"
python3 -B Tests/Checks/personal_build.py
```

## 30 December 2026 · Integrated Mac checkpoint

**HOLD [#63](https://github.com/holmgr/unbound/issues/63).** The application and driver revision for this checkpoint is `a508edc18f637c789f4257d99b848c7d47a9c5f9`. The following changes record evidence only. Use this revision for comparisons, and rerun acceptance on the actual integration revision after any implementation change. The owner asked to wrap up here. No signing for distribution, release, push or GitHub mutation was performed.

**Scope.** The owner removed personal bookmarks. Keep automatic reading progress, accurate offline resume, direct opening, optional independent copies and reader-controlled revision changes. Private must support the same reading and organizational features behind authorization. Preserve legacy data and the platform file-access grants. The older bookmark wording in #62 and dependent issues is superseded locally. Use saved-position recovery in future mobile and cloud trials. Retire the bookmark-only work described in #85 when coordinating the GitHub update. Its native dependencies remain in place. Do not silently drop any human, privacy, access, recovery or release requirement.

**Queue.** December 30 at 13:32 UTC, GitHub still reported 20 branches, 73 open issues, no open PRs and no changed assignment or blocker for this work. Main was `c888fc7`. #63 requires [#38](issue-38.md) and [#22](issue-22.md), which still needs [#56](issue-56.md). #46 and the [research exercises](#29-december-2026--m4-parallel-studies) remain separate from shipping work.

**Evidence.** `scripts/test` passed on the clean application revision. It built Debug and passed 19 Python checks, 8 offscreen scene tests, 338 rendering tests, 628 core tests and 26 driver contracts. See `.build/M4/rc-a508edc1-standard.log`. [All 13 scenarios and a deliberate failure replay](issue-38.md#30-december-2026--automatic-resume-integration) matched using the built Debug driver. The earlier four native resume passes were on `00f10c9`. They do not certify every UI path on this revision. The standard lane does not certify the full fidelity corpus, native interactions, rendering lab, optimization, sanitizers or device behavior. Preserve the [intermittent admission evidence](issue-31.md) and earlier failures above.

**Open engineering checks.** Rehearse all [six journeys](../testing/rehearsal.md) on the final revision. Resolve the [renderer and memory questions](../renderer-trial.md), complete protected and controlled HTTPS testing, repeat integrated native checks and the four accessibility audits, finish the local and hosted verification matrix, then obtain independent release review. Component reviews above do not substitute for release review. No hosted checks ran on this unpublished revision. Keep [the hosted-run sample](issue-41.md) open.

**Owner or dedicated setup.** The [owner checklist](issue-22.md) covers a provisioned disposable login, installation and upgrade, authentication, Keychain and private removal, signed offline relaunch, real Finder and Safari drops, appearance and assistive technology. Also require the reference 16 GB Apple silicon performance runs, oldest and current supported macOS, installed icon, first-time readers and [human fidelity assessment](issue-12.md). Keep survey holdouts sealed. No private captures.

**Next parallel work after acceptance.** Start #75 under one storage and integration owner, #47 only after #46 as well, and independent local replica and protection experiments #76 and #77. None is unblocked by this checkpoint.

## 30 December 2026 · Independent review before the integration PR

The branch at `431a24e` included main at `c888fc7`. Its standard run passed 974 Swift tests, 19 Python controls and 26 driver contracts. The independent pre-merge review found one additional passage recovery defect. Two subheadings changing style could hide the original section, leaving only the other inlet eligible for automatic selection. The review found no other blocker in the reader controls, automatic progress, driver, archive, revision consent, registration and protected label paths it inspected.

Extended the inlet regression to two and three restyled headings with four paragraphs. Both page orders and both current and older records produced eight wrong automatic moves. The explicit wrong-copy and missing-choice checks failed together in each case. The first implementation did not compile because it compared an optional prefix to a string. After unwrapping the header, `7644fcb` looks back to the enclosing title and checks additional headings against the ordinary paragraphs of one competing occurrence, in order. It only adds a choice. A separate intervening section still allows the original unambiguous match.

The four focused matching checks passed. The wider selection passed 16 scene, 47 rendering and 128 core tests. All 92 local comparison checks passed using the [earlier boundary and symmetric-copy expectations](#30-december-2026--r4-passage-identity-and-the-two-outside-rows). These disposable checks supplement the tracked tests. All 13 bundled driver scenarios passed, including automatic recovery and offline revision changes. A second independent read-only review at `7644fcb` cleared the objection. The [M4 decision](#30-december-2026--integrated-mac-checkpoint) remains on hold.

Local evidence includes `.build/M4/pr-inlet-identity-red-oSroOsBL/out.log`, `.build/M4/pr-inlet-after-Uds2kB0U/out.log`, `.build/M4/pr-inlet-broad-iGSeEpbD/out.log` and `.build/M4/pr-probe-3m5Lnf0i/`. The [restoration rule](../decisions/001-document-lifecycle.md) now records how the competing copies are compared.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'promotingASubheadingCannotSendTheReaderToAnotherInlet|aPromotedHeadingCanObscureAnEnclosingTitle|aRestyledSubheadingStillMattersBeyondItsFirstParagraph|aProvenLegacyParagraphCanBecomeAHeadingOnOneCopy'
scripts/test-swift --skip-build --filter 'PassageIdentityTests|PassageNeighborTests|PassageContextTests|PassageCoverageTests|PassageTests|LegacyPassageTests|MarginRecoveryTests|ReadingPageTests|ReadingBlockTests|ReadingLayoutTests|SourcePDFTests|DocumentProofTests|DocumentSearchTests|DocumentContentsTests|RevisionMappingTests|RevisionChoiceTests|LocalReplacementTests|RememberedReplacementTests|SavedReplacementTests|BookmarkVisitTests|ReaderRevisionTests|LocalReviewTests|SavedLinkSceneTests|ReaderPassageSelectionTests|MarginParagraphTests|PrintedNumberTests|ChecklistMarginTests|PrintedNumberOrderTests|CheckedStepTests|VisualNumberRowTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for name in cold-restart lease-restart linked-online linked-refresh linked-schedule linked-storage \
    local-restart offline-version passage-resume policy-restart private-lock private-removal reader-smoke
do
    .build/debug/unbound-driver run "$name" --json || exit 1
done
```

On the clean application revision `7644fcb9703f774191b4b691437121942ae1945f` with Xcode 27.3 (27C47), `scripts/verify app` passed. Debug, DevRelease, UITest and the separate raster build succeeded. The isolated UITest app survived the 15-second launch check. The Release archive passed local signature, capability and test-exclusion inspection. All 17 profile, launch and archive controls passed. Release was never launched. See `.build/M4/pr-7644fcb-app-FbE5p5ma/out.log`.

`scripts/verify core` passed strict lint, the warnings-as-errors build, 59 Python checks, all 1,218 Swift tests and 26 driver contracts. That includes all 248 scene tests, 339 rendering tests, 628 core tests and three other package checks. See `.build/M4/pr-7644fcb-core-p5tVePSK/out.log`.

`scripts/test` passed on the same clean revision with 19 Python controls, eight scene tests, 338 rendering tests, 628 core tests and 26 driver contracts. See `.build/M4/pr-7644fcb-standard-PsWRZWhX/out.log`. The [linked PDF replays](issue-31.md#30-december-2026--local-integration-replay-before-the-pr) also passed. The full core and standard selections overlap.

[Native coverage](issue-5.md#30-december-2026--integrated-mac-accessibility-checks) passed all 33 ordinary cases and four accessibility audits with `scripts/verify ui all`. The app renewed file access, resumed in Light and Dark, kept the last page after closing the window and quitting, and required a new decision when the PDF changed again.

Keep [#63](https://github.com/holmgr/unbound/issues/63) open. Run Standard on the PR merge revision. Repeat all six Full verification lanes and the four audits on the eventual main candidate. The [manual setup and engineering checks](#30-december-2026--integrated-mac-checkpoint) still apply.

## 30 December 2026 · M4 verification scope

The owner deferred live VoiceOver trials to [#56](https://github.com/holmgr/unbound/issues/56) while stabilizing the reader. Keeping them in the M4 checklist would postpone the release decision for the deferred usability work. Keep Full Keyboard Access, accessible controls, capture-free protected accessibility-state checks and all four automated accessibility audits. [#22](https://github.com/holmgr/unbound/issues/22) still blocks the decision for the remaining hardware, signing and participant evidence. The decision remains on hold.

## 30 December 2026 · Initial verification on main

**HOLD.** Started verification on clean main at `a20fda5e4f3edde3d0eb61ef5483df07f6d24f15` on Mac14,9, 32 GB, macOS 27.3 (26C62), Xcode 27.3 (27C47). The application, tests and verification scripts match the pre-merge checkpoint at `7644fcb`. Use the latest candidate revision for the final matrix.

| Check | Result |
| --- | --- |
| `scripts/verify core` | Passed all 1,218 Swift tests, 26 driver contracts and harness checks. |
| `scripts/verify app` | Passed Debug, DevRelease, UITest and raster builds, the isolated 15-second UITest launch, and local archive signature, capability and exclusion inspection. No Release launch. |
| Headless rehearsal | All 13 named scenarios passed. Discovery and schema returned version 1. The expected timeout exited 1 at step 2, seed 38, and the emitted replay matched. All four fixture generator controls passed. |
| `scripts/verify ui all` | Pending, exit 75. The session lacked an awake, unlocked console with an active display. No native case or audit ran. |
| `scripts/verify tls` | Pending, exit 2. The isolated fixture certificate and key were unavailable. |

Local logs are under `.build/M4/rc-a20fda5-*.log`. The rehearsal used synthetic profiles and injected authentication. Optimized and sanitizer lanes, hosted Full verification, attended release journeys, reference performance, provisioned signing and upgrade, and independent release review remain pending. The ad hoc archive check provides local packaging evidence.

## 30 December 2026 · Native verification on the unlocked desktop

Replayed the native lane on clean main at `a20fda5e4f3edde3d0eb61ef5483df07f6d24f15` on Mac14,9, macOS 27.3 (26C62), Xcode 27.3 (27C47), with an awake, unlocked console and an active display. The isolated UITest app survived the 15-second launch check. The ordinary stage reported 32 passes, one failure and zero skips. All four automated accessibility audits passed in their separate stage. Overall exit was 65. The passing cases include renewing file access, remembering and resuming in Light and Dark, quitting after closing a window, and deferring and explicitly accepting a replacement.

`LibraryTests/testLibraryKeyboardReturnFollowsTheDocumentAcrossReadingAndSorting` exceeded XCTest's 60-second allowance during the final reopen after changing the sort order. The full run and a focused rerun both reached this step at about 60 seconds and both exited 65. The reports identify a test execution timeout. Neither report identifies a failed reader assertion. Keep the native lane and the M4 decision open.

```sh
scripts/verify ui all
scripts/verify ui LibraryTests/testLibraryKeyboardReturnFollowsTheDocumentAcrossReadingAndSorting
```

Local result bundles are under `.build/WindowTests/Runs/tmpj5ou8gy2/` and `.build/WindowTests/Runs/tmpk8fa8_4k/`. Logs are `.build/M4/rc-a20fda5-ui-unlocked.log` and `.build/M4/rc-a20fda5-ui-keyboard-focused.log`. No test or timeout configuration changed during this replay.

## 30 December 2026 · Library keyboard test within the time budget

At `dcb9f9e5d26672b7141bf4779c9a0712100899d6`, the test checks immediately for existing elements before using the same bounded waits for asynchronous transitions. The full keyboard journey, assertions and 60-second allowance are unchanged. The earlier full and isolated runs both reproduced the timeout on main.

- The focused UI replay passed in 41.341 seconds. Full local `scripts/verify ui all` exited 0 with 33 ordinary cases and all four automated accessibility audits passed. The keyboard-return case took 42.822 seconds in the full run. The isolated UITest launch check passed.
- `scripts/test` exited 1. The eight Standard scenes passed. The rendering and core selections reported 140 and 156 issues respectively, including linked-PDF failures. The suite stopped before the complete driver contract. A narrow comparison covering `LinkedListTests`, `DirectTransferChoiceTests`, and the two scheduled and queued cases reproduced failures on both the fix and unchanged main `a20fda5`. Both controls reported address-in-use waits before publisher admission and missing initial GETs. Those observations match categories tracked in [#31](https://github.com/holmgr/unbound/issues/31) without establishing a cause for the wider failure.

Local fix logs are under `.build/M4/keyboard-appearance-*.log` in the fix checkout. The unchanged-main publisher control is `.build/M4/a20fda5-keyboard-fix-publisher-control.log` in the main checkout. Native verification passed locally at the fix revision. The broader M4 decision remains on hold.

## 31 December 2026 · M4 integration after PRs #120–123

**HOLD [#63](https://github.com/holmgr/unbound/issues/63).** Started from clean main at `e3cbdc6cd133d2e4b33205f49f9914fd7d39dbfd`. This includes the [publisher diagnostics](issue-31.md), [Find coverage](issue-34.md), [offline report](issue-37.md), [zoom](issue-13.md) and [navigation history](issue-36.md). GitHub lists [#38](issue-38.md) as closed and [#22](issue-22.md) as an open blocker. The [#114 study](issue-41.md) was retired. No milestone or release gate changed.

Mac14,9, M2 Pro, 32 GB, macOS 27.3 (26C62), Xcode 27.3 (27C47). `xcodebuild -checkFirstLaunchStatus` exited 0. Used the shared batch lock for builds and tests, the repository desktop lease for UI, temporary profiles and synthetic input only. No private captures. Local filtered test summaries are under `.build/M4/`.

**Baseline failure.** `scripts/test` exited 1. Eight scenes and 346 rendering tests passed. The 640 core tests reported 21 issues. The driver stage did not run. The filter reached its 12-report limit for address-in-use waits with a port. Affected locations included RevisionLeaseTests, SavedActivationTests, PublisherWithdrawalTests, WindowLinkTests, OnlineOpeningTests, DirectTransferChoiceTests, PublisherCheckTests and ScheduledPassTests. PublisherRequests also reported missing admissions and a missing update preparation GET. This overlapped the [#31](issue-31.md) loopback probe around 16:21 CET. Shared the observation with that investigation. Overlap alone cannot establish cause. Kept the original deadlines and admission checks. See `standard.log`.

### Findings and focused verification

An independent read-only review of `21dd0c1..e3cbdc6` found two navigation problems and recommended a protected accessibility probe. Follow-up review covered the fixes and identified the immediate reopen and Forward cases. All reproductions below used the merged app and fixture code.

- `2ccc79f` · Opening the scan from Find left Back unavailable and an earlier Forward branch intact. Both assertions failed. Record only the committed inspection, grouping it with matches in the same Find session. The cancellation and superseded viewport cases leave history alone. Five scene and 20 core tests passed.
- `7307cdb` and `ba04e07` · A first-character match low on a page was outside the visible PDF bounds initially and at 2.5×. The first fix aligned to the selected character. The reviewer's Forward case reproduced the hidden match after a round trip. Retain the match range only for the corresponding anchor in this opening's in-memory history. No text or query is stored. The extended selection passed 35 tests.
- `e827c87` · Before the idle alarm, retained Find elements still answered with search status, page number, query and individual characters. Guarding the field alone missed AppKit's cell. Replacing the cell after initialization lost keyboard focus. Let AppKit initialize the guarded cell and read status only for the current authorized Find. A separate failing dismissal and immediate reopening check led to a new field identity per focus. The broader check passed 46 tests before the identity fix. All four focused tests passed after it. Inspected six ordinary Light and Dark images from `scripts/ui preview find` under `.build/OrdinaryScene/86c29b67-519f-4cec-9de0-76b1eb457751/`. The wrapped match, both unavailable-text messages and the Original action fit at minimum width.
- `1cbda54` · The Standard selection control initially rejected the new protected case. All 11 controls passed after requiring it. `a765c15` adds three independent failure trials for the offline report and retry. The parameterized test and linked driver scenarios passed.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'WindowFindTests|PassageHistoryTests|PassageReturnTests|FindViewportTests|FindSceneTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PassageHistoryTests|WindowFindTests|OriginalReaderTests|PassageReturnTests|FindViewportTests|ReaderCanvasTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'privateFind|privateOfflineAvailability|FieldEditorTests|PrivatePresentationExpiryTests|PrivateReaderTests|privateLifecycle|PrivateLinkStatus'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'privateFind|keyboardFindTakesTheFieldEditor|ordinarySceneFindNavigates'
python3 Tests/Checks/standard.py
scripts/test-swift -Xswiftc -warnings-as-errors --filter libraryOfflineCheckKeepsTheVerifiedPin
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for name in reader-smoke passage-history private-lock linked-refresh cold-restart passage-resume
do
    .build/debug/unbound-driver run "$name" --json >/dev/null || exit 1
done
```

At `a765c151e3a51230db3155468f9eb3100a3a52ee`, `scripts/test` passed 9 scenes, 348 rendering and 641 core tests, 20 Python controls and 26 driver contracts without an address report. See `candidate-standard.log`. `python3 Tests/Checks/rehearsal.py` passed four controls. `scripts/verify app` passed Debug, DevRelease, UITest, 15-second isolated launch, fallback icon build, local Release archive inspection and all 17 profile, launch and archive controls. Release was never launched. See `fixtures.log` and `packaging.log`. `scripts/verify ui all` at baseline, during fixes and on this revision returned 75 before any native case or audit. The display preflight required an awake, unlocked console with an active display. No occlusion assessment or audit marker. `scripts/verify tls` returned 2 at baseline and here because the isolated certificate and key were unavailable.

## 31 December 2026 · Integrated retest and M4 decision

**HOLD.** Tested clean `0854465013010e0ff2a22cec1785affe3d6a2934` after the last two fixes on the Mac and toolchain above. The local ad hoc archive was version 0.1, build 1. Provisioned installation, first-time participants and hosted Full verification remain pending.

### Independent review and retests

A second independent review through `a765c15` found two defects. The reviewer rechecked both fixes at `0854465` by inspection with no further findings. Local retests follow.

- `716221d` · The first-character match and the page top shared an offset. Back, Forward and replacing the Forward branch failed three assertions. Distinguish those destinations when recording and traversing history. The 35-test reader selection above passed. See `same-red.log` and `same.log`.
- `0854465` · After locking, unlocking and starting another Find, an old inspection action could open a matching page number. Reproduced one failure. Bind the action to the original Find focus and reject a stale request. Three scenes and 21 core tests passed. After each fix, `reader-smoke`, `passage-history` and `private-lock` also passed. See `late-red.log` and `late.log`.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter originalZoomKeepsAFindMatch
scripts/test-swift -Xswiftc -warnings-as-errors --filter anOldFindAction
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'WindowFindTests|privateFind|ordinarySceneFindNavigates|PassageHistoryTests|FindViewportTests'
```

### Six synthetic rehearsals

The [rehearsal commands](../testing/rehearsal.md) and full core lane used fresh fixture profiles. The table combines driver, rendering and offscreen scene evidence. Participant understanding of edition and readiness, wrong turns and unassisted recovery remain unmeasured.

| Trial | Passed locally on this revision | Still pending |
| --- | --- | --- |
| 1 · Local | `reader-smoke`, `local-restart` and `passage-history`. The graphics warning test went from the page 2 match to Original on page 3 and returned to the exact visible selection and focus. Also exercised the match on page 3 in Dark. | Finder and keyboard operation, typography, gauge colors and physical zoom in the installed app. |
| 2 · Offline | `linked-refresh`, `cold-restart` and `passage-resume` covered pinning, restart after interrupted writes, stored bytes and position in Reader and Original. The Library report inspected the pin without another request. | Recognize readiness, quit the signed app, disconnect the isolated device and reopen in both views. |
| 3 · Updates | `linked-refresh`, `offline-version`, `passage-resume` and revision tests covered Later, per-window choice and rollback. Inserting a page moved offset 334 from page 2 to 3. Duplicate text yielded two choices and missing text required a decision. | Two live windows on controlled HTTPS, cancellation and participant choice for each edition. |
| 4 · Failed checks | Separate pinned trials for 404, interrupted PDF and HTML login retained the failure, verification date, offline eligibility, revision and passage. Conditional retry returned 304 and renewed verification at +120 seconds. Also exercised Cancel and Retry at minimum width. | Controlled HTTPS failures and unassisted recovery. The baseline address conflicts remain relevant to [#31](issue-31.md). |
| 5 · Private | `private-lock`, `private-removal`, ten simulated deactivations with two cancelled prompts, retained accessibility reads before alarm delivery and stale actions after reopening. Injected authentication, no captures. | Dark on hardware, next-frame cover, real prompts, offline resume, accessibility and removal on a disposable account. |
| 6 · Terminal | Discovery and schema v1, all 14 scenarios exited 0. The supplied 12 ms failure and its emitted replay both exited 1 with identical JSON, `timeout` at step 2 and seed 38. See `journey.log`. | Fresh worker on the eventual main revision and first-time operator observation. |

Inspected the ordinary Light and Dark previews from `scripts/ui preview find` and `scripts/ui preview reader`. All six Find images matched the previously inspected set byte for byte. The eight Reader images showed legible reading and recovery controls, including narrow windows. Local runs under `.build/OrdinaryScene/` were `ec82100b-03a1-4c93-b460-ae17cc7f8f25` and `a062082c-38dc-4ba1-ba10-0b08d54a31d0` respectively.

### Local verification on the same revision

Ran the six commands individually with the shared batch lock per command. Packaging overlapped offscreen checks. The repository desktop lease guarded launch and UI. Logs under `.build/M4/` use the lane names, with exit codes in `final-app.log` and `final-swift.log`.

| Command | Result |
| --- | --- |
| `scripts/verify core` | Passed in 393 s, strict lint and build, 60 Python controls, 1,247 Swift tests (253 scenes, 349 rendering, 642 core and 3 renderer comparisons), 26 driver contracts. |
| `scripts/verify app` | Passed in 243 s, all 17 controls, Debug, DevRelease, isolated UITest launch, raster fallback and local Release archive inspection. No Release launch. |
| `scripts/verify ui all` | Pending. Initial and repeat preflight exited 75. No awake, unlocked console with active display. No case started and occlusion could not be assessed. See `ui.log` and `native-retry.log`. |
| `scripts/verify release` | Passed in 457 s, all 1,247 Swift tests and 26 optimized driver contracts. Ordinary reader smoke reported zero leaks. |
| `scripts/verify address` | Passed in 464 s, 1,247 Swift tests. |
| `scripts/verify thread` | Passed in 495 s, 1,247 Swift tests. |

`scripts/verify ui accessibility` also exited 75 before any marker. Both Welcome audits, Open URL and Library with Continue Reading remain pending. See `audits.log`. `scripts/verify tls` exited 2 before testing because the isolated certificate and key were unavailable. See `tls.log`.

The four H01–H05 reports in `.build/Quality/` matched byte for byte. H01 and H02 had zero errors in 46 and 68 checks respectively. H03–H05 require manual scoring. H04 and H05 each recorded one warning. These are synthetic fixtures. Public survey holdouts stayed sealed.

### Standard and the repeated publisher failures

At 17:16–17:18 CET `scripts/test` exited 1. Nine scenes passed. Rendering reported 108 issues across 348 tests and core 158 across 642. Driver contracts did not run. Rendering exhausted the single 12-report limit with `address-in-use waiting port` at 158–485 µs. This left no capacity for core reports. `PublisherRequests.swift` recorded missing admissions with address waits and missing initial GETs. Two failures pointed to the new pinned trial declaration. See `test.log`.

The [#31 investigation](https://github.com/holmgr/unbound/pull/126) confirmed its probe ended at 16:21 CET and the checkout was idle during this recurrence. The performance lab reported no loopback traffic in its preceding measurement. The first path's port cannot establish a successful bind or identify the cause of each failure. Kept the transport, deadlines, retries, admission assertions and parallelism unchanged.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'libraryOfflineCheckKeepsTheVerifiedPin|PrivatePresentationExpiryTests|LinkUpdateActionsTests|SupersededLinkTests|ReaderRevisionTests|SavedReviewTests|ReaderReconnectTests|ReaderRetryConsentTests|PolicyRevocationTests|PublisherCheckTests'
scripts/test-swift --skip-build --filter libraryOfflineCheckKeepsTheVerifiedPin
scripts/test
```

The broader publisher filter failed with 97 issues in 98 rendering tests, 112 issues in 25 core tests and 12 more address reports. Three reports pointed to the pinned trial declaration. The isolated pinned test then passed all variants. See `publisher-retest.log` and `pin-recheck.log`. The unchanged Standard rerun at 17:19–17:22 CET passed nine scenes and 642 core tests. Rendering still reported 71 issues and another 12 address waits. See `standard-retest.log`. A separate [#127](https://github.com/holmgr/unbound/pull/127) Standard run reported similar waits during the overlapping retests.

After the other run finished, repeated `scripts/test` unchanged at 17:26–17:28 CET on clean `0854465`. Passed 20 Python controls, 999 Swift tests (9 scenes, 348 rendering, 642 core) and 26 driver contracts without an address report. See `standard-separated.log`. This pass does not resolve the failures or establish that overlapping runs caused them.

### Release gates and next revision

The [M0–M4 tracker](../../PROGRESS.md) remains current. [#22](https://github.com/holmgr/unbound/issues/22) remains an open blocker. Only live VoiceOver is deferred to [#56](https://github.com/holmgr/unbound/issues/56).

- **M0–M1.** Archive and synthetic corpus checks leave installed icon, protected rendering and storage, [human fidelity](issue-12.md), progressive rendering and reference memory pending. On a 32 GB Mac, [#124](https://github.com/holmgr/unbound/issues/124) reported rising median memory after close across groups of five on the second local TextKit run and both local WebKit runs. A low peak does not clear the growth gate. Diagnose with Instruments and repeat on the reference 16 GB Mac, including protected and signed runs. Renderer decision 005 remains open.
- **M2–M3.** Retest automatic passage resume, system file grants, authentication, Keychain and private removal on hardware. Finish controlled HTTPS and signed offline trials, including changed revisions, rollback and the [publisher reliability investigation](issue-31.md).
- **M4.** Require the [owner trials](issue-22.md) on macOS 14 and current macOS, signed installation, Gatekeeper and upgrade, first-time participants, real Finder and Safari drops, Full Keyboard Access, accessible controls, Increase Contrast, Reduce Motion and appearance transitions. Complete [native and audit coverage](issue-5.md) and obtain independent release review on the final candidate.

Run Standard on the PR merge revision. After any later merge, including extraction, publisher fixtures or performance work, identify the new main SHA and repeat Standard, all six lanes, all four audits and the six journeys. Recheck affected corpus, memory, HTTPS, hardware and participant results against that SHA. Hosted Full verification on that exact main revision still requires a separately authorized dispatch. No hosted dispatch, distribution or release decision change here.

## 1 January 2027 · M4 · Keyboard return from Offline Availability

**Baseline** · Clean main `5a2e4aef30c299a61e99a18b8b90f94928fb3fd4`, Mac14,9, M2 Pro, 32 GB, macOS 27.3 (26C62), Xcode 27.3 (27C47). Local ad hoc builds, isolated UITest identity, ordinary synthetic windows. The display preflight passed. No fresh boot or independent occlusion observation. Used the shared batch lock for builds and tests. Log names below are relative to ignored `.build/m4/`. No private captures.

- `scripts/verify ui` failed. `xcrun xcresulttool get test-results summary --path` on the two bundles in `.build/WindowTests/Runs/tmp4alwklmc/` confirmed 36/37 ordinary passes and 4/4 audits. The empty Library test missed the report (`ui.log`). Standard separately completed 9 scenes, 349 rendering, 648 core and 26 driver contracts (`standard.log`). The temporary diagnostic was added during Standard, which does not exercise XCUITest.
- Used `scripts/verify ui LibraryTests/testOfflineAvailabilityShowsEmptyPinsAndReturnsToLibrary` throughout. A temporary assertion confirmed that three Tabs from Search and Space selected Linked PDFs (`probe.log`). A wide empty window retains four sidebar filters before Open PDF and Open URL. Accounting for them reached the report. The macOS static text exposed its message through value and an empty label (`focused.log`). With both test corrections, Space after Escape still failed to reopen the report in Light and Dark (`red.log`).
- `eae7b59` checks the live return intent and focus before the reattached toolbar Done button requests first responder. Kept the session guards, keyboard activation, exact message and second opening. The same test passed both appearances (`green.log`). Independent read-only review found no further defect. Only the displayed wide layout exercised this native path. Inspected the ordinary Light and Dark set from `scripts/ui preview library` at 480, 880 and 1200 points, including recovery and the compact selection outline with and without toolbar. No apparent clipping of the offline action. These previews do not establish narrow keyboard behavior.
- Integrated [#130](https://github.com/holmgr/unbound/pull/130) at `aa03d17346739a591539e18ccf83921c22430d25`. `scripts/verify ui all` exited 65. The launch monitor, Library regression and all four audits passed. Ordinary summary in `.build/WindowTests/Runs/tmpotskb0x8/` showed 35/37 passes. Three ⌘W events did not close every window. The first event took over ten seconds to return to the idle wait. Settings exceeded one minute during the second launch, before the next welcome assertion (`native.log`). Neither was an in-audit timeout. Unchanged `scripts/verify ui FileEventTests/testOpeningMultiplePDFsKeepsTheExistingReader` and `scripts/verify ui WelcomeTests/testNativeSettingsKeyboardShortcut` passed separately in 11 and 13 seconds (`close.log`, `settings.log`). Cause unresolved. No deadline or assertion changes. Keep the integrated failures alongside the focused controls.

## 1 January 2027 · M4 · Integrated decision after the research merges

**HOLD on `cdd228d828f7a37d2bccc27aee3998b037368475`.** Includes main `48db97945b4c54c410a67ff246bd6ad3879ce37b` through [#131](https://github.com/holmgr/unbound/pull/131). Both parallel merges added only research and evidence. The candidate adds the focus fix and regression test. The [tracker](../../PROGRESS.md) remains on HOLD. Keep [#63](https://github.com/holmgr/unbound/issues/63) open. Same environment and log directory as above. Version 0.1 build 1.

### Six journeys on the integrated revision

Ran the [rehearsal commands](../testing/rehearsal.md) with the pinned developer directory, fresh synthetic profiles and no external network. Combined driver results (`journey.log`) with core and the ordinary native run below. `python3 Tests/Checks/rehearsal.py` passed four controls. No first-time observers, coaching results or participant judgments.

| Trial | Observed locally | Pending |
| --- | --- | --- |
| 1 · Local | Reader smoke, local restart and passage history passed. Native keyboard Find and switching between diagram and reading passed. The warning scene checked the restored selection. | Human reading order, gauge colors, real drops and signed system grants. |
| 2 · Offline | Pin, stored bytes, process recovery and automatic passage resume in both views passed. Native empty-pin report reopened with Space after Escape. | Recognize readiness, disconnect and reopen the signed app in both views. |
| 3 · Updates | Linked refresh, offline version and passage resume plus revision tests exercised Later, window isolation, rollback and inserted, duplicate and missing passages. | Two live windows on controlled HTTPS, cancellation and unassisted recovery. |
| 4 · Failures | Separate pinned 404, interrupted and HTML trials retained the verified copy and passage, then renewed verification on conditional retry. Dark URL entry failed in the full native run. | Publisher preview reliability, trusted transport and human recognition of the active edition and retry. |
| 5 · Private | Private lock and removal, protected accessibility-state tests and ten simulated deactivations with two cancelled prompts passed. Injected authentication. | Hardware prompts, next-frame cover, real offline resume and removal in a disposable login. |
| 6 · Terminal | Discovery, schema and all 14 scenarios exited 0. The supplied failure and its emitted replay both exited 1 with matching JSON, timeout at step 2 after 12 ms and seed 38. | Clean hosted worker and first-time operator. |

### Local lanes on the integrated revision

Ran each lane separately with exclusive batch access. `scripts/test` passed 21 Python checks, Debug, 9 scenes, 349 rendering, 648 core and 26 driver contracts (`final-test.log`).

| Command | Result |
| --- | --- |
| `scripts/verify core` | Passed lint, build, 62 Python checks, 1,254 Swift tests (253 scenes, 350 rendering, 648 core and 3 comparisons) and 26 driver contracts. |
| `scripts/verify app` | Passed 17 controls, Debug, DevRelease, isolated UITest launch, raster fallback and Release archive inspection. Never launched Release. |
| `scripts/verify ui all` | Failed, exit 65. Launch monitor passed. 36/37 ordinary cases passed including the three earlier failures. All four audits passed. See `integrated.log` and `.build/WindowTests/Runs/tmpzkr7xa1u/`. |
| `scripts/verify release` | Passed 1,254 optimized tests and 26 driver contracts. Ordinary reader smoke reported zero leaks. |
| `scripts/verify address` | Passed 1,254 tests. |
| `scripts/verify thread` | Passed 1,254 tests. |

**Native follow-through.** Dark Open URL showed the expected HTTPS guidance. XCTest took 21.44 seconds between synthesizing the replacement URL and waiting for idle. The publisher was absent at the four-second deadline (`LinkEntryTests.swift:97`). Unchanged `scripts/verify ui LinkEntryTests/testOpenURLShortcutAndValidationInDarkMode` passed separately in 19.4 seconds, with 1.28 seconds for that input interval (`url.log`). Timing does not establish what reached the field. At recurrence, check focus and whether the synthetic address matches before diagnosing validation. Preserve the deadlines. Require a complete native pass on the next candidate.

[Audit investigation #5](issue-5.md) stays open. Welcome, Welcome hover, Open URL and Library with Continue Reading completed in all three integrated attempts. No −56 observed. The earlier Settings restart did not occur inside an audit. Still need a fresh-boot Welcome trial and evidence of the intermittent cause. Only live VoiceOver is deferred to [#56](https://github.com/holmgr/unbound/issues/56).

**Publisher follow-through.** Reused the [#31 selection](issue-31.md) with `scripts/test-swift -Xswiftc -warnings-as-errors --filter "$selection"` and `scripts/test-swift --skip-build --no-parallel --filter "$selection"`. All 95 passed in 17.407 and 20.727 seconds respectively (`parallel.log`, `serial.log`). No address-in-use report. Independent review of #129 confirmed the explicit source binding is fixture-only. #31 closed with the underlying allocation behavior unresolved. Preserve the first missed GET and client state on recurrence. [#114](https://github.com/holmgr/unbound/issues/114) was retired by #118, with no replacement quota.

### M0–M4 evidence and remaining gates

- **Fidelity.** `shasum .build/Quality/*` matched across core, release and both sanitizers. H01 and H02 had zero errors in 46 and 68 checks. H03–H05 still need manual assessment. H04 and H05 each recorded one warning. Keep [#12](issue-12.md) open for human review. No public downloads or reserved survey cases.
- **Protection and transport.** `scripts/render-lab protected` passed including the sentinel, lock, termination and reopen controls (`final-protected.log`). `scripts/verify tls` exited 2 before testing without isolated credentials (`final-tls.log`). No changes to trust or signing.
- **Storage.** `scripts/render-lab storage` passed lock, staging, rename, commit and large-file cases. `scripts/render-lab network` passed lock, staging and committed recovery (`storage.log`, `network.log`). These are isolated sandbox trials.
- **Performance.** Ran `scripts/render-lab` separately with `read-memory`, `memory`, `viewport`, `benchmark` and `traverse` (matching log names). Cached extraction peaked at 110.89 MB. In both appearances, 20 viewport samples each showed at most 0.008 pt line displacement. Across both engines and appearances, worst first-content p95 was 112.75 ms local and 116.24 ms cached, with 20 samples per case. Traversal passed with worst p95 of 84.13 ms draw, 62.45 ms page down and 13.54 ms Find. These warm lab timings exclude startup and visible compositing.
- **Failed memory gate.** `scripts/render-lab memory` exited 1. Over 20 illustrated opens per pair, TextKit local rose across every five-close median (162.481, 165.397, 165.545, 165.627 MB). Peaks in MB were 355.39 local and 392.95 cached for TextKit, 360.14 and 359.63 for WebKit excluding helpers. No other series rose in every group. The [#124 investigation](issue-124.md) closed without allocation attribution. Compare retained Original objects and Reader-only generations in Instruments on an authorized profiling Mac. Growth alone does not establish a leak. Keep renderer decision 005, combined helper totals, visible scrolling, protected and signed runs on the 16 GB reference Mac pending.
- **Owner and release.** [#22](issue-22.md) remains open for signing, installed icon, Gatekeeper, clean install and upgrade on macOS 14 and current macOS, Keychain, real authentication, protected rendering, Full Keyboard Access, accessible controls, Increase Contrast, Reduce Motion, appearance transitions, Finder and Safari drops and participant trials. Earlier component reviews and this keyboard review do not certify a later release SHA.

Self-review against main found no dependency, entitlement, persistence or transport changes. Require Standard on the PR merge revision. After any merge, identify the new main SHA and repeat Standard, all six lanes, four audits, journeys and affected release trials. Hosted Full on that exact SHA requires separate authorization. No dispatch, release or distribution.

Independent read-only review of the cumulative diff against `48db979`, including this evidence, found no actionable issue. The reviewer confirmed the keyboard assertions, the wide-layout limitation and the outstanding native and memory failures. No changes requested.

### 1 January 2027 · M4 · Open URL keyboard validation

Base `e5d4720`, hosted coverage `2d361db`, native diagnostics `1d517ea`. Mac14,9, macOS 27.3 (26C62), Xcode 27.3 (27C47). The shared verification lock serialized batches and the repository desktop lease guarded native input. Evidence below refers to ignored local logs under `.build/`.

- `scripts/verify ui LinkEntryTests/testOpenURLShortcutAndValidationInDarkMode` initially exited 75 at display preflight. After the desktop became available, an unchanged export of `e5d4720` passed in 40.942 s (`baseline-retry.log`). The shortcut took 10.60 s from event synthesis to the next idle wait, the replacement 1.71 s. The previous missing publisher did not recur.
- `scripts/test-swift -Xswiftc -warnings-as-errors --filter linkEntryKeepsFocusAndPreviewsTheCorrectedAddress` and the same command with `--filter linkEntryIsLocalUntilConfirmedAndUsesTheScopeOfTheActiveReader` each passed one test (`correction.log`, `hosted.log`). The new Light and Dark scene exercises AppKit Return, checks that the address editor remains first responder after HTTPS guidance, then uses Select All and verifies the editor and draft before checking the publisher. This isolates local validation from system event synthesis.
- `scripts/verify ui LinkEntryTests` exited 75 at preflight. `xcodebuild -quiet -project Unbound.xcodeproj -scheme Unbound -destination platform=macOS,arch=arm64 -configuration UITest -derivedDataPath .build/WindowTests build-for-testing -testPlan Ordinary` passed. `scripts/test` passed 9 selected scenes, 349 and 648 Swift tests and 26 driver contracts (`standard.log`). The new scene was run separately.
- `scripts/verify ui all` then passed all 37 ordinary cases and four audits, including Welcome, hover, Open URL and Library (`all-ui.log`, `WindowTests/Runs/tmpoftv4qbw/`). Dark passed in 20.218 s, Light in 21.615 s. Dark replacement synthesis to idle wait took 1.35 s. Field-targeted typing requires keyboard focus without clicking. Exact input checks use fixed failure messages and replacement inspection consumes part of the four-second publisher budget.

Self-review and independent read-only review of the two test files found no actionable issue. No production change. The earlier 21.44 s interval does not establish what reached the field or explain the missing publisher. On recurrence, separate focus, input mismatch, inspection delay and missing preview using the new failure sites. Keep #63 open and M4 on hold. Repeat integrated verification on the eventual candidate. The memory gate, exact-SHA Full verification, signing, hardware, human and other release checks above remain separate.
