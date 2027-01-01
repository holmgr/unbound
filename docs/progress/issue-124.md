# Issue 124 · Reader performance

## 31 December 2026 · M4 · Exploratory lab

**Release evidence pending.** The [reference budgets](../../TESTING.md#initial-performance-budgets) require Apple silicon with 16 GB. This Mac is a Mac14,9, M2 Pro, 32 GB, macOS 27.3 (26C62), Xcode 27.3 (27C47). The baseline is the integrated reader at `e3cbdc6`. These runs use optimized, ad hoc signed, sandboxed development lab processes and ordinary [generated manuals](../fixtures.md#performance-inputs). No installed reader, Release app launch, public server, personal profile or private capture.

The [M0 comparison](../renderer-trial.md#measurements) initially exceeded 2.4 GB. Later peaks fell below 500 MB but all four post-close series still failed. The [extended trial](m0.md) found a briefly retained snapshot and a later decrease. Neither the 60-cycle observation nor a low peak clears a failed 20-cycle series. Keep the existing limits and sampling points.

### Replay

Set `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` as in [bootstrap](../../TESTING.md#bootstrap). For a standalone replay on an idle Mac, run each [renderer procedure](../testing/renderer.md) separately.

```sh
scripts/render-lab benchmark
scripts/render-lab traverse
scripts/render-lab read-memory
scripts/render-lab memory
scripts/render-lab viewport
```

With parallel worktrees, split the same launcher at the build boundary. A local wrapper imported `scripts/render-lab` with `runpy.run_path`, called `build` under the common shared build lock, then called each action with that prebuilt executable. The actions were `benchmark`, `traverse`, `atlas` (read-memory), `memory` and `viewport`. Each batch acquired the exclusive `unbound-m4-124.lock` in the common Git directory and used `python3 scripts/desktop.py launch` for the offscreen process lease. The first batch waited through overlapping builds, a system backup and heavy background CPU use. No measurements from those attempts. Three preflight CPU samples showed no competing builds, tests or heavy work. Each action rechecked activity and backup status. Both locks were released between batches. No onscreen input or screenshots.

### Controls at `53369e0`

The new [viewport trial](../testing/renderer.md#progressive-viewport) checks the source position and vertical line displacement during progressive extraction. Traversal alone draws a new section at each step and cannot establish this. The synthetic supervisor test first failed because the action was missing. It now rejects incomplete or malformed groups, an aborted worker, a reported scroll failure and a single three-point jump on either expansion. The ad hoc signed lab also completed a functional dry run during build activity. Its measurements were discarded.

```sh
python3 Tests/Checks/measurements.py ViewportChecks
python3 Tests/Checks/measurements.py
xcrun swift-format lint --strict -r Sources/UnboundLab
scripts/test-swift -Xswiftc -warnings-as-errors --filter 'ProgressiveReadingTests|reflowPreservesTheCurrentLine|scrollingIntoNewPagesKeepsTheVisibleLine'
scripts/test
scripts/test-swift --skip-build --filter 'ScaleTests|SnapshotBufferTests|DocumentLifetimeTests|ReaderScrollTests|ViewportTests|ReaderRetentionTests'
```

Passed 15 measurement checks, recursive lab lint and five focused Swift tests. The offscreen SwiftUI scene preserved the visible source while scrolling forward and back into adjacent pages. The separate resize check reported at most 0.25 pt displacement. Local Standard passed 640 core, 346 rendering, eight scenes and 26 driver contracts. The follow-up selection passed another 52 checks. Counts overlap. Only the development lab, its supervisor, controls and documentation changed. No reader, extraction, signing or dependency changes.

### Quiet batch · First content and progressive layout

Opening, traversal, read-only and illustrated trials used the original lab at `e3cbdc6`. The viewport trial used the same reader modules with the new probe at `53369e0`. All times below are milliseconds, p95 at the 19th of 20 ordered samples per cell.

| Engine and appearance | Local | Cache | Draw 15 pages | Page down | Reveal match |
| --- | ---: | ---: | ---: | ---: | ---: |
| TextKit 2 Light | 11.60 | 11.99 | 20.78 | 10.10 | 10.94 |
| TextKit 2 Dark | 11.95 | 11.04 | 20.68 | 10.35 | 11.14 |
| WebKit Light | 102.48 | 102.99 | 81.36 | 61.61 | 12.03 |
| WebKit Dark | 102.68 | 102.70 | 79.76 | 61.87 | 12.07 |

**Passed locally.** All eight opening cells were inside the 2,000 ms local and 1,000 ms eligible cache targets. These warm-process intervals end at the first offscreen bitmap. They exclude app startup, OS compositing, network and authentication. The slowest single first draw was 335.52 ms for local WebKit Light. All 300 pages traversed in each engine and appearance. WebKit page-down rose from 34.34 and 34.44 ms in the [historical run](../renderer-trial.md#measurements). The timer includes polling for changed ink. No inference about continuous scrolling or cause from these numbers alone.

**Passed locally.** The TextKit trial drew one, three and seven pages in 20 sections per appearance. Across 80 expansions the visible source stayed fixed. Maximum absolute shift from the first draw was 0.000 pt Light and 0.008 pt Dark as reported to thousandths. No shift reached three points. This samples offscreen layout at publication and does not rule out a transient jump on a display.

### Quiet batch · Illustrated memory

The 32-page, 100 MiB atlas is prepared outside the measured process. Each row is a fresh process with 20 opens. Display rows alternate Light and Dark with the four-page Reader alive while drawing the first and last charts in Original. Peak is the lifetime process high-water mark. Reading is the largest active sample. The four medians cover successive groups of five closes, sampled after 120 ms for display rows and immediately for the read-only control. Values are decimal MB.

| Source and renderer | Peak | Reading | Closed medians | Local result |
| --- | ---: | ---: | --- | --- |
| Cached read without views | 110.81 | — | 5.801, 5.801, 5.801, 5.801 | Passed |
| Local TextKit | 367.00 | 242.99 | 162.088, 165.496, 165.873, 165.185 | Passed |
| Cached TextKit | 298.37 | 241.42 | 162.088, 164.349, 165.398, 165.381 | Passed |
| Local WebKit | 292.65 | 265.95 | 165.611, 166.086, 166.168, 166.233 | Failed growth |
| Cached WebKit | 291.70 | 243.99 | 165.889, 166.250, 168.134, 166.627 | Passed for host only |

**Failed overall.** `memory` exited 1. Local WebKit rose in every group. The cached TextKit final decrease was only 0.017 MB. Preserve full precision in the comparison. The native process includes TextKit and PDFKit. WebKit content and other helpers are outside its host measurement. Do not infer a combined WebKit peak or absence of leaks. The read-only control passed its separate 200 MiB peak and 100 MB closed limits.

### Second quiet batch · Reproduction and Instruments

Repeated `scripts/render-lab memory` and `scripts/render-lab traverse` with the same baseline binary, separate fresh processes, new disposable inputs and the same quiet checks. The first attempt to acquire a second quiet window found high background activity and took no samples.

| Source and renderer | Peak | Reading | Closed medians | Local result |
| --- | ---: | ---: | --- | --- |
| Local TextKit | 366.82 | 245.25 | 162.842, 163.087, 165.348, 165.365 | Failed growth |
| Cached TextKit | 288.06 | 243.70 | 162.186, 164.513, 165.922, 165.873 | Passed |
| Local WebKit | 290.85 | 247.15 | 165.332, 166.168, 167.659, 168.036 | Failed growth |
| Cached WebKit | 291.98 | 270.85 | 165.807, 166.561, 168.199, 169.232 | Failed growth |

**Failed again.** `memory` exited 1. This time the native local series also grew in every group, by 2.523 MB from the first median to the last. The earlier native pass did not reproduce. Local WebKit grew in both batches. No host peak breached 1,000 MB. The near-flat cached read control isolates one part of the work but cannot attribute the retained footprint in the display trials.

Traversal passed its ink, movement and search checks again. Across 20 sections per appearance, p95 draw, page down and reveal were 21.17, 10.27 and 11.05 ms for native Light and 20.74, 10.30 and 11.19 ms for native Dark. WebKit measured 80.01, 61.66 and 11.88 ms in Light and 79.73, 61.86 and 11.98 ms in Dark. The slower WebKit page turn reproduced against the historical observations. It has no separate numeric gate. Keep the comparison open.

**Instruments pending.** After each batch, a separate ordinary `atlas-setup` process received a fresh UUID on stdin. The first diagnostic used the same UUID in a temporary input file. For the second, a fresh `atlas-web-local` process waited for its UUID on stdin while the recorder attached by PID. Each diagnostic ran `atlas-cleanup` with its corresponding UUID. The commands below use placeholders for the lab executable, temporary paths and that one process. No diagnostic samples entered the budget tables.

```sh
xcrun xctrace record --no-prompt --template Allocations --time-limit 40s --output "$trace" --target-stdin "$input" --target-stdout "$output" --launch -- "$lab" atlas-text-local
xcrun xctrace record --no-prompt --template Allocations --time-limit 15s --output "$second" --attach "$worker"
xcrun xctrace export --input "$trace" --toc
xcrun xctrace export --input "$second" --toc
```

Launch left the target suspended beyond the time limit. Interrupted the recorder, stopped only its suspended child and bounded the recorder at 100 seconds. On attach the sandbox worker completed all 20 cycles but the recorder again stalled and was stopped. Both exports exited 10 with zero run tables. No usable allocation evidence. No entitlement changes or production optimization. No trace committed.

### Disposition

**Keep #124 and the #63 performance gate open.** Investigate the native 120 ms retention and WebKit helper totals with functioning Instruments on an isolated profiling Mac. Compare retained PDF pages, snapshot lifetimes and renderer allocations across groups before choosing a change. Recheck the WebKit page turn with a timeline that distinguishes frame delivery from polling. Preserve the 20-cycle test and the thresholds even if a longer run later plateaus.

Repeat on the 16 GB reference Mac with the exact signed candidate and real window lifecycle. Measure visible first content, cold startup, scrolling hitches and progressive transitions separately. Protected memory and visible lock timing require their own capture-free trial. No live VoiceOver trial here per #56. These lab-only changes do not exercise app packaging, native input or the four accessibility audits. Those remain with the release owner. Self-review found no change to the reader or its shipping dependencies. Independent candidate review and release approval remain with #63.

## 1 January 2027 · M4 · Isolating illustrated retention at 49d5d59

**Exploratory only.** Mac14,9, M2 Pro, 32 GB, macOS 27.3 (26C62), Xcode 27.3 (27C47). Same ad hoc sandbox, optimized ordinary lab and synthetic atlas as above. Each build, measurement and profiling batch held the shared cross-worktree Python `fcntl.flock(LOCK_EX)` on the coordination file. Offscreen runs additionally used `python3 scripts/desktop.py launch`. Released between batches. No competing project builds during measurements. System backup and media analysis were active, so discard this batch for quiet or reference acceptance.

Used the split launcher above with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`, `build` once, then `atlas(binary)` and `memory(binary)` (equivalent to `scripts/render-lab read-memory` and `scripts/render-lab memory`). Unmodified 20-cycle host measurements, decimal MB. Both commands passed locally under load.

| Trial | Peak | Reading | Closed medians at the standard sampling point |
| --- | ---: | ---: | --- |
| Cached read | 110.90 | — | 5.882, 5.882, 5.882, 5.882 |
| Local TextKit | 398.30 | 374.49 | 159.974, 166.053, 166.348, 165.709 |
| Cached TextKit | 370.31 | 243.57 | 162.252, 164.595, 166.102, 165.938 |
| Local WebKit | 353.34 | 264.85 | 167.118, 167.872, 168.757, 166.430 |
| Cached WebKit | 293.09 | 269.86 | 166.430, 169.183, 169.150, 168.347 |

### Instruments startup

A disposable `/bin/sleep 25` control with a five-second Allocations attach reached its deadline and reported a restricted system target. TOC export timed out after 15 seconds. The actual lab took a different path. With a fresh atlas UUID, run setup, start the ordinary worker waiting for stdin, attach after one second and supply the UUID five seconds later.

```sh
xcrun xctrace record --no-prompt --template Allocations --time-limit 12s --output "$trace" --attach "$worker"
sample "$recorder" 1 -file "$temporarySample"
DevToolsSecurity -status
```

The worker completed 20 local TextKit cycles. Sixteen seconds after worker exit the recorder was still starting. Its one-second sample showed the MemoryPlugin calling `XRLocalDevice taskForPid:` → `XRAuthorizationCreateWithPrivileges` → `AuthorizationCopyRights` and waiting synchronously for a reply. Developer mode reported disabled. Stopped the recorder by handle after SIGINT plus ten seconds and ran atlas cleanup. **Allocation trace pending** on a Mac with profiling authorization. Longer atlas runs cannot resolve this startup wait. No system policy, signing or entitlement changes.

### Component controls

In a disposable copy of [AtlasTrial](../../Sources/UnboundLab/AtlasTrial.swift), keep local open, four-page slice, alternating scheme, window, close and 120 ms sleep identical. Build with the same launcher. Before presenting the surface, allow a return immediately after slicing. For Reader only, return before constructing Original. For Original only, substitute an empty NSView for the Reader branch. For no bitmap, omit only `checkChart(draw(original))` and its autorelease pool. Keep both page visits and page-index assertions. Full controls include the usual ink or Find and both chart checks.

Track each host, session, Reader surface, Original surface, PDFView's document and visited pages in six process-wide weak `NSHashTable` collections. Observe the document and its page after each successful page-index check. After each normal footprint sample, call `malloc_zone_statistics(nil, &stats)` and count each table's `allObjects`. Reuse the normal supervisor setup and cleanup with fresh UUIDs per batch, one process per row. Run each variant as `"$lab" atlas-text-local` or `"$lab" atlas-web-local` with that UUID on stdin. Compute footprint medians with `scripts/measurements.py` and separately take medians of `stats.size_in_use` for the same groups. The probes add work and can change timing. These are diagnostic comparisons only.

| Local variant, 20 closes each | Footprint medians (MB) | First → last live malloc median (MB) | Closes with one document and two pages |
| --- | --- | --- | ---: |
| Slice only | 7.849, 7.881, 7.914, 7.914 | 2.480 → 2.498 | — |
| TextKit only | 10.388, 10.421, 10.421, 10.470 | 4.404 → 4.456 | — |
| WebKit only | 14.009, 13.206, 13.272, 13.583 | 4.961 → 5.343 | — |
| Original only | 162.235, 163.317, 195.593, 170.165 | 58.552 → 76.100 | 20 |
| TextKit + Original without explicit chart bitmap | 153.404, 176.358, 152.012, 149.145 | 32.482 → 51.782 | 18 |
| Full TextKit | 161.351, 196.740, 164.578, 190.842 | 60.525 → 77.573 | 19 |
| Full WebKit | 166.807, 167.954, 169.232, 170.362 | 59.710 → 66.867 | 20 |

No surviving tracked host, session or surface in any of 140 samples. The WebKit surface here is the trial wrapper. Its inner web view and helper processes were not counted. Original alone reproduced the high residual footprint. Removing explicit bitmap drawing did not eliminate it. The weak observations show at most one document and two visited pages at a time. They do not measure other pages or prove a leak. The anonymous [snapshot buffer](../../Sources/UnboundCore/Extraction/SnapshotBuffer.swift) is outside malloc, so live malloc bytes alone cannot account for the retained footprint.

### Paired observations after the same closes

Rebuild the diagnostic lab with this additional sampling sequence after the regular sample and weak counts. On closes 5, 10, 15 and 20 only, sleep for another 180, 600 and 1,100 ms in sequence, recording footprint, malloc statistics and weak counts after **each** sleep. These are nominal cumulative delays. Keep the 120 ms observation. The extra idle intervals change the next cycle's starting state, so never substitute this procedure for the gate.

| Full local process | 120 ms MB | 300 ms MB | 900 ms MB | 2,000 ms MB |
| --- | --- | --- | --- | --- |
| TextKit | 168.07, 170.79, 168.63, 174.43 | 55.13, 57.89, 55.80, 61.59 | 37.55, 37.14, 37.24, 44.09 | 22.12, 22.50, 22.56, 22.69 |
| WebKit | 171.77, 171.67, 171.80, 171.61 | 58.95, 58.85, 56.49, 56.30 | 58.69, 58.84, 56.49, 56.30 | 43.17, 43.40, 43.52, 43.32 |

At all eight checkpoints the tracked document and two pages were present at 120 ms and gone by 300 ms. The corresponding roughly 111–115 MB decline is consistent with the earlier [queued snapshot observation](m0.md). This explains much of the level at 120 ms. It does **not** explain the smaller upward trend. Across the four groups the 120 ms medians were 162.530, 170.722, 171.017, 173.622 MB for TextKit and 171.624, 171.591, 171.755, 171.607 MB for WebKit. TextKit still showed successive increases.

Repeated the same paired sequence for the component controls. Comparing live malloc statistics **two seconds** after closes 5, 10, 15 and 20 gives a separate lead for profiling. These are allocator-reported bytes in use, distinct from physical footprint.

| Local variant | Live malloc MB | Change in live blocks, close 5 to 20 |
| --- | --- | ---: |
| Full TextKit | 59.545, 60.367, 60.598, 61.171 | +27,668 |
| Full WebKit | 60.591, 61.331, 61.739, 61.757 | +21,902 |
| Original only | 58.115, 58.691, 59.380, 59.883 | +31,493 |
| TextKit only | 4.393, 4.357, 4.373, 4.260 | −1,337 |
| WebKit only | 5.011, 5.130, 5.142, 5.232 | +3,154 |

**Disposition.** Prioritize Original in Allocations. It reproduced the larger live-block increase without either Reader implementation. Compare generations surviving the two-second checkpoints against Reader alone, including allocation stacks for small blocks. Investigate the smaller WebKit-only increase separately with helper attribution. One series per variant under system load cannot distinguish caches from leaks or identify the allocating call site. No confirmed production defect or justified fix yet. Kept the standard 20 cycles, 120 ms sample and thresholds intact. No delayed sampling in the gate, cache flushing or speculative renderer change.

**Passed locally.** After removing temporary instrumentation, `scripts/test` passed 21 Python controls, nine scenes, 349 rendering tests, 647 core tests and 26 driver contracts. Rechecked the completed log with `python3 scripts/check-markdown.py` and reviewed the evidence-only diff. No changes to the app, lab, project, permissions or dependencies. No PR or CI run.

**Pending for #124 and #63.** Repeat on a quiet authorized profiling host and a 16 GB reference Mac. Recheck combined helper peaks, protected and signed runs, visible startup, scrolling, page turns and progressive layout on the final candidate. Earlier latency and viewport observations above remain exploratory. This memory investigation did not rerun them. Keep the release hold and independent review with #63.

## 2027-01-01 · M4 illustrated memory follow-up for #63

**Hold.** Reproduced the [#132 failure](issue-63.md) on main `e5d4720` on Mac14,9, 32 GiB, macOS 27.3 (26C62), Xcode 27.3. Ordinary synthetic lab only. Serialized heavy work with the native investigation using the shared verification lock. Logs below are under ignored `.build/mem63/`.

**Baseline failed.** `scripts/render-lab memory` exited 1 (`base.log`). Across the four groups of five closes, TextKit local measured 164.087, 165.234, 166.118, 166.315 MB. TextKit cached and WebKit cached also increased in every group. Peaks in local and cached order were 369.69 and 288.74 MB for TextKit, 291.31 and 292.14 MB for WebKit excluding helpers.

**Allocations pending.** Repeated the [attach procedure](#instruments-startup) against the ordinary TextKit local worker with a 15-second recorder limit, supplying its UUID after six seconds. The worker finished 20 opens. After another 12 seconds the recorder still waited in `XRLocalDevice taskForPid:` → `AuthorizationCopyRights` (`sample "$recorder" 1`). `DevToolsSecurity -status` reported disabled. Stopped the recorder by handle after SIGINT plus six seconds and ran atlas cleanup (`profile.log`). No usable recording and no changes to permissions. The same authorization step is required before either component can supply allocation stacks.

**Diagnostic design.** Added [separate local controls](../testing/renderer.md#isolate-illustrated-retention) so the component comparison can be repeated without editing the worker. Kept delayed observations outside the 120 ms budget. Track weak identities across cycles, including descendant views and their backing layers. Use a separate record type and reject mixed batches in both directions. The first implementation accepted mixed output in the budget parser. Independent review suggested this negative control and the new assertion failed before the parser change.

**Passed diagnostic checks.** `python3 Tests/Checks/measurements.py` passed 16 tests including incomplete, duplicated, reordered, malformed and mixed samples and cleanup. `scripts/render-lab retention` completed all 60 opens (`paired.log`). Each row below shows live malloc blocks two seconds after closes 5, 10, 15 and 20. MB are malloc bytes in use, distinct from physical footprint.

| Local component | Close 5 | Close 10 | Close 15 | Close 20 | MB at 5 → 20 |
| --- | ---: | ---: | ---: | ---: | --- |
| TextKit | 27,296 | 27,127 | 27,254 | 25,952 | 4.400 → 4.273 |
| Original | 73,470 | 84,397 | 86,057 | 97,528 | 58.074 → 59.301 |
| Both | 76,334 | 91,336 | 101,131 | 105,851 | 59.430 → 60.767 |

All 40 Original observations at 120 ms saw one document and two pages. Original alone had five surviving views and five backing layers each time. All four weak counts reached zero at all 12 two-second checkpoints. In an initial control before requiring the observed PDFView to expose a document and current page (`controls.log`), block changes were −1,359, +31,916 and +26,357 respectively. This narrows the search beyond the surface wrappers. Other allocations can outlive those views. Aggregate counts cannot distinguish a cache from a leak or identify which individual blocks survive.

### Narrowing the Original workload at `48a8349`

**Memory retest failed.** `scripts/render-lab memory` exited 1 (`after.log`). TextKit local measured 164.201, 166.364, 166.381, 166.299 MB. TextKit cached measured 164.005, 165.807, 165.987, 166.151 MB and WebKit cached 166.709, 169.461, 169.789, 169.920 MB. WebKit local flattened in the last group. Peaks in local and cached order were 370.46 and 288.98 MB for TextKit, 289.46 and 292.29 MB for WebKit excluding helpers. Local variability does not clear the earlier failures.

**Disposable comparisons.** In an ignored copy of the diagnostic worker, run `scripts/render-lab retention` with three Original variants per batch in place of text, original and both respectively. Omit Reader construction and explicit bitmap drawing throughout. Keep the four-page slice, ordinary window, first-page warning, alternating appearances, page-index checks on displayed pages, 20 cycles and paired waits. Use zero-based indices below. Each display normally follows an awaited session `showPage`. For the empty view only, issue both session requests without installing a PDF. Compare live block counts two seconds after closes 5 and 20.

| Batch | Original visits | Blocks at 5 → 20 | Change |
| --- | --- | --- | ---: |
| `extra.log` | Empty view, requests 0 and 31 | 21,260 → 19,906 | −1,354 |
| | 0 | 44,860 → 44,298 | −562 |
| | 0 then 31 | 65,347 → 85,992 | +20,645 |
| `visits.log` | 0 then 0 | 61,294 → 75,197 | +13,903 |
| | 0 then 1 | 64,106 → 81,978 | +17,872 |
| | 31 | 44,885 → 46,251 | +1,366 |
| `second.log` | 0 then await `showPage(0)` only | 61,104 → 71,437 | +10,333 |
| | 0 then display the same snapshot synchronously | 44,932 → 45,298 | +366 |
| | 0 then sleep 10 ms | 64,321 → 86,566 | +22,245 |

For the last batch, keep the same page-index check and weak observation after the second action in each case. The sleep alone reproduced a large live-block increase without navigation, another extraction or a second display. Prioritize a single displayed page with and without that suspension in Instruments. Compare allocation stacks for surviving generations against the TextKit control. Avoid inferring a cause from timing. Even the single page 0 trial rose from 20.506 to 53.353 MB in malloc bytes while its block count fell slightly. The sleep case rose from 31.283 to 46.014 MB while physical footprint went from 21.513 to 22.103 MB. These measurements answer different questions.

**Verification and disposition.** `scripts/test` passed 21 Python checks, Debug build, nine scenes, 349 rendering tests, 648 core tests and 26 driver contracts (`standard.log`). Independent read-only recheck of `e5d4720..48a8349` found no remaining actionable issues. Self-review and `python3 scripts/check-markdown.py` passed. No production changes, permission changes or gate adjustments. Keep #63 on hold pending allocation attribution, consistent memory results, combined WebKit helper accounting, protected and signed runs on the 16 GB reference Mac and the other candidate requirements.
