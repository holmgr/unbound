# Issue 15 · Separate verification records

## CI corrections

The [last historical M4 checkpoint](m4.md) records a failure at `OpeningStatusTests.swift:43`. Commit `cd554ad` corrected the expectation for the current locale. The launch crash was fixed in `55cd0a9`. Hosted checks gained a wait between link event polls in `2114d67`, a virtual Mac diagram capture in `4bd9c95` and scale-independent pixel sampling in `ff845c7`.

Since `535f779`, pull requests run `core` and `app`. Both [passed on PR 1](https://github.com/holmgr/unbound-pages/actions/runs/51317436900). The [UI lane](../../TESTING.md#ci-lanes) runs on request or an opted-in nightly schedule. Commit `3f92353` moved the full accessibility audits to a separate invocation after the other UI tests. [Issue 5](https://github.com/holmgr/unbound-pages/issues/5) tracks the unresolved timeouts. A passing PR leaves that gate open.

## Verification

26 December 2026 · M4 · Commits `25acbde`, `863cf3b` and `33e827c`. Each issue or pull request can append evidence independently. A shared append point caused unrelated changes to compete for the same lines.

- `python3 Tests/Checks/markdown.py` initially reported three failures when the scanner accepted missing targets and anchors. All four tests passed after validation. `python3 scripts/check-markdown.py` checked 180 local links before the move.
- The comparison below matched all 164 original entries with their order preserved within each milestone. Of the 82 original local links, one stayed in the tracker and 81 moved with the entries.
- In a disposable repository with copies of the tracker and docs, branches `work-401` and `work-402` each added their own `docs/progress/issue-N.md` from the same base. `git merge --ff-only work-401` then `git merge --no-edit work-402` succeeded. Both files survived and `git diff --exit-code HEAD~2..HEAD -- PROGRESS.md` returned zero.
- Local `scripts/verify core` passed with 623 Swift tests, 22 driver checks and 19 supporting Python tests including the four documentation checks. Local log at `.build/issue-15-core.log`. After the move and corrections, `python3 scripts/check-markdown.py` verified 197 local links across 23 documents.
- UI and hardware checks are outside the scope of this documentation and tooling change. Hosted verification remains pending.

Run from the repository root with the pre-move commit available.

```sh
python3 - <<'PY'
from collections import Counter
from pathlib import Path
from subprocess import check_output

old = check_output(["git", "show", "3182096:PROGRESS.md"], text=True)
def entries(text):
    return [s for s in text.splitlines() if s.startswith("- 2026-")]
before = entries(old)
after = []
for number in range(5):
    rows = entries(Path(f"docs/progress/m{number}.md").read_text())
    rows = [s.replace("](../../", "](").replace("](../", "](docs/") for s in rows]
    assert rows == sorted(rows, key=before.index)
    after.extend(rows)
assert len(before) == 164 and Counter(before) == Counter(after)
print(len(after), "entries verified")
PY
```
