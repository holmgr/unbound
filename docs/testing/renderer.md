# Rendering and reading quality

Run commands from the repository root after [bootstrap](../../TESTING.md#bootstrap). Follow the [rules for sensitive runs](../../TESTING.md#sensitive-test-runs-and-https).

## Renderer experiments

Run `scripts/render-lab ordinary` on a logged-in Mac after setting DEVELOPER_DIR as described in [bootstrap](../../TESTING.md#bootstrap). It builds an optimized ad hoc sandboxed lab in an isolated bundle and uses generated pages. Verify the six ordinary previews under `.build/RenderProof/` locally. Compare the selected passage after changing appearance, the WebKit search result, the unchanged Original diagram and its surrounding canvas. The lab checks canvas pixels, the diagram's blue fill and command results. The lab's network client entitlement allows WebKit's content process to start on this Mac. The HTML has a restrictive content security policy, uses a nonpersistent store and blocks navigation. No server is involved. Keep the experiment targets out of the app.

Run `scripts/render-lab protected` separately. The supervisor pipes an ephemeral marker to each child and checks the output in memory. An intentionally failing control must report only a failure code. The lab tests two private sessions alongside an ordinary window, both renderers, Original, revocation during loading and an abrupt child exit. It scans regular files and names in its dedicated container and sandbox temporary directory during use, after lock and on fresh launches after normal exit and SIGKILL. It never follows links or captures private windows. No XCTest, result bundle, private trace or image. This probe can detect literal UUIDs, UTF-16 variants and base64 in readable files. It cannot prove the absence of other encodings, OS-managed data outside the container or content in memory. Test authentication here is injected. Real Keychain access, visible lock timing, full accessibility and system lifecycle checks remain separate.

## First-page timings

Run `scripts/render-lab benchmark` while the Mac is idle. Two separate Release sandbox processes use the same [300-page manual](../fixtures.md#performance-inputs). Each process interleaves 20 repetitions of local open and eligible cache reopen, each in Light and Dark. A new window session and reading surface are created each time. The interval starts immediately before the shared open command and ends after the first page’s offscreen bitmap is available. The lab rejects missing text, an unexpected warning, a blank draw, incomplete groups and a 19th ordered sample above the budget. It prints only timing summaries. Local open includes file coordination and hashing. Cached reopen includes policy, database and body verification. The timer excludes fixture preparation, process startup, window construction, post-draw checks, OS compositing and network. These are warm process experiments. Repeat on the reference Mac with the signed reader and measure launch separately.

## Large-document traversal

Run `scripts/render-lab traverse` in an idle session. Separate Release sandbox processes traverse all 300 pages in Light and Dark. Each trial draws 15 new pages, sends a page-down command to the document view, then selects a phrase on the last page of the section. Each action must produce a legible bitmap and the last two must change the sampled ink mask. No images are saved. The shared search and source mapping run before the clock starts. The 19th of 20 ordered samples per action includes offscreen drawing and pixel checks. WebKit searches for the phrase again in its own view. TextKit reveals the shared match by source position. Screen compositing, continuous scroll hitches, real keyboard delivery and VoiceOver still need on-screen evaluation.

### Progressive viewport

Run `scripts/render-lab viewport` on an idle Mac. The optimized sandbox lab draws the native Reader on the middle page of each 15-page section in Light and Dark. On the first draw it scrolls into the text. The shared progressive reader then delivers three and seven pages around that page. The lab checks the session anchor, the visible source position and the ink on all three draws. It measures the same character's vertical distance from the top of the visible text before and after each expansion. Only the initial draw requests a scroll.

Require all 20 sections and both expansions per appearance. A changed visible position fails even if the line height stays the same. A shift of three points or more fails the [existing reflow tolerance](../../Tests/UnboundRenderingTests/ViewportTests.swift). Inspect smaller shifts too. This offscreen check cannot establish what happens between draws or during continuous input. Check visible scrolling with Instruments on the signed candidate separately.

## Cached read memory

Run `scripts/render-lab read-memory`. A separate setup process writes a disposable [100 MiB atlas](../fixtures.md#performance-inputs) and eligible ordinary cache entry. A fresh Release process checks the opening page and graphics warning on 20 consecutive cached opens. Reject a high-water mark equivalent to two uncompressed bodies (200 MiB) and any group of five closes with a median footprint of 100 MB or more. This isolates storage and extraction from the display views. Compare with the full 1 GB process and renderer gate separately.

## Illustrated memory trial

Run `scripts/render-lab memory` with free space for both local and cached copies. A separate setup process writes a disposable [atlas](../fixtures.md#performance-inputs). Each engine and source pair gets a fresh Release process. Each performs 20 open and close cycles alternating Light and Dark. Keep the four-page Reader surface alive when drawing the first and last charts in Original. Require the warnings and blue bars. Take the process high-water mark from TASK_VM_INFO and measure the remaining footprint 120 ms after each close. The report uses decimal MB. Reject a peak of 1,000 MB or more and flag successive increases in all four five-cycle medians for investigation. Inspect any additional growth with Instruments. TextKit and PDFKit run in this process. WKWebView includes additional processes that this command cannot attribute. Require separate combined measurements before accepting WebKit. Repeat for protected inputs and the signed app before release.

### Isolate illustrated retention

Run `scripts/render-lab retention` separately. Three fresh ordinary processes open the same local atlas 20 times each. All extract the four-page slice. TextKit alone checks ink, Original alone checks both charts and the combined control does both. Each reports process footprint, malloc bytes in use, live block count and weak counts for observed views, backing layers, PDF documents and current pages across all opens. A count of zero covers only objects observed in the view tree at draw time. Malloc excludes some mappings and its totals cannot identify allocation sites.

Compare the nominal 120 ms observation with the two-second observation on closes 5, 10, 15 and 20. The extra waits and instrumentation affect later cycles. These records cannot pass the memory gate. Use Allocations on an authorized profiling Mac to compare surviving generations at the same checkpoints.

## Reading-quality checks

Run `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'Corpus|DocumentProofTests|WordScoreTests'` for the [corpus and negative controls](../fixtures.md#reading-quality-corpus). The same cases run in `scripts/verify core` and the optimized and sanitizer suites. Read each document's word errors and count separately. A short document cannot be offset by high accuracy in a longer one. Keep the separately required order, source geometry and Original checks even when word accuracy passes.

The core, release and sanitizer lanes keep individual held-out regression counts under ignored `.build/Quality/` with UTC, lane and unique suffix. Only the five allowlisted numeric result lines enter those files. Incomplete and duplicate counts fail verification. Counts by themselves do not establish that the associated run passed. Check the command's exit status and remaining tests.

## Local PDF survey

`scripts/render-lab survey "$folder"` measures the R set in a dedicated local directory outside the checkout. Use `scripts/render-lab survey "$folder" --reserved` only for an intentional evaluation of the X set. Follow the [survey protocol](../fixtures.md#local-survey-inputs) before either run. Keep the directory, mapping and raw results outside the repository. Never run either command on personal data or put publisher PDFs in CI.

Run `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'SourcePDFTests|DocumentPermissionTests'` and `python3 Tests/Checks/measurements.py`. The latter builds and signs a temporary Release lab and exercises both commands with generated PDFs. Expect the damaged file to yield `invalid`, the marked single-page file to report 18 source and mapped characters, and the oversized file to yield `tooLarge`. The tests also exercise a stalled or failing process, output rejection and marker checks. Both suites run in `scripts/verify core`. Use `scripts/verify app` to check exclusion of the lab and fixtures from the archive.
