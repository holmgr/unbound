# Issue 23 · Measure line movement during resize

26 December 2026 · M2 · Mac14,9, Apple M2 Pro, 12 logical CPUs, 32 GB, macOS 27.3 (26C62), Xcode 27.3 (27C47).

## Observation

[Hosted run 51280819802](https://github.com/holmgr/unbound-pages/actions/runs/51280819802) reported a resize expectation failure on macOS 27.0.1. The original filter hid which width failed and by how much. The unchanged [rendering test](../../Tests/UnboundRenderingTests/ViewportTests.swift) passed here at `0661ed3`.

[NativeReader](../../Sources/UnboundRendering/NativeReader.swift) captures the visible source position and its distance from the clip view’s top before resizing. It tiles the view, ensures layout for the bounded text slice, asks TextKit to lay out the viewport and scrolls the source line back to its saved distance. The test measures the same source character independently with `firstRect`. The original assertion still runs immediately after the resize layout. Two additional offscreen windows check the position both then and after an extra TextKit viewport pass. Every reading must stay strictly below four points of displacement from the original baseline.

- `420e8c7` added a narrowly filtered report of scale, width and absolute distance for the synthetic manual. `python3 Tests/Checks/test_output.py` first failed to retain the new record, then passed all six checks. Rejected controls include private markers, arbitrary widths and unbounded values.
- `baee53e` added the extra viewport pass and simulated pixel grids. A deliberately incorrect 1× control failed the text view’s backing conversion check. The refined result first failed the output filter test. Both checks passed after correction. The attached screen is 2× only. The 1× and 2× controls override the offscreen window’s backing scale and verify pixel conversion on the text view. A physical 1× display and the hosted Mac remain separate checks.

## Results

The two series each passed 50 consecutive invocations without retries. The first ran without added CPU workers in 80.9 seconds. The second ran with four workers in 84.4 seconds. The filtered records in `.build/issue23-idle.log` and `.build/issue23-load.log` each contain 50 passing summaries and 500 measurements. Each cell below was identical across both series at the reported precision.

| Window | 500 pt immediately | 500 pt after layout | 1010 pt immediately | 1010 pt after layout |
| --- | ---: | ---: | ---: | ---: |
| Native 2× | 0.000 pt | — | 0.000 pt | — |
| Simulated 1× | 0.250 pt | 0.250 pt | 0.250 pt | 0.250 pt |
| Simulated 2× | 0.000 pt | 0.000 pt | 0.000 pt | 0.000 pt |

No observed shift approached the limit or changed on an extra viewport pass. These results do not establish the cause of the hosted failure or exclude a later asynchronous change. Keep the existing renderer and immediate measurement. Follow the logged scale, width and displacement on any recurrence. The normal integrated core check and hosted PR run remain pending at this checkpoint.

## Replay

Run from the root with a free Mac. Each series starts a fresh test process 50 times. Stop at the first failure and retain the filtered diagnostic. The second series adds four CPU workers, each with a four-minute lifetime cap. The test deadlines and production renderer are unchanged.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/test-swift -Xswiftc -warnings-as-errors --filter reflowPreservesTheCurrentLineAcrossNeighborExtractionStyleAndResize
python3 - <<'PY'
import subprocess
import sys

test = "reflowPreservesTheCurrentLineAcrossNeighborExtractionStyleAndResize"
load = "import time\nend = time.monotonic() + 240\nwhile time.monotonic() < end: pass"
for count in (0, 4):
    workers = []
    try:
        for _ in range(count):
            workers.append(subprocess.Popen([sys.executable, "-c", load]))
        for _ in range(50):
            subprocess.run(["scripts/test-swift", "--skip-build", "--filter", test], check=True, timeout=20)
            assert all(worker.poll() is None for worker in workers)
    finally:
        for worker in workers:
            worker.terminate()
        for worker in workers:
            worker.wait(timeout=5)
PY
```

## Combined core verification

26 December 2026 · M4 · At `aed1dc9` the integrated `scripts/verify core` passed 651 Swift tests, 23 driver checks and 27 supporting checks. The output reproduced the ten expected line measurements. See `.build/batch3-reflow-core.log`. At `8be7bd6` the same measurements passed with the removal code present. The first sanitizer run on the combined changes failed a different local file review case, then passed in isolation and in a full control run. See the [combined results](issue-9.md#integrated-verification). Hosted PR checks remain pending.
