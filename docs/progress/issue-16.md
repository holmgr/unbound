# M4 · Verification guides by area

26 December 2026 · [Issue 16](https://github.com/holmgr/unbound-pages/issues/16) · Mac14,9, macOS 27.3 (26C62), Xcode 27.3 (27C47).

- `9b19659` moved the procedures into five guides. The [index](../../TESTING.md#test-procedures-by-area) retains the original headings so existing links still reach the relevant guide. The evidence table, budgets, privacy rules and milestone gates remain in the index.
- `0aaacc3` added navigation and clarified that every pull request runs core and app. App changes still require a separate full UI run before merge.
- The comparison below failed before the split because no guides existed. It passed after each commit. All 24 original headings remain, all 29 shell lines and 73 filters appear once each, and all 212 inline code occurrences have their original counts. Some lane names already occurred more than once.
- `python3 Tests/Checks/markdown.py` passed four tests. `python3 scripts/check-markdown.py` checked 312 local links before this record. `git diff --check b475421` passed.
- A trial merge with [#25](https://github.com/holmgr/unbound-pages/pull/25) at `4605c43` found one conflict in the native app section. In a disposable export, keeping its focused scene and desktop instructions in the index and applying its three native app edits in the app guide preserved all 26 headings, 34 shell lines, 224 inline spans and 73 filters from that branch. The link checker passed there too. Recheck against the actual merge base when integrating.
- Local `scripts/verify core` passed on `0aaacc3` with 668 Swift tests, 24 driver tests and 27 supporting checks. The local log is at `.build/batch-core.log`. Hosted checks are pending. This change only moves and clarifies documentation, so it needs no additional hardware or window checks.

## Replay the comparison

Run from the root of this branch with the original commit available.

```sh
python3 - <<'PY'
from collections import Counter
from pathlib import Path
import re, subprocess

old = subprocess.check_output(["git", "show", "b475421:TESTING.md"], text=True)
index = Path("TESTING.md").read_text()
guides = sorted(Path("docs/testing").glob("*.md"))
new = "\n".join([index] + [path.read_text() for path in guides])
assert len(guides) == 5
def inventory(text):
    blocks = re.findall(r"^```sh\n(.*?)^```$", text, re.M | re.S)
    prose = re.sub(r"^```sh\n.*?^```$", "", text, flags=re.M | re.S)
    return {
        "shell lines": Counter(line for block in blocks for line in block.splitlines() if line.strip()),
        "inline spans": Counter(re.findall(r"`([^`\n]+)`", prose)),
        "filters": Counter(re.findall(r"--filter [^`\n]+", text)),
    }
before, after = inventory(old), inventory(new)
for key in before:
    assert before[key] == after[key], key
    print(key, sum(before[key].values()))
headings = re.findall(r"^#+ .+$", old, re.M)
assert all(index.splitlines().count(h) == 1 for h in headings)
print("original headings", len(headings))
PY
```
