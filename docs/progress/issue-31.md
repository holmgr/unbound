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
