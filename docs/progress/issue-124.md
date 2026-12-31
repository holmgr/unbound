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
