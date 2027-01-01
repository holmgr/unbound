# M3/M4 · Linked PDF failure isolation

## 29 December 2026 · Unmodified baseline

[Issue 31](https://github.com/holmgr/unbound/issues/31) under [the Mac release decision](https://github.com/holmgr/unbound/issues/63). Clean `d5630c8`, Mac14,9 arm64, 32 GB, macOS 27.3 (26C62), Xcode 27.3 (27C47), Swift 6.4.4. Other checkouts were active. The [PR 30 core job](https://github.com/holmgr/unbound/actions/runs/51986739031/job/160735532706) reported 115 issues in 427 core tests. Its separate scene failures in FileEventTests are outside this investigation. The original filter and oldest-first test match the [PR 30 comparison](https://github.com/holmgr/unbound/blob/1c2a4dddea5b196a480fcd2381aa056d2770d058/docs/progress/pr-30.md).

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
selection='PublisherCheckTests|SavedUpdateTests|ScheduledPassTests|ReturningPublisherTests|ApprovedLinkTests|ValidatedViewTests|FirstLinkViewTests|NetworkRefreshTests|LinkedOpenTests|WindowLinkTests|OnlineOpeningTests|PolicyRevocationTests|SavedActivationTests|UpdatePreferenceTests|NetworkOpenTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter scheduledPassCatchesUpOldestFirstAndKeepsGoingAfterA404
scripts/test-swift -Xswiftc -warnings-as-errors --filter "$selection"
scripts/test-swift -Xswiftc -warnings-as-errors --no-parallel --filter "$selection"
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'cancellingOneCheckUnsubscribesWithoutInterruptingTheOther|overlappingApprovedViewsReuseOnlyWhatTheWinnerAllows|removingALinkOrDownloadCancelsAManualCheckBeforeTheNextRequest'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'removingADownloadInvalidatesChecksQueuedInAnotherStore|approvedNoCacheEntryValidatesEachReuseAndNoStoreNeverRegisters|savedActivationValidatesOnlyTheConsentAndKeepsTheOldCoordinates'
```

- **Passed** · Oldest-first alone, 1 in 0.212 s.
- **Failed** · Parallel selection, 77 in 16.007 s with four issues at PublisherCheckTests.swift lines 92 and 708 and ApprovedLinkTests.swift line 189 twice. These are declarations. The throwing steps and request counts are unknown.
- **Passed** · Serial selection, 77 in 25.058 s. Both focused groups passed, three tests in 0.583 s and three in 0.625 s. The second group covers the separate overlapping `scripts/test` failures reported at PublisherCheckTests.swift line 674, ApprovedLinkTests.swift line 41 and SavedActivationTests.swift line 7.
- **Next** · Distinguish missed admission, transport failure, delayed processing and commit results before considering any behavioral change. Keep request counts, deadlines, concurrency and policy checks intact. Filtered results under `.build/issue-31/baseline-*.log`. Candidate verification and hosted core pending. No UI, hardware or release activity.

## 29 December 2026 · Event isolation on bcdc323

Used disposable probes around the same 77 tests. Observed entry before and after the existing library trait, listener readiness, routing, socket construction, admission, GET receipt, scripted response category and local send completion. Sampled the shared store executor with an empty isolated actor method at 50 ms intervals. Elapsed milliseconds include scheduling delay. Each trial kept at most 90 fixed events with numeric times. No request values or error descriptions. The probes add scheduling overhead. Removed them and confirmed a clean diff before implementing diagnostics.

- **Passed** · Repeated the first three commands above with probes. Oldest-first took 0.184 s. Parallel and serial took 12.699 and 17.566 s. Both observed 318 GETs across 157 disk-backed parameter cases plus one case without a library. Observed peak admitted cases 12 and 1, maximum sampled store delays 93 and 32 ms. Up to 12,377 ms of waiting **before** admission in parallel was outside the in-case three-second waits. Both scheduled checks ran after the three seed requests, selected the oldest first, recorded the 404 and kept the old default when publishing the second candidate.
- **Passed** · Overlapped `scripts/test-swift --skip-build --filter '^UnboundCoreTests\.'` with `scripts/test-swift --skip-build --filter "$selection"` using a separate `--scratch-path` with cloned products. 435 and 77 passed. Four staggered copies of the selection each passed 77 in 26.309, 27.402, 26.867 and 24.739 s. Each admitted at most 12 and received 318 GETs. Maximum sampled store wait was 192 ms. Another pair of selections overlapped two invocations of the standard Swift filter from `scripts/standard.py` with its existing slow-case exclusion. Both selections and both 4 + 153 + 435 invocations passed. The mixed probe files combined three processes, so do not infer per-process timings from them. A separate `(ulimit -n 256; scripts/test-swift --skip-build --filter "$selection")` passed 77 in 15.029 s.
- **Passed** · `scripts/test-swift -Xswiftc -warnings-as-errors --filter PublisherCadence` ran four disposable parameterized tests calling the original functions, 120 oldest-first, 48 cancellation, 48 removal and 72 overlapping approval trials. All 848 GETs arrived. Overlapping three of these fixed samples with one 77-test selection also passed. A few send callbacks failed **after** a received 404 or cancellation. Local send completion cannot establish what the client observed.
- **Failed as intended** · `scripts/test-swift -Xswiftc -warnings-as-errors --no-parallel --filter diagnosticPass` ran six disposable variants with the original assertions. Rejecting only the first scheduled route as offline before socket creation reproduced all four assertions at original lines 68, 70, 72 and 74. Both attempts were recorded. The second document made the only GET and consumed the first 404. Rejecting only the second route failed three assertions, as did making the second document fresh. The latter left its attempt time unchanged. Returning a 500 first or forcing SQLite full after the second reservation each failed just one assertion. Unmodified control passed. Total 12 issues.
- **Open** · The first missing GET is sufficient to explain the old pattern. Neither the old serial log nor the new uninstrumented parallel failures identify a cause. No evidence yet for changing production, admission or deadlines. Keep a way to distinguish the first failed boundary on recurrence. Ignored local evidence under `.build/issue-31/` includes filtered logs, fixed event samples, `instrument.py`, `controls.py`, `paired.py` and `stats.py`. Hosted checks remain pending.

## 29 December 2026 · M3/M4 · Bounded failure evidence through a0c0f26

Same host and environment. Used the original deadlines, two concurrent checks, 12 library slots and eight listener slots. No retry, request, response or policy changes. The implementation affects the local publisher fixture and linked PDF tests only. Removed the fault injections before each intact run.

- `d3668b3` · **Failed then passed** · The received request count alone failed three dispatch and admission assertions. The fixture now reads five integer counters under its existing lock. A discarded route followed by a real 404 produced two routes, one connection, one admission, zero refusals and one GET. The snapshot excluded a synthetic query marker. The focused set passed 16. A separate control kept eight connections open and saw the ninth refused with eight GETs.
- `10b41be` · **Failed as intended** · Seven variants of oldest-first had 16 issues before the added checks and 30 afterwards, including the original failures. The intact variant passed. The two ways of losing the first GET now point to different locations before the second dispatch. The added assertions check the virtual ages, initial due order, first validator, both stored attempt times and verification outcomes. The focused set passed 26.
- `d238b2b` · **Failed as intended** · Two unreachable checkpoints reported only the test declarations after 3.002 s. Repeating them reported the exact waits as well after 3.005 s. The same timeout is still thrown. The focused set passed 21.
- `a0c0f26` · **Failed as intended** · In 11 tests spanning the baseline, the separate overlapping run, [issue 41](https://github.com/holmgr/unbound/issues/41) and the old hosted job, forced an offline error after routing and before connection creation. The first run had 145 issues with no stage information. The second had 186, including exactly 41 additional markers for that boundary and none for other stages. Intact focused set passed 40.
- **Failed as intended** · Two disposable tests checked every category twice per listener. Exactly five issues survived, one at each recording site in [PublisherRequests.swift](../../Tests/UnboundCoreTests/PublisherRequests.swift). At `a0c0f26`, line 20 means refused, 22 admitted without a GET, 24 created without admission, 26 routed without creation and 28 no further route. These are aggregate observations at the checkpoint. They cannot assign identities to simultaneous requests or establish the reason for an interrupted transfer.
- **Passed** · All six filter checks and a synthetic marker replay covering both streams, paths, query strings and diagnostic text. The existing filter preserved only known source locations, counts, summary timing and exit status 17. Elapsed times from probe creation to observation are capped at 999,999 ms in fixed-category comments and withheld by the filter. No changes to the filter or CI.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LocalPublisherTests|PublisherSocketTests|HTTPStreamTests|BoundLoadTests|scheduledPassCatchesUpOldestFirstAndKeepsGoingAfterA404'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ScheduledPassTests|RefreshScheduleTests|PublisherCheckTests|LocalPublisherTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PublisherCheckTests|ApprovedLinkTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PublisherCheckTests|ApprovedLinkTests|SavedActivationTests|NetworkRefreshTests|PolicyRevocationTests|ScheduledPassTests|LocalPublisherTests'
python3 Tests/Checks/test_output.py
# Disposable controls only, with the corresponding local probes installed
scripts/test-swift -Xswiftc -warnings-as-errors --no-parallel --filter diagnosticPass
scripts/test-swift -Xswiftc -warnings-as-errors --filter CheckpointDeadlineControl
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'removingADownloadInvalidatesChecksQueuedInAnotherStore|approvedNoCacheEntryValidatesEachReuseAndNoStoreNeverRegisters|savedActivationValidatesOnlyTheConsentAndKeepsTheOldCoordinates|cancellingOneCheckUnsubscribesWithoutInterruptingTheOther|overlappingApprovedViewsReuseOnlyWhatTheWinnerAllows|removingALinkOrDownloadCancelsAManualCheckBeforeTheNextRequest|checksUseTwoSlotsAndValidateQueuedPreferencesAtDispatch|removingADownloadInvalidatesAnOlderForegroundRequestWaitingInAnotherStore|switchingOffAutomaticUpdatesInAnotherStoreInterruptsAnIdleConnection|failuresRecordAnAttemptWithoutAnyChangeToTheSavedCopyOrVerificationDate|aBusyPolicyRecordCannotDiscardARestrictionWhenFinishingACheck'
scripts/test-swift -Xswiftc -warnings-as-errors --no-parallel --filter publisherStage
python3 .build/issue-31/markers.py
```

Local, ignored evidence under `.build/issue-31/` includes `red-trace.log`, `fixture-*.log`, `diagnostic-boundary-*.log`, `scheduled-ready.log`, `deadline-*.log`, `refusal-sites-*.log` and `stage-limit-controls.log`. Probe sources include `isolator.py`, `timeouts.py`, `refuse.py` and `PublisherStageProbe.swift.probe`.

## 29 December 2026 · M3/M4 · Candidate a0c0f26

Reused `selection`, `DEVELOPER_DIR` and the isolated, parallel and serial commands at the top of this file, in that order. Then ran the following checks.

```sh
scripts/verify core
scripts/test
scripts/test-swift --scratch-path .build/sanitizer-thread --sanitize thread --filter "$selection|LocalPublisherTests"
```

- **Passed** · Oldest-first alone in 0.278 s, 77 parallel in 13.861 s and 77 serial in 17.496 s.
- **Passed** · Local core exited 0 with 757 Swift tests (164 + 154 + 436 + 3), 24 driver tests, 59 repository checks, all five held-out counts, Markdown, formatting and the warnings-as-errors build. The new fixture test accounts for one additional test outside the original 77.
- **Passed** · Standard exited 0 with the Debug build, 593 Swift tests (4 + 153 + 436), driver discovery and scenario replay.
- **Passed** · Focused Thread Sanitizer selection, all 79 tests in 11.848 s.
- **Reviewed** · Cumulative diff from `d5630c8` limited to the fixture, linked PDF tests and this log. Filtered results in `.build/issue-31/candidate-*.log` and anonymized corpus counts in `.build/Quality/`. Desktop, hardware and release checks were out of scope for these fixture diagnostics.
- **Pending** · Hosted core on the candidate requires an authorized GitHub run. No push or hosted run in this investigation. The original cause remains open. On the next failure, compare the earliest checkpoint and request counts with the stored attempt and verification results before inferring a transport or storage problem. Keep the existing gates and production behavior. Issues [23](https://github.com/holmgr/unbound/issues/23) and [5](https://github.com/holmgr/unbound/issues/5) remain separate.

## 29 December 2026 · M4 integration

Replayed the fixture changes on the integration branch through `a4d23f6`. Same Mac and Xcode as [the M4 baseline](issue-63.md#29-december-2026--m4-baseline). Controlled loopback only. Added the saved-update recovery case already present on the integration branch to the prior selection.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter scheduledPassCatchesUpOldestFirstAndKeepsGoingAfterA404
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PublisherCheckTests|SavedUpdateTests|ScheduledPassTests|ReturningPublisherTests|ApprovedLinkTests|ValidatedViewTests|FirstLinkViewTests|NetworkRefreshTests|LinkedOpenTests|WindowLinkTests|OnlineOpeningTests|PolicyRevocationTests|SavedActivationTests|UpdatePreferenceTests|NetworkOpenTests'
scripts/test-swift -Xswiftc -warnings-as-errors --no-parallel --filter 'PublisherCheckTests|SavedUpdateTests|ScheduledPassTests|ReturningPublisherTests|ApprovedLinkTests|ValidatedViewTests|FirstLinkViewTests|NetworkRefreshTests|LinkedOpenTests|WindowLinkTests|OnlineOpeningTests|PolicyRevocationTests|SavedActivationTests|UpdatePreferenceTests|NetworkOpenTests'
python3 Tests/Checks/test_output.py
```

**Passed.** One oldest-first check in 0.219 s. All 78 in 13.756 s parallel and 21.817 s serial. All six output-filter checks passed. The checkout-local filtered log is `.build/M4/linked-integration.log`.

**Pending.** No new failing checkpoint to explain the earlier missing GET. Keep the investigation open for the full integrated tests and a hosted result. The production refresh policy is unchanged by the fixture work.

## 29 December 2026 · Connection creation without publisher admission

**Reproduced.** Same Mac and controlled publishers as the [M4 integration](issue-63.md). While testing the queued consent change on `61904e2` with the implementation now in `9b137b4`, the following parallel selection failed on this host. Other isolated builds were active.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PublisherCheckTests|SavedActivationTests|SavedUpdateTests|ValidatedViewTests|ReaderReconnectTests|SavedReviewTests|FirstLinkViewTests|ApprovedLinkTests|OnlineOpeningTests|RevisionActivationTests|ReaderRevisionTests|WindowLinkTests|PolicyRevocationTests'
scripts/test-swift --skip-build --no-parallel --filter queuedViewRechecksTheReadersDecision
scripts/test-swift --skip-build --filter 'PublisherCheckTests|SavedActivationTests|SavedUpdateTests|ValidatedViewTests|ReaderReconnectTests|SavedReviewTests|FirstLinkViewTests|ApprovedLinkTests|OnlineOpeningTests|RevisionActivationTests|ReaderRevisionTests|WindowLinkTests|PolicyRevocationTests'
```

**Failed.** The first selection reported 27 issues across 41 rendering tests and 136 issues across 58 core tests. All 20 diagnostic reports came from `PublisherRequests.swift:24`. At these checkpoints the fixture had observed more client connection creations than listener admissions. This narrows the observed boundary. It cannot explain every assertion, identify an individual connection or determine why admission was missing. Two immediate parallel reruns of the new queued check also failed with two issues each. The single serial run passed. Kept filtered logs in `.build/M4/queue-verified.log`, `queue-verified-only.log`, `queue-verified-serial.log` (despite its name, a parallel run with LocalPublisherTests) and `queue-serial.log`.

**Passed on repeat.** Added the moved-position control and request checkpoints to the new queued test. All 99 tests passed with unchanged production transport, eligibility, timeouts and parallel execution in `.build/M4/queue-parallel-2.log`. Requested a separate investigation of the new evidence. Keep the cause and hosted result open.

## 29 December 2026 · M4 client startup and admission

**Investigation candidate `bad42b1`.** Same Mac and controlled publishers. No production transport, policy, listener concurrency, timeout or request-count changes. Local filtered output only.

- **Failed controls.** Four deliberately different startup failures all led to the previous line 24 signal. The isolated follow-up observed 1,308 ordinary synthetic connections across 558 listeners including overlap. Every one reached the publisher. This does not explain the original failures.
- **Passed controls.** The fixture now counts each connection’s first path callback, including whether that initial path was unsatisfied. The three observations in `PublisherRequests.swift` separated 32 deliberately injected misses as expected. Line 36 had no extra path callback when the permit was revoked before startup. Line 38 saw an unsatisfied initial path with `ENETDOWN`. Line 40 saw a path without admission for both `EADDRINUSE` and a preparation timeout. These aggregate counts describe each listener. Do not assign a cause to a future line 40 without a separate client-state observation.
- **Passed locally.** The isolated worker also passed 25 Thread Sanitizer tests. On integration 45 rendering and 69 core checks passed in both parallel and serial execution. All six output-filter tests and all six linked driver scenarios passed. The baseline filter now selects 80 tests. Its oldest-first control passed in 0.232 s, parallel in 15.428 s and serial in 16.606 s.
- **Core.** Passed locally. The four Swift test groups passed 178, 176, 463 and 3 tests (820 total), then 24 driver checks, 14 measurement checks and six filtering checks passed. Corpus counts in `.build/Quality/20261229T193930Z-core-x7fi25vc.txt`. Counts do not replace manual fidelity review.
- **Pending.** No new hosted core run for this local revision. The original cause remains open. On recurrence, retain the first anonymous location and timing before interpreting later assertions. Never attach raw logs, addresses or document data.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
selection='PublisherCheckTests|SavedActivationTests|SavedUpdateTests|ValidatedViewTests|ReaderReconnectTests|SavedReviewTests|FirstLinkViewTests|ApprovedLinkTests|OnlineOpeningTests|RevisionActivationTests|ReaderRevisionTests|WindowLinkTests|PolicyRevocationTests|LocalPublisherTests|ScheduledPassTests|NetworkRefreshTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter "$selection"
scripts/test-swift -Xswiftc -warnings-as-errors --no-parallel --filter "$selection"
python3 Tests/Checks/test_output.py
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in linked-refresh linked-storage linked-online offline-version policy-restart linked-schedule
do
  .build/debug/unbound-driver run "$scenario" --json
done
# Repeat the oldest-first case and first two selection commands from the unmodified baseline above.
scripts/verify core
```

Staged diff and strict Swift format checks passed. Ignored local evidence under `.build/M4/` in `publisher-path.log`, `publisher-path-driver.log`, `publisher-path-baseline.log` and `publisher-path-core.log`.

## 29 December 2026 · M4 client path without admission

At `e424ed6` plus the passage-only changes committed as `49502f7` on the same Mac. No overlapping integration build or known worker builds on either parallel run. The two unchanged selections and their controls used synthetic loopback only.

- **Failed twice.** The 26 scene cases passed each time. The 62 rendering cases reported 17 issues then 31. The 75 core cases reported seven issues then four. Each run recorded one missing request at [PublisherRequests.swift line 40](../../Tests/UnboundCoreTests/PublisherRequests.swift). The listener had more initial path callbacks than admissions, no observed unsatisfied initial path and no recorded rejection. The filtered log kept the location, not the elapsed milliseconds or underlying connection state. The aggregate counters cannot associate each missing request with a specific client. No assertion named passage matching. Neither result clears the release gate.
- **Passed controls between runs.** 44 local cases, the oldest-first case (0.179 s), six driver scenarios and 83 serial tests covering every implicated suite plus passage context. Same products and deadlines. These controls narrow the failure, without establishing a cause or ruling out a production problem.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
selection='PassageContextTests|PassageTests|RevisionMappingTests|RevisionActivationTests|RevisionChoiceTests|SavedActivationTests|RollbackTests|LocalReplacementTests|RememberedReplacementTests|SavedReplacementTests|BookmarkVisitTests|PersonalBookmarkTests|WindowBookmarksTests|ReaderRevisionTests|ReaderBookmarkTests|ordinarySceneBookmarksAskBeforeChoosingAnUnresolvedPassage|DetachedRevisionTests|RevisionLeaseTests|SavedUpdateTests|SavedReviewTests|SavedChangeSceneTests|SavedLinkSceneTests|LibraryRevisionTests|LocalReviewTests|LocalBookmarkTests|BookmarkSceneTests|ReaderReconnectTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter "$selection"
scripts/test-swift --skip-build --filter 'PassageContextTests|PassageTests|RevisionMappingTests|BookmarkVisitTests|PersonalBookmarkTests|LocalReplacementTests|RememberedReplacementTests|SavedReplacementTests|WindowBookmarksTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter scheduledPassCatchesUpOldestFirstAndKeepsGoingAfterA404
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in local-restart bookmarks linked-refresh offline-version cold-restart reader-smoke
do
  .build/debug/unbound-driver run "$scenario" --json
done
scripts/test-swift --skip-build --no-parallel --filter 'SavedReviewTests|ReaderRevisionTests|ReaderReconnectTests|RevisionLeaseTests|SavedActivationTests|SavedUpdateTests|RollbackTests|PassageContextTests'
scripts/test-swift --skip-build --filter "$selection"
```

Local filtered logs under ignored `.build/M4/` include `r4-snippet-expanded.log`, `r4-snippet-local.log`, `r4-snippet-control.log`, `r4-snippet-control-driver.log`, `r4-snippet-serial.log` and `r4-snippet-parallel.log`. Requested a disposable probe for client establishment before admission. Preserve the deadlines, existing filter and request checks. Integrated and hosted results remain pending.

## 29 December 2026 · M4 client state at the listener boundary

An isolated probe at `e424ed6` temporarily forwarded the existing state callback in `PublisherSocket.establish` to a bounded, test-only observer in the loopback fixture. The observer counted fixed event categories and microsecond intervals, without document or request data. The ordinary oldest-first case passed before instrumentation and after removing it. Source changes were confined to the probe checkout and removed after the trials.

- **Passed under instrumentation.** The 162-test selection immediately above, three parallel runs and one serial run. The 84-test linked selection and 110-test validation selection each passed twice in parallel and once serially. Oldest-first and saved activation also passed individually. All 4,619 clients across 1,932 listeners reached ready, admission and GET receipt. Exclude one additional run because the wrapper failed after the Swift summaries.
- **Timing.** Of 4,607 non-overlapping clients, readiness preceded admission 4,605 times and followed it twice. The median path-to-admission interval was 467 µs, p95 747 µs and maximum 6,866 µs. Twelve overlapping or incomplete intervals were excluded from this timing comparison.
- **Deliberate failure.** Binding a second test-owned loopback endpoint to force address conflict reproduced line 40 twice. The clients entered `.waiting(.posix(.EADDRINUSE))` 184 and 192 µs after the first path observation. All twelve synthetic classifications and seven malformed or marker controls behaved as expected. This proves the observer distinguishes an early wait. It does **not** identify the cause of the two natural misses above.
- **Pending.** No spontaneous miss with an observed client state. No change to production behavior, request count, parallel coverage or deadline. Hosted verification still pending.

The disposable probe is local to the separate `t3/isolate-the-missed-loopback-admission-in` checkout. Run `bash .build/issue31-client/replay.sh 9` there once with a fresh slot to replay the controls and one parallel incident selection. It restores its own temporary edits on exit. The local aggregate files are `totals.counts` and `intervals.counts` in the same directory. To compare the original selection without the probe on a clean checkout, use the `selection` variable from the preceding section.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --jobs 3 --filter scheduledPassCatchesUpOldestFirstAndKeepsGoingAfterA404
scripts/test-swift -Xswiftc -warnings-as-errors --jobs 3 --filter "$selection"
scripts/test-swift -Xswiftc -warnings-as-errors --jobs 3 --no-parallel --filter "$selection"
```

## 29 December 2026 · Parallel activation and linked checks

The readiness review in [#63](issue-63.md) exposed another natural miss. The source was `8ca520f` plus the staged activation patch committed as `d02939d` (SHA-256 of `git diff --cached --binary` was `7f6d76757a6494dc9ea45ae262e26994ccb4dcbdb6355454ee5c013b4e53bcdb`). Other development work was active. No change to connection setup, fixture admission, counts, timeouts or the test runner.

- **Failed in parallel.** All 33 scenes passed, then 95 rendering cases reported 17 issues and 92 core cases reported 68. Eight reports at [PublisherRequests.swift line 40](../../Tests/UnboundCoreTests/PublisherRequests.swift) recorded more initial client paths than listener admissions. No observed unsatisfied initial path or rejection in those reports. This does not identify a socket error, prove the path was usable or distinguish each affected request. The downstream policy assertions remain failures.
- **Passed controls.** All 220 cases serially on the same products. Oldest-first alone and nine driver scenarios passed. The two lock boundaries in the new rollback regression also passed five focused runs.
- **Isolated comparison.** Copied the same source into a disposable export under the ignored build folder. Used the preceding observer with a new selection. Oldest-first received five GETs across two listeners. All twelve synthetic classifications and seven malformed or marker controls behaved as expected. A deliberate conflict between test-owned loopback endpoints put the client into `.waiting(.posix(.EADDRINUSE))` after 157 µs and reproduced line 40.
- **Passed with instrumentation.** Two parallel runs and one serial run of all 220 cases. In each, 723 clients on 308 listeners reached ready, admission and GET. Median and maximum path-to-ready intervals were 323 and 4,521 µs, 302 and 6,652 µs, then 311 and 1,186 µs. No naturally failed client was observed during this comparison. The forced conflict only calibrates the observer. The cause of the natural failures and verification on hosted core remain open.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
activation='ActivationBoundaryTests|RevisionActivationTests|RollbackTests|RevisionChoiceTests|RevisionLeaseTests|SavedActivationTests|SavedUpdateTests|SavedReviewTests|ValidatedViewTests|ReadingHistoryTests|WindowSessionTests|WindowProtectionTests|WindowDestinationTests|PrivateProgressTests|LinkRemovalTests|LinkedListTests|LibraryChangesTests|LibraryAvailabilityTests|ReaderLibraryTests|ReaderReconnectTests|ReaderRevisionTests|SupersededLinkTests|WindowLinkTests|WindowLinkSettingTests|DownloadRetentionTests|PolicyRevocationTests|LibraryPreviewTests|PublisherWithdrawalTests|LinkUpdateTests|LibraryRevisionTests|SavedLinkSceneTests|LinkManagementSceneTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter "$activation"
scripts/test-swift --skip-build --no-parallel --filter "$activation"
scripts/test-swift -Xswiftc -warnings-as-errors --filter scheduledPassCatchesUpOldestFirstAndKeepsGoingAfterA404
```

Local filtered output in `.build/M4/` uses `r5-activation-expanded.log`, `r5-activation-serial.log`, `r5-activation-control.log` and `r5-activation-control-driver.log`. The transient probe in `.build/M4/issue31-activation.8AQpCw6A` keeps aggregate controls and `activation{1,2,3}.counts` under `.build/issue31-client/`. To compare with the temporary observer, from that disposable export use `bash .build/issue31-client/run.sh activation4 parallel skip` with a fresh numeric suffix. Keep the uninstrumented failure separate from passing comparisons.

## 29 December 2026 · Distinguish client states on the normal verification path

**Investigation still open.** A separate quiet probe on `d02939d` collected observations in memory and reported details only on a miss. The initial unmodified pilot omitted the fallback icon from its temporary export and failed one scene assertion. The probe also needed a compile correction. Both failures are preserved. With the exact asset restored, oldest-first passed before and after instrumentation. Four parallel activation selections and two parallel passage selections passed (1,222 tests). All 3,722 clients across 1,566 listeners reached ready, admission and GET. No dropped observation or rejection. Both forced misses reached the old line 40, one with an address-in-use wait and one still preparing. All twelve state controls and ten malformed or marker controls behaved as expected. Logging overhead fell, but the observer can still affect scheduling. This comparison does not explain the natural failures.

- **Change.** `b3ff237` preserves the factory callback and counts a loopback client's first decisive state. `f9715bc` reports a single bounded observation on missing admission. The fixture tests first failed on missing observation and callback forwarding. Kept the three-second deadline, counts, scheduling, policy assertions, output filter and normal transport intact. No URL, underlying error description or request data is printed.
- **Interpretation.** [PublisherRequests.swift](../../Tests/UnboundCoreTests/PublisherRequests.swift) uses distinct locations for waiting or failed with address in use, waiting or failed for another reason, more ready clients than admissions, cancellation, preparation and no additional state. Specific errors take priority. Concurrent clients are aggregated per listener. A state seen on that listener cannot be attributed to an individual missing request.
- **Controls.** 21 focused checks, nine linked and protected driver scenarios and strict lint passed. At `f9715bc` oldest-first passed alone, then the original 77-test selection (now 89 cases) passed in parallel and serially. In a separate disposable export the injection test failed as intended with 17 issues. All sixteen classifications matched the expected filtered locations and the synthetic marker was withheld.
- **Integration.** `d53b24b` includes [#59](https://github.com/holmgr/unbound/pull/59) at `800dede` and uses the shared rendering fixture admission check for the new retention regression. Oldest-first passed in 0.295 s. The retention regression and 21 focused checks passed. The same 89 tests passed in 19.532 s parallel and 21.384 s serial. Local `scripts/verify core` passed (202 scenes, 204 rendering, 495 core and 3 other Swift cases, 24 driver contracts and repository checks). `scripts/test` passed with 706 Swift cases and all 24 driver contracts.
- **Pending.** No spontaneous admission failure with a classified state in these runs. No hosted result for this candidate. See the [CI lanes](../../TESTING.md#ci-lanes) for the current hosted coverage after #59. Passing controls cannot substitute for either missing result.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
selection=$(sed -n '9p' docs/progress/issue-31.md | cut -d"'" -f2)
scripts/test-swift -Xswiftc -warnings-as-errors --filter scheduledPassCatchesUpOldestFirstAndKeepsGoingAfterA404
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'readerRetentionForgettingTheRequestedFileKeepsTheLinkSettingRetry|LocalPublisherTests|PublisherSocketTests|HTTPStreamTests|BoundLoadTests|PublisherRouteTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter "$selection"
scripts/test-swift -Xswiftc -warnings-as-errors --no-parallel --filter "$selection"
scripts/verify core
scripts/test
```

Local filtered comparisons use `.build/M4/r31-integrated-*` and `.build/M4/r31-merged-*`. The quiet study retains `.build/issue31-quiet/README.md`, `summary.txt` and `replay.sh 1` in its worktree. The disposable classification export under `.build/M4/issue31-client-control.5n2WBCMo` contains the applied `boundary-control.patch` and `classified.log`. There, `scripts/test-swift -Xswiftc -warnings-as-errors --jobs 3 --no-parallel --filter diagnosticBoundaryControl` is expected to fail. Do not apply that injection to the candidate.

## 29 December 2026 · Independent review and real socket control

Independent static review of `d53b24b` found no blocking defect in callback forwarding, admission, cancellation, assertions, the rendering fixture change in #59 or output filtering. It requested an end-to-end calibration of the new source locations. The observer groups overlapping requests by listener. A rendering-only failure need not reach this core assertion. The public filter retains source locations, not the elapsed milliseconds in an issue description.

An independent disposable export of `7c7f818` used two test-owned loopback fixtures, leaving the server admission rules and three-second deadline intact. Oldest-first passed in 0.399 s. The initial probe stopped at compilation until its test-only fixture import was corrected. Setting only the test client's required local endpoint to the other fixture's occupied port produced one route, creation, initial path and address-in-use wait. Zero admissions, rejections and GETs. The filtered failing control reported exactly one issue at [PublisherRequests.swift line 42](../../Tests/UnboundCoreTests/PublisherRequests.swift). A separate deliberate marker failure kept only three expected locations. The synthetic marker and URL were absent across stdout, stderr and Swift Testing.

After restoring the export the normal 404 and ready control passed in 0.011 s and oldest-first in 0.194 s. All 570 archived files matched. Replay locally in the separate calibration checkout with `bash .build/issue31-actual.LMnMN5XE/replay.sh`. The two failure exits are required by the harness. This demonstrates that a real loopback collision can be distinguished. The original cause and the hosted full verification result remain open.

## 30 December 2026 · First spontaneous address-in-use observations

At `92d32b02e48e878bc5be2412ffdfdd91aa00f019` the 230-case recovery selection failed on this Mac. The staged tree matched this commit (binary diff from its parent, SHA-256 `f426edac8a1b76b404a31937c66685b377b155b92f17149c596aefd60b7c127a`). All three scene tests passed. The 121 rendering tests reported 36 issues and the 106 core tests reported 34. Serial execution of those products passed all 230. A second parallel comparison on the same products reported 99 rendering issues and 35 core issues. Preserve both failures. The serial comparison cannot clear this gate.

The core reports included three and then four occurrences of [PublisherRequests.swift line 42](../../Tests/UnboundCoreTests/PublisherRequests.swift) while checking a busy policy record. A required GET was missing. Client starts with initial paths exceeded admissions. The listener saw no refusal or unsatisfied initial path and observed a client waiting with `EADDRINUSE`. With one fixture endpoint, [PublisherSocket](../../Sources/UnboundCore/Refresh/PublisherSocket.swift) ends that attempt on waiting, before it can send a GET. These counters describe one listener. They cannot say which request in the redirect sequence was absent, count failed attempts across the run, identify the competing endpoint or establish port exhaustion. The separate rendering failures lack that classification. No production transport defect or causal connection to the recovery change was established.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
selection='RecoveryNotificationTests|ReaderRecoveryRetentionTests|RecoveryTests|DownloadRetentionTests|DownloadLimitTests|DownloadUsageTests|WindowRecoveryTests|RecoveryNoticeTests|CatalogPressureTests|ReaderReconnectTests|SavedActivationTests|SavedReviewTests|SavedUpdateTests|ReaderRecheckTests|RevisionActivationTests|ActivationBoundaryTests|WindowLinkTests|WindowLinkStatusTests|LibraryPreviewTests|WindowProtectionTests|PolicyRevocationTests|PublisherWithdrawalTests|LinkRemovalTests|WindowLibraryTests|LinkedListTests|SupersededLinkTests|ReaderLibraryTests|LibraryChangesTests|RememberedLinkTests|PrivateRemovalTests|ReaderRetentionTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter "$selection"
scripts/test-swift --skip-build --no-parallel --filter "$selection"
scripts/test-swift --skip-build --filter "$selection"
```

**Controlled comparison.** Following independent review, two disposable exports shared aggregate integer counters and an occupied-port control. A used the existing TCP client, B required the client’s source address to be IPv4 loopback on a system-selected port. The listener, requests, three-second deadline and concurrency stayed unchanged. Oldest-first and the three behavior controls passed in each export. Both occupied-port controls failed as intended with exactly one line 42 report, one initial path, no admission or GET and no synthetic marker in filtered output.

Eight parallel selections in the predetermined order A B B A B A A B passed all 230 tests apiece. Every selection recorded 265 listeners and 582 each of routes, creations, initial paths, ready clients, admissions and requests, with no waits, failures, unsatisfied paths or refusals. The intervention has no demonstrated benefit. Leave networking and gates unchanged. Hosted verification and identification of the first missed request remain open.

Filtered originals are in `.build/M4/r5-recovery-retained-{expanded,serial,comparison}.log`. The two exports and controls are local to `.build/M4/r31-paired.Y4v89gR2/` with `arms.diff`, `summary-1.txt` and `run-1/`. Replay that harness from its directory with `bash replay.sh 2` and an unused run number. Each comparison is retained even after a failure.

## 30 December 2026 · Distinguish the first missed GET

On `453cc8f`, the policy test identifies an absent first request separately from its redirect. On `4c262cf`, a Library link also needs its own request even if a previous document is still displayed. Check only for new address-in-use waits over that operation. Keep the existing request, validator, display, policy, concurrency and three-second deadline checks. Neither change alters the client or server.

A separate worktree calibrated both steps on disposable exports. A real occupied loopback port required a fixed loopback interface as well as a required endpoint to reproduce the second-client failure. Earlier trials that observed a different port were excluded. The initial and redirected misses now add distinct filtered locations at PolicyRevocationTests.swift lines 192 and 193, both retaining PublisherRequests.swift line 42. A failed second open used to pass by retaining the first display. LinkedListTests.swift lines 56 and 58 now distinguish a new address-in-use wait from a miss without one. A stale wait must not classify the next request, and an error response after a received GET must not report a missing GET.

Integration independently reran the disposable calibration with the two recorded test snapshots. All 43 call sites in 31 tests required a fresh GET. All 34 tests in that source passed with the temporary audit. Both 11-case matrices matched, including expected failures for a real collision, an abandoned route, and the synthetic redaction marker. All 572 archived files matched afterwards. Replay details and filtered logs use the local disposable directory and prefix `replay-20261229T234703Z-9146`. No diagnostic logs, endpoints or fixture bindings are shipped. This separates signals without assigning a cause to the earlier spontaneous failures.

Strict formatting, whitespace and eight filter controls passed. The policy step passed 14 Swift tests plus policy-restart, private-lock and linked-refresh. The combined selection passed 37 rendering and 14 core tests plus seven scenarios. On `4c262cf`, oldest-first and the 22-case retention and fixture control passed. The original 77-test selection now covers 92 cases. Both parallel (19.082 s) and serial (26.473 s) passed. Filtered logs use `.build/M4/r31-detailed-*`. Full local core on the integrated candidate and hosted core remain separate requirements.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
python3 Tests/Checks/test_output.py
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'PolicyRevocationTests|LinkedListTests|LocalPublisherTests|PublisherSocketTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'scheduledPassCatchesUpOldestFirstAndKeepsGoingAfterA404'
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'readerRetentionForgettingTheRequestedFileKeepsTheLinkSettingRetry|LocalPublisherTests|PublisherSocketTests|HTTPStreamTests|BoundLoadTests|PublisherRouteTests'
selection='PublisherCheckTests|SavedUpdateTests|ScheduledPassTests|ReturningPublisherTests|ApprovedLinkTests|ValidatedViewTests|FirstLinkViewTests|NetworkRefreshTests|LinkedOpenTests|WindowLinkTests|OnlineOpeningTests|PolicyRevocationTests|SavedActivationTests|UpdatePreferenceTests|NetworkOpenTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter "$selection"
scripts/test-swift -Xswiftc -warnings-as-errors --no-parallel --filter "$selection"
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in policy-restart private-lock private-removal linked-refresh linked-online linked-schedule offline-version; do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## 30 December 2026 · A missing queued view before admission

The `8d9fad0` tree changed how to account for a no-store response after a prior withdrawal. The broader comparison in [#63](issue-63.md) passed 35 scene tests and 172 rendering tests before 43 issues in 224 core tests. The first six filtered errors were three pairs of [PublisherRequests.swift line 42](../../Tests/UnboundCoreTests/PublisherRequests.swift) and [the queued view test](../../Tests/UnboundCoreTests/PublisherCheckTests.swift). Ten line-42 reports in total. Other tests included full-catalog pressure and first link opening. No attribution of the other errors to that cause. Tests in other checkouts were also running on this Mac.

The oldest-first control passed in 0.186 s. The queued view test alone immediately reproduced three line-42 reports and three test failures in 1.779 s. It failed before the three-second deadline. That category requires fewer GETs than expected, more created clients and initial paths than admissions, no refusal, no unsatisfied initial path and a client waiting on an address in use. The counters then available at this call site cover a whole listener. They cannot identify which particular GET or a system cause.

Reused the isolated `92d32b0` comparison exports from above with only the queued test, in the same fixed A B B A B A A B order. The first A failed with one line-42 report. It recorded 34 listeners, 89 routes, creations and initial paths, 88 ready clients, admissions and requests, one address-in-use wait, no unsatisfied path and no refusal. The other seven groups each recorded 34 listeners and 90 requests, all admitted. The first group attempted one fewer request than the successful groups. A single failure at the start of the sequence cannot distinguish a binding difference from a change in conditions over time. Do not change networking or infer port exhaustion from that observation.

The same 224 core tests on `8d9fad0` then passed serially in 37.288 s and in a parallel comparison in 32.393 s. Eleven targeted scenarios passed separately. The original failed evidence stands. Filtered results use `.build/M4/r2-withdrawn-{broad,oldest,queued,serial,secondary-parallel,driver}.log`, and the comparison directory above contains `queued-comparison.sh`, `summary-2.txt` and `run-2/`. No deadline, request, assertion or concurrency requirement changed.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
selection='PublisherCheckTests|SavedActivationTests|SavedUpdateTests|ValidatedViewTests|ReaderReconnectTests|SavedReviewTests|FirstLinkViewTests|ApprovedLinkTests|OnlineOpeningTests|RevisionActivationTests|ReaderRevisionTests|WindowLinkTests|PolicyRevocationTests|RevisionChoiceTests|LinkRemovalTests|OnlineCheckTests|RollbackTests|ReaderRecheckTests|ReaderRestorationTests|WindowRecoveryTests|SupersededLinkTests|ReaderLinkTests|LinkedOpenTests|NetworkOpenTests|FirstOpenTests|ReturningPublisherTests|WindowDestinationTests|WindowProtectionTests|LinkDraftTests|ValidatedActivationTests|RevalidationTests|PublisherWithdrawalTests|PublisherRefreshTests|NetworkRefreshTests|LinkedDestinationTests|LibraryChangesTests|LinkedListTests|ReaderWindowTests|WindowLinkStatusTests|SavedLinkSceneTests|LinkUpdateTests|SavedChangeSceneTests|ReaderMonitoringTests|WindowLinkSettingTests|ReaderRetentionTests|OpeningNavigationTests|WindowProgressTests|RevisionLeaseTests|DownloadRetentionTests|LinkSettingsTests|ReaderLibraryTests|ReaderBookmarkTests|WindowBookmarksTests|LibraryPreviewTests|RecentDocumentTests|WindowHistoryTests|LinkedStoreTests|PublisherIdentityTests|CatalogPressureTests|DownloadAdmissionTests|PublisherRouteTests|LinkEntrySceneTests|FirstRegistrationTests|OpeningStatusTests|LinkEntryTests|ReaderUpdateTests|RefreshReservationTests|CheckPublisherTests|ReaderWithdrawnPublisherTests|PolicyJournalTests|ReaderLinkStatusTests|OnlineUpdateTests|PersonalBookmarkTests|RememberedLinkTests|DetachedRevisionTests|LibraryRevisionTests|ordinarySceneLibraryKeepsTheDeferred|ordinarySceneLibraryKeepsTheSavedCopy|ordinarySceneOnlineWithdrawal|ordinarySceneOnlineUpdateTakesNoAction|ordinarySceneSavedLinkNames|ordinaryScenePreviousVersions'
scripts/test-swift -Xswiftc -warnings-as-errors --filter "$selection"
scripts/test-swift --skip-build --filter scheduledPassCatchesUpOldestFirstAndKeepsGoingAfterA404
scripts/test-swift --skip-build --filter queuedViewRechecksTheReadersDecisionBeforeContactingThePublisher
scripts/test-swift --skip-build --no-parallel --filter "UnboundCoreTests.*($selection)"
scripts/test-swift --skip-build --filter "UnboundCoreTests.*($selection)"
```

## 30 December 2026 · First missing request during a queued open

The earlier spontaneous failures lack a phase. A foreground GET could arrive between the failed background check and its assertion, so a final count could blame the wrong operation. `cb13551` takes the listener's redacted counters once, when the queued reader first reports Connecting. The existing transport observation and one additional source location identify the first missing GET. In `PublisherRequests.swift`, lines 71–74 respectively indicate opening, update preparation, background check and queued validation. An address-in-use wait still appears at line 42. A failed HTTP status after a received GET is a different outcome.

In disposable exports the earlier diagnostic missed 18 phase distinctions. The implementation worktree and integration replay independently matched all 29 controls and eight repeated-observation cases, including real loopback collisions in each phase, a later arrival masking a background miss, cancellation, stale choices and completed 404 requests. The two test files matched `0750415` before calibration and all 575 tracked export files matched the manifest afterward. No request count, application behavior, timeout, retry, concurrency or assertion was relaxed.

On integration, eight filter tests, oldest-first, queued validation in parallel and serial, and 95 publisher tests in parallel and serial passed. Seven driver scenarios, strict formatting and staged whitespace checks passed. These comparisons do not resolve the initial failure. Keep the full local and hosted evidence requirements.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
python3 Tests/Checks/test_output.py
q=queuedViewRechecksTheReadersDecisionBeforeContactingThePublisher
selection='PublisherCheckTests|SavedUpdateTests|ScheduledPassTests|ReturningPublisherTests|ApprovedLinkTests|ValidatedViewTests|FirstLinkViewTests|NetworkRefreshTests|LinkedOpenTests|WindowLinkTests|OnlineOpeningTests|PolicyRevocationTests|SavedActivationTests|UpdatePreferenceTests|NetworkOpenTests|DirectTransferChoiceTests'
scripts/test-swift -Xswiftc -warnings-as-errors --filter scheduledPassCatchesUpOldestFirstAndKeepsGoingAfterA404
scripts/test-swift -Xswiftc -warnings-as-errors --filter "$q"
scripts/test-swift -Xswiftc -warnings-as-errors --no-parallel --filter "$q"
scripts/test-swift -Xswiftc -warnings-as-errors --filter "$selection"
scripts/test-swift -Xswiftc -warnings-as-errors --no-parallel --filter "$selection"
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in policy-restart private-lock private-removal linked-refresh linked-online linked-schedule offline-version
do
    .build/debug/unbound-driver run "$scenario" --json || exit 1
done
```

## 30 December 2026 · A missed opening request in the R4 extraction checkout

The first standard run on clean `da2ab4af3caf74df03ef2abdacade31196ffe6a3` in the isolated implementation checkout failed with 38 issues across 17 files. This is the two-step extraction change integrated as `8f229fc` and `eeb61f2`. Debug built without launch. Lint, 540 links, 19 harness tests and eight scenes passed. There were 31 issues among 280 rendering functions and seven among 613 core functions. The standard runner stopped before the complete driver contract.

| File | Failing lines | Reports |
| --- | --- | --- |
| `ApprovedLinkTests.swift` | 70 | 1 |
| `FirstLinkViewTests.swift` | 67 | 1 |
| `LinkReviewDeadlineTests.swift` | 114 | 1 |
| `LinkedListTests.swift` | 56, 61 | 2 |
| `NetworkRefreshTests.swift` | 15 | 1 |
| `PrivatePresentationExpiryTests.swift` | 27 | 1 |
| `PublisherCheckTests.swift` | 403, 797 | 2 |
| `ReaderLinkTests.swift` | 41, 42 | 2 |
| `ReaderRecheckTests.swift` | 127, 308 | 2 |
| `ReaderReconnectTests.swift` | 525, 868 (×2), 1071, 1590, 1666 | 6 |
| `ReaderRevisionTests.swift` | 150, 336, 573, 608 (×2) | 5 |
| `ReaderWithdrawnPublisherTests.swift` | 41 | 1 |
| `RememberedLinkTests.swift` | 7 | 1 |
| `RepublishedWithdrawalTests.swift` | 19 (×3), 66 | 4 |
| `ReturningPublisherTests.swift` | 7 | 1 |
| `SavedReviewTests.swift` | 155, 181 (×2) | 3 |
| `SupersededLinkTests.swift` | 79 (×2), 87 (×2) | 4 |

Only `LinkedListTests.swift:56` here identifies a missing opening GET at the synthetic listener accompanied by an additional address-in-use wait for that client. Do not assign this cause to other requests or infer port exhaustion. A separate count-only check of the four ordinary synthetic manual variants found the expected headers on all 17 pages, no wrapping number candidate or checked step and no difference from header-only assembly in blocks, source IDs, hidden text or warnings.

The isolated oldest-first and queued checks passed. Both serial and parallel comparisons passed all 189 functions in the affected files (147 rendering and 42 core). The standalone contract passed all 25 checks. A subsequent unchanged standard run passed all 901 Swift functions and 25 contracts. Both standard runs retained zero automatic word errors in 4,271 reference words and twelve manual transcripts. This leaves the original failure open. No retry, deadline, assertion, listener, request count or parallelism change was applied to the standard lane. Recheck the integrated candidate separately.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test
selection='ApprovedLinkTests|FirstLinkViewTests|LinkReviewDeadlineTests|LinkedListTests|NetworkRefreshTests|PrivatePresentationExpiryTests|PublisherCheckTests|ReaderLinkTests|ReaderRecheckTests|ReaderReconnectTests|ReaderRevisionTests|ReaderWithdrawnPublisherTests|RememberedLinkTests|RepublishedWithdrawalTests|ReturningPublisherTests|SavedReviewTests|SupersededLinkTests'
scripts/test-swift --skip-build --filter 'scheduledPassCatchesUpOldestFirstAndKeepsGoingAfterA404|queuedViewRechecksTheReadersDecisionBeforeContactingThePublisher'
scripts/test-swift --skip-build --no-parallel --filter "$selection"
scripts/test-swift --skip-build --filter "$selection"
python3 Tests/Driver/contract.py .build/debug/unbound-driver --complete
scripts/test
```

## 30 December 2026 · Local integration replay before the PR

M4 on clean `7644fcb`, macOS 27.3 arm64, Xcode 27.3 (27C47). The [integration run](issue-63.md#30-december-2026--independent-review-before-the-integration-pr) passed `scripts/verify core`. Both filters below passed on the first attempt with unchanged deadlines. The original selection now ran 94 tests and the affected files from the extraction checkout ran 157 rendering and 43 core tests. These selections overlap. The native suite was also running. Logs are `.build/M4/pr-publisher-selection-RPROTzce/out.log` and `.build/M4/pr-publisher-recent-ZtM2C1Me/out.log`. These local passes leave the earlier intermittent failures and the hosted comparison open. Check the same cases in Full verification on the release revision.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift --skip-build --filter 'PublisherCheckTests|SavedUpdateTests|ScheduledPassTests|ReturningPublisherTests|ApprovedLinkTests|ValidatedViewTests|FirstLinkViewTests|NetworkRefreshTests|LinkedOpenTests|WindowLinkTests|OnlineOpeningTests|PolicyRevocationTests|SavedActivationTests|UpdatePreferenceTests|NetworkOpenTests'
scripts/test-swift --skip-build --filter 'ApprovedLinkTests|FirstLinkViewTests|LinkReviewDeadlineTests|LinkedListTests|NetworkRefreshTests|PrivatePresentationExpiryTests|PublisherCheckTests|ReaderLinkTests|ReaderRecheckTests|ReaderReconnectTests|ReaderRevisionTests|ReaderWithdrawnPublisherTests|RememberedLinkTests|RepublishedWithdrawalTests|ReturningPublisherTests|SavedReviewTests|SupersededLinkTests'
```

## 31 December 2026 · M4 · Which scheduled check reached the publisher

Clean baseline `21dd0c1` on Mac14,9 arm64, 32 GB, macOS 27.3 (26C62), Xcode 27.3 (27C47). Other worktrees were active. The original filter [above](#29-december-2026--unmodified-baseline) now selected 94 functions. Oldest-first passed alone in 0.302 s. Parallel and serial passed in 21.092 s and 34.350 s. The virtual ages were 86,420 and 86,400 seconds. Both due links ran in order. The first recorded the 404 and the next offered the new revision without switching the default.

A disposable probe timed entry into the library trait, admission and a no-op on the shared store executor just after admission. The isolated test and both selections passed. Each selection sampled 217 library cases. Parallel peak occupancy was 12, serial peak one. Maximum pre-admission waits were 23,136,891 and 27 µs. Maximum store samples were 105,540 and 1,011 µs, respectively. These include scheduling overhead and sample entry only. The longer pre-admission wait happens outside the in-case deadline. The samples cannot exclude a delay during a later commit.

**Failing controls.** In a disposable variant of oldest-first, required the first scheduled client's source to use the seed listener's occupied loopback endpoint. The original assertions failed with seven issues, including [the existing wait signal at line 42](../../Tests/UnboundCoreTests/PublisherRequests.swift). The first check recorded offline. Only the second request arrived and consumed the 404. There were two routes and clients, one admission, no refusal and one GET. Both attempts were recorded. This reproduced a failure chain while leaving the cause of the spontaneous failures open.

- `61f06f5` · The filter initially discarded all three valid synthetic reports. Nine output tests and eleven standard harness tests passed after restricting the new format to known test locations, fixed categories and bounded elapsed microseconds. The filter keeps at most twelve reports per invocation. Unknown files, paths, addresses, markers and malformed times were withheld. Exit 17 survived.
- `4ba1999` · The library and reader traits now report the first address conflict observed per case, including on a throw. The location identifies the test declaration. `waiting` and `failed` describe the client callback. `port` means the same client's first path exposed a nonzero local port, `no-port` means it did not and `no-path` means no path callback yet. No endpoint value is retained in the report. Elapsed time starts at client creation and saturates at 9,999,999 µs. A report alone cannot attribute a concurrent failure, prove a successful bind or establish port exhaustion.
- In the paired disposable control, transferred the fixture callbacks to a client bound to the occupied endpoint for either the first or the second check. Both variants failed as intended with 12 issues total. Both recorded one address-in-use wait, a first path with a port and one GET. The reports measured 1,269 and 1,262 µs. Only a first miss failed the intermediate oldest-validator check. The synthetic marker was absent. Removed the injections. The initial Swift build caught an inout capture and a deprecated task-local overload. Strict lint also caught a trailing closure. After correction the focused 40 rendering and 15 core functions and seven scenarios passed.
- `7b5423b` · A permanent deterministic control stops either route before socket creation, independent of OS port allocation. A deliberately reversed route failed six assertions across two cases. The correct variants check the sole validator and read both outcomes, attempts, verification times and default revisions from a fresh store. All 35 focused functions and linked-schedule passed. The existing oldest-first checks, deadline, slot limits, requests and policy expectations are unchanged.

**Local candidate passed.** On clean `7b5423b`, oldest-first passed alone in 0.296 s. The original filter now ran 95 functions, passing parallel in 32.049 s and serial in 28.463 s. `scripts/test` passed on its first run with 8 scene functions including the four protected checks, 338 rendering, 630 core and 26 driver contracts. Filtered results are in `.build/issue31/candidate-*.log` and `.build/issue31/standard.log`. No spontaneous conflict surfaced. Cumulative review found no change to application targets, dependencies or network behavior.

**Pending.** Keep #31 open. On recurrence, correlate the client observation with the first missed GET and stored outcome before considering any binding change. [#118](https://github.com/holmgr/unbound/pull/118) supersedes the older hosted core requirement. Record the exact test merge and required Standard suite result on the PR after running `scripts/ci PR_NUMBER`. No native or packaging changes. Full Keyboard Access, all four audits and hardware checks remain separate M4 release work. Live VoiceOver trials stay with #56.

Use the following commands at the indicated revisions. The instrumented timing and collision controls were local only. Their archived inputs, filtered outputs and numeric summaries are under `.build/issue31/` (`probe.py`, `summarize.py`, `before.log`, `paired.log`, `swapped.log` and `times-*.txt`).

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
selection=$(sed -n '9p' docs/progress/issue-31.md | cut -d"'" -f2)
oldest=scheduledPassCatchesUpOldestFirstAndKeepsGoingAfterA404
scripts/test-swift -Xswiftc -warnings-as-errors --filter "$oldest"
scripts/test-swift --skip-build --filter "$selection"
scripts/test-swift --skip-build --no-parallel --filter "$selection"
python3 Tests/Checks/test_output.py
python3 Tests/Checks/standard.py
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LocalPublisherTests|ScheduledPassTests|LinkedListTests|PublisherSocketTests'
for scenario in policy-restart private-lock private-removal linked-refresh linked-online linked-schedule offline-version
do
    .build/debug/unbound-driver run "$scenario" --json >/dev/null || exit 1
done
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ScheduledPassTests|RefreshScheduleTests|PublisherCheckTests|LocalPublisherTests'
.build/debug/unbound-driver run linked-schedule --json >/dev/null
scripts/test-swift --skip-build --filter "$oldest"
scripts/test-swift --skip-build --filter "$selection"
scripts/test-swift --skip-build --no-parallel --filter "$selection"
scripts/test
python3 scripts/check-markdown.py
git diff --cached --check
```

## 31 December 2026 · M4 · Listener turnover and conflict timing

The unmodified Swift baseline was `e3cbdc6`, including [#121](https://github.com/holmgr/unbound/pull/121), on Mac14,9 arm64, 32 GB, macOS 27.3 (26C62), Xcode 27.3 (27C47). Other worktrees were active. Each build and test held the shared batch lock. Oldest-first passed in 0.362 s. The original filter now selected 95 functions and passed in parallel in 25.914 s and serially in 26.222 s. No conflict report. The later filter edit did not change these Swift products. The check still requires the three seed GETs, ages of 86,420 and 86,400 seconds, ordered validators, both attempts, the first 404 and the second candidate with unchanged default.

At `7a81fd0`, the prior output filter dropped every valid extended report in a new failing control. All ten filter checks and eleven standard harness checks passed after allowing an optional, complete group of five bounded counters. The twelve-report limit and failing exit status survived. Unknown files, endpoint values, paths, synthetic query markers and incomplete counts were withheld. This step alone does not emit any new evidence. The next check is whether a delayed callback can be distinguished from the latest client and the final GET count.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
selection=$(sed -n '9p' docs/progress/issue-31.md | cut -d"'" -f2)
oldest=scheduledPassCatchesUpOldestFirstAndKeepsGoingAfterA404
scripts/test-swift -Xswiftc -warnings-as-errors --filter "$oldest"
scripts/test-swift --skip-build --filter "$selection"
scripts/test-swift --skip-build --no-parallel --filter "$selection"
python3 Tests/Checks/test_output.py
python3 Tests/Checks/standard.py
```

### Unforced conflict under concentrated loopback traffic

**Failed control.** The third completed probe on the baseline Swift code reproduced missing GETs with system-selected ports. There was no binding override, dropped route, injected socket error or retry. A disposable Swift test ran twelve concurrent workers through `PublisherHTTP`, each issuing 96 sequential synthetic requests per group. Every attempt expected a 404 within the existing three-second timeout. Each worker used one listener at a time, replacing it after 3 or 24 requests in the fixed group order below. The listener still admitted up to eight connections. No database or virtual clock was involved.

| Group | GETs planned per listener | Listeners | First paths | Address conflicts | Admissions | GETs and expected 404s | Refused |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 3 | 384 | 1,152 | 0 | 1,152 | 1,152 | 0 |
| 2 | 24 | 48 | 1,152 | 0 | 1,152 | 1,152 | 0 |
| 3 | 24 | 48 | 1,152 | 277 | 875 | 875 | 0 |
| 4 | 3 | 384 | 1,152 | 360 | 792 | 792 | 0 |

The first reported client waited with `EADDRINUSE` 1,370 µs after creation, with a port on the initial path. The probe counted each client's first decisive state. Across 4,608 attempts, 637 waits or failures with that error matched the shortfall in admissions, GETs and 404 outcomes. All other clients reached ready. A single fixture endpoint ends establishment on waiting, before sending a GET. This isolates a failure before any store commit. A test failure elsewhere still needs its own evidence.

The probe compared only its own loopback ports in memory. At the decisive callback, 505 conflicts had a client and listener port pair seen earlier in that invocation and 132 had a previously seen reversed pair. These comparisons include earlier failed callbacks. Successful clients also reported 1,113 repeated pairs and 173 reversed pairs. In group 1 all 768 subsequent clients initially reported the preceding ready client's port and then reported a different port at readiness. A port in the first path is therefore weak evidence of a current bind. Repeated path values alone cannot establish socket reuse or exhaustion.

Two earlier completed probes in this checkout each passed all 4,608 attempts. The first tracked observed ports through readiness. The second compared the first path with the path at readiness. Its 864 first requests showed no initial port and its 3,744 subsequent requests all changed port by readiness. The third added a comparison with the previous ready observation. Two development builds failed on Swift captures before running a test and were corrected. The probes add observation overhead and have no washout interval or independent control of other host traffic.

**Overlap matters.** At approximately 16:21 CET the [#63](issue-63.md) baseline on `e3cbdc6` and [#12](issue-12.md) on `c74733a` each reported twelve filtered address-in-use waits, the output limit. The respective owners reported 21 core and 49 rendering issues. The concentrated probe may have contributed to contention across worktrees. It was stopped after this comparison and the owners were notified. The two identical middle groups had different outcomes. Neither listener lifetime alone nor any specific OS mechanism is established. Do not run concentrated traffic on a shared verification host. Any further load comparison needs an isolated Mac with a separate normal-volume control.

The disposable invocation was `scripts/test-swift -Xswiftc -warnings-as-errors --filter publisherCadenceComparison` with the corresponding local `CadenceTests.swift` in the core test target. Ignored `.build/issue31/{initial,ready,recurrence}/` holds the three probe variants and four count-only JSON summaries per variant. Filtered results use `turnover*.log`. The probe is excluded from the repository and standard suite.

### Snapshot at the client callback

In `2e83034`, the first conflict report adds listener creation order within the case, client creation order on that listener, and totals for created clients, admitted connections and GETs on that listener at the callback. Counters saturate at `99+`. The listener lock protects each snapshot. A released listener leaves the earlier compact report intact. These counts cannot pair arbitrary overlapping admissions with clients. In oldest-first, listener one seeds the library and listener two handles the two ordered checks. Compare the client number and GET count with the intermediate validator and the saved outcomes.

A deterministic callback control failed at the missing snapshot before the implementation. A second client completed a real 404 before client one's synthetic failure callback. A third completed another 404 afterward. The snapshot retained listener two, client one, two creations, one admission and one GET. The separate detached callback test retained only the first conflict through a throw. These calibrate the report independently of the unforced traffic observation.

Strict formatting, 41 rendering and 17 core checks and seven scenarios passed. The baseline commands above passed again on the candidate Swift code, oldest-first in 0.230 s, parallel in 26.541 s and serial in 31.078 s. Logs under `.build/issue31/` use `baseline-*.log`, `red.log`, `focused.log` and `candidate-*.log`.

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter publisherConflictKeepsTheOriginalClientAndCountsAtTheCallback
xcrun swift-format lint --strict Sources/UnboundFixtures/LocalPublisher.swift Tests/UnboundCoreTests/LocalPublisherTests.swift
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LocalPublisherTests|PublisherSocketTests|ScheduledPassTests|LinkedListTests'
swift build -Xswiftc -warnings-as-errors --product unbound-driver
for scenario in policy-restart private-lock private-removal linked-refresh linked-online linked-schedule offline-version
do
    .build/debug/unbound-driver run "$scenario" --json >/dev/null || exit 1
done
```

### Comparing path reports with the admitted peer

An ordinary-volume follow-up on `2e83034` compared both client observations with the listener's actual peer in oldest-first. The three seed requests and two scheduled requests are sequential on their respective listeners. The disposable observer kept up to three observations per listener in memory and wrote anonymous equality counts only for this test. It also sampled entry into the shared serial library executor during the scheduled pass, using an empty actor method at intervals of at least 5 ms, capped at 64 samples. These latencies include scheduling overhead and do not measure each commit.

| Execution | Result | Executor samples | Longest sample |
| --- | --- | ---: | ---: |
| Oldest-first alone | 1 passed in 0.283 s | 7 | 12,737 µs |
| Original selection in parallel | 95 passed in 29.788 s | 15 | 109,598 µs |
| Original selection serially | 95 passed in 27.833 s | 7 | 9,997 µs |

All three runs had the same counts. For each listener, the first client had no nonzero port on its first path. The next clients' first paths matched the preceding admitted peer in all nine comparisons across the three runs. **Zero of 15 first paths matched the current peer. All 15 ready paths did.** Thus the `port` category from #121 does not establish that the waiting client bound that port. No failed client has an admitted peer for this comparison. The samples neither explain all previous failures nor exclude a separate storage delay.

The local `python3 .build/issue31/oldest.py` applied this observation to the baseline commands above on the candidate and restored the sources afterward. See `.build/issue31/sample-*.{log,json}`. Verified `git diff --exit-code HEAD -- Sources Tests` before the standard run. No probe, endpoint data, fault injection or change to transport, retries, deadlines, request expectations, policy or parallelism ships.

### Local verification and disposition

**Passed locally.** On `2e83034` plus this evidence file, `scripts/test` passed on the first attempt. The Debug build stayed offscreen. All 995 Swift functions passed (8 scenes including the four protected checks, 346 rendering and 641 core), followed by 26 driver contracts. No conflict report. Filtered results are in `.build/issue31/standard.log`. Cumulative review found no application, dependency, packaging, selection or workflow changes. Native checks are outside these fixture diagnostics. Release checks remain with #63 and live VoiceOver with #56.

**Keep #31 open.** The failure occurred under overlapping load without forcing an address. The specific cause and its relationship to each historical miss remain unresolved. Preserve the client snapshot and first missing GET on the next ordinary recurrence. Use an isolated host for further turnover comparisons before considering any binding change. Record the test merge SHA and required Standard suite outcome on the PR after `scripts/ci PR_NUMBER`.

## 1 January 2027 · M4 · Concurrent loopback source ports

Started from clean `49d5d59` on Mac14,9, macOS 27.3 (26C62). Each build and test batch held the shared exclusive Python `fcntl.flock` lock. Released it between batches for other worktrees. Only synthetic loopback traffic, at ordinary volume. Filtered results are under `.build/issue31/`.

**Baseline passed.** Oldest-first alone in 0.187 s, 95 original-selection functions in parallel in 15.820 s and serially in 18.868 s (`base.log`, `base-p.log`, `base-s.log`). No spontaneous conflict. The existing assertions checked virtual due ages and order, the first GET before dispatching the second check, both validators and stored outcomes after the 404. No evidence of a store delay in this run.

**Failed control.** The previous [client observations](#unforced-conflict-under-concentrated-loopback-traffic) and [release rehearsal](issue-63.md#standard-and-the-repeated-publisher-failures) showed address waits before admission. To isolate one cause, held a real loopback client open and required a second client to bind its source endpoint while contacting a different fixture listener. The endpoint came from the live path after the first GET. Only the test sets a source port. A disposable two-listener matrix (`swift .build/issue31/check.swift`) produced an address conflict both times the second client disallowed reuse and reached ready both times it allowed reuse, regardless of the first client's setting. No unowned socket, fixed port or system configuration change was needed.

The new regression uses the fixture client's parameters and the shared socket stream. The original implementation reported a waiting address conflict and missed the second admission and GET in 0.007 s (`red.log`). With client reuse enabled, both admission checks passed but the test still threw (`focused.log`). Corrected the new test to require the parser's existing `TransportFailure.notFound` for the scripted 404.

**Corrected comparison.** Against unchanged fixture code the same test failed four checks in 0.009 s (`red2.log`). The second stream missed the expected 404, waited with `EADDRINUSE`, missed admission and had no GET. The first stream remained cancellable. This explains how one local bind conflict can lose a scripted response before any store operation. The fixture now sets [allowLocalEndpointReuse](https://developer.apple.com/documentation/network/nwparameters/allowlocalendpointreuse) on outbound loopback clients only. This lets two distinct listener destinations use the same local client endpoint. The listener remains exclusive. No change to production, authorization, retries, deadlines, parallelism or request expectations.

**Passed.** With reuse the corrected regression and focused suite passed (41 rendering, 18 core, `focused2.log`), as did strict formatting and seven affected driver scenarios. Both listeners received one GET and the second returned its own 404 while the first was still held. The test cancelled the first stream and required cancellation. The following commands include the baseline, failing control and focused verification.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
selection=$(sed -n '9p' docs/progress/issue-31.md | cut -d"'" -f2)
oldest=scheduledPassCatchesUpOldestFirstAndKeepsGoingAfterA404
scripts/test-swift -Xswiftc -warnings-as-errors --filter "$oldest"
scripts/test-swift --skip-build --filter "$selection"
scripts/test-swift --skip-build --no-parallel --filter "$selection"
scripts/test-swift -Xswiftc -warnings-as-errors --filter distinctPublishersCanReceiveGETsFromTheSameLocalPort
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'LocalPublisherTests|PublisherSocketTests|ScheduledPassTests|LinkedListTests'
xcrun swift-format lint --strict Sources/UnboundFixtures/LocalPublisher.swift Tests/UnboundCoreTests/LocalPublisherTests.swift
for scenario in policy-restart private-lock private-removal linked-refresh linked-online linked-schedule offline-version
do
    .build/debug/unbound-driver run "$scenario" --json >/dev/null || exit 1
done
```

**Limit.** The forced source endpoint establishes a specific collision mechanism. It cannot identify the endpoint chosen for a historical failed client or prove automatic allocation encountered that same conflict. Keep the existing observation and #31 open pending ordinary-volume recurrence evidence and the exact PR merge check. No concentrated turnover on the shared Mac.

### Counterexample on 131177a

**Failed.** Repeated the three selection commands above and ran `scripts/test`. Oldest-first passed alone in 0.189 s and 95 passed in parallel in 16.052 s. Standard then passed 21 Python checks and nine scenes, followed by 68 issues in 349 rendering tests and 121 in 648 core tests. All twelve captured conflicts were first clients with one creation, zero admissions and zero GETs, waiting with `EADDRINUSE` in 234–423 µs. The driver stage did not run. See `oldest.log`, `parallel.log` and `standard.log`.

The serial selection immediately after Standard failed with nine issues in 39.568 s (`serial.log`). In oldest-first the three seed GETs, virtual ages and due order passed. Listener two, client one waited with `EADDRINUSE` after 987 µs with one creation, zero admissions and zero GETs. The intermediate request and validator checks failed before the second dispatch. Both stored attempt checks passed. Only one GET arrived across the two checks and the second document did not receive its candidate. This matches the earlier lost-first-GET control. The failed admission precedes response processing and store commit. Serial execution and exclusive coordination did not prevent it. The other conflict was listener one, client two in PublisherCheckTests at 1,408 µs.

**Withdrawn.** Restored the original fixture and removed the forced-port test together. Reuse solved the explicitly bound case but failed to prevent the actual automatic-port failure. Retaining a more permissive socket option on that evidence would be unjustified. The previous checkpoint's proposed mitigation is superseded.

On restoring exactly the `49d5d59` Swift tree, the focused command above failed with 32 rendering and nine core issues, including the same intermediate and final oldest-first failures (`restored.log`). Twelve reports captured first-client address waits in LinkedListTests. The seven driver commands passed separately. The revert is verified by `git diff --exit-code 49d5d59 -- Sources Tests`. Behavioral verification remains failed on the restored baseline.

### Explicit loopback source with dynamic port

**Paired comparison.** On this host a disposable Network.framework control reproduced the wait without a fixed port, HTTP, storage or Swift Testing. Each listener used the fixture's IPv4 loopback address and dynamic port. Created four serial TCP clients per listener with the same destination, each bounded at three seconds and cancelled after the decisive state. A used default TCP. B set only `requiredLocalEndpoint` to IPv4 loopback with port `.any`. No endpoint reuse. Kept only categories for initial path and connection state.

- `swift .build/issue31/paired.swift` in A B B A order across 24 listeners. Eleven first A clients waited with `EADDRINUSE`, 13 reached ready. Both B clients reached ready on all 24 listeners, including all eleven affected listeners. All final A clients also reached ready. The eleven failures all reported a port on their first path. A first path with a port also preceded five successful first clients.
- `swift .build/issue31/reverse.swift` with B A A B on 24 listeners and `swift .build/issue31/interleaved.swift` alternating the two orders on 32 listeners both passed every connection. Thus the comparison is sensitive to time and order. The first path is not a trusted observation of the bound port. No claim of exhausted ports or a kernel defect.

**Change.** Require the same loopback interface address on the outgoing fixture socket as on the listener. The OS still chooses both ports. This removes implicit source selection without a second attempt, a wider deadline, endpoint sharing or any production policy change. The new test checks both parameters and uses that very client to complete one request through the existing transport. The original factory failed only the local binding assertion at line 211 (`bind-red.log`).

```sh
scripts/test-swift -Xswiftc -warnings-as-errors --filter publisherClientsRequireLoopbackWithASystemSelectedSourcePort
```

Repeated the focused command, strict formatting and seven driver scenarios above. All passed, including 41 rendering and 18 core tests (`bind-focused.log`). The investigation still needs the original selection, Standard and evidence on a future PR merge revision.

### Local verification of explicit binding

**Passed.** On the Swift tree committed as `f0c3ffb`, repeated the three selection commands under [Concurrent loopback source ports](#1-january-2027--m4--concurrent-loopback-source-ports). Oldest-first passed in 0.180 s, 95 parallel in 18.107 s and 95 serial in 22.574 s. As on the failed candidate, Standard ran between parallel and serial. On clean `f0c3ffb`, `scripts/test` passed on its first run with 21 Python checks, the offscreen Debug build, 9 scenes, 349 rendering, 648 core and 26 driver contracts. No address report. See `bind-{oldest,parallel,standard,serial}.log`.

**Inconclusive control.** To separate first contact from the binding choice, `swift .build/issue31/order.swift` ran a paced comparison on 160 fresh listeners with two clients each, at most ten listeners per second. Alternated which client went first in blocks of A B B A. All 80 first and 80 second connections per setting reached ready. Every first path initially lacked a port for the first client and reported one for the second (`order.log`). This control did not encounter the failing condition in either arm. A clean suite alone cannot establish that the binding change eliminates intermittent conflicts.

**Disposition.** The serial failure locates the first missed scheduled GET at client establishment. Explicit loopback binding is a fixture-only mitigation with a deterministic configuration and real transfer check. The underlying OS allocation behavior remains unresolved. Keep #31 open for an independent comparison during a recurrence and the required Standard suite on the exact PR merge revision after `scripts/ci PR_NUMBER`. No push, PR or hosted run here. Cumulative review from `49d5d59` found only the fixture client, its test and this log. Desktop, hardware, packaging and release verification remain separate under #63.

### 1 January 2027 · M4 integration with #124

Reviewed the cumulative changes from `49d5d59`. The combined tree committed as `a477f7c` includes the fixture binding and its regression test plus both investigation logs. Local `scripts/test` passed on the first attempt with 21 Python checks, 9 scenes, 349 rendering tests, 648 core tests and 26 driver contracts. No address conflict was reported in `.build/M4/combined-31-124.log`. This adds one clean run. Recurrence evidence and PR verification remain pending. The [memory investigation](issue-124.md) made no runtime changes.
