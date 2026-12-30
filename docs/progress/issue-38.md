# Issue 38 · Mac rehearsal

## 29 December 2026 · M4 preparation

[Issue 38](https://github.com/holmgr/unbound/issues/38) and [the six tasks](../testing/rehearsal.md) support the [Mac decision](issue-63.md). Mac14,9, 32 GB, arm64, macOS 27.3 (26C62), Xcode 27.3 (27C47), `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`. All files and publisher responses were synthetic. No external servers, live credentials or private captures.

- **Passed** at `d5630c8` and `27380059ce2b3eb60ce3516ece637910c143a973`. Ran the [terminal commands](../testing/rehearsal.md#observer-checks) from the repository root. Discovery and schema returned version 1. All 13 named scenarios exited 0 in isolated profiles.
- **Expected failure** at both revisions. Seed 38 returned exit 1, step 2, `timeout`, 12 virtual ms, state `empty`. Parsed and checked the emitted command against the expected argument list before resubmitting its canonical JSON. The resulting object and exit code matched exactly. No raw failures or document content required.
- **Passed** `python3 Tests/Checks/rehearsal.py` at each integration step. `ea0017f` generated four editions in independent temporary directories. `b12dc8d` added optional performance inputs. `2738005` confined interpreter scratch work and printed just one output path even with a directory search path. All four final checks passed, including byte comparison and PDFKit page counts of 4, 5, 5, 3, 300 and 32. `bash -n scripts/rehearsal-fixtures` passed. No application changes for fixture generation.

| Task | Local rehearsal at `2738005` | Acceptance still pending |
| --- | --- | --- |
| 1 | `reader-smoke` 16 steps, `local-restart` 4, `bookmarks` 14. See the [diagram checks](issue-63.md#29-december-2026--independent-review-follow-through). | First-time reader, real input and signed file access |
| 2 | `cold-restart` 4, `linked-storage` 11, `lease-restart` 2. Child termination and new processes for restart cases. | Actual process quit, isolated offline relaunch, pin clarity and both views |
| 3 | `linked-refresh` 16 with a recreated store, `offline-version` 2 with separate processes, `linked-online` 12. | Deferred and ambiguous choices on the final revision and human understanding |
| 4 | `linked-schedule` 14, `policy-restart` 3. [Injected failure matrix](issue-63.md#29-december-2026--m4-baseline) supplementary. | Controlled HTTPS, attended failures, live status and [intermittent linked checks](issue-31.md) |
| 5 | `private-lock` 33 and `private-removal` 3 with injected services. | [Owner trial](https://github.com/holmgr/unbound/issues/22), [VoiceOver](https://github.com/holmgr/unbound/issues/56), protected hardware and visible cover |
| 6 | All scenarios, negative control and deterministic replay on this Mac. | Clean hosted macOS worker |

**Hold.** No participants were recruited or observed. There are no human outcomes, interventions or coaching results to report. Rehearse again on the final integrated revision. The [real PDF survey](issue-12.md) remains separate.

## 30 December 2026 · Automatic resume integration

At `a508edc18f637c789f4257d99b848c7d47a9c5f9`, `scripts/test` passed. Replayed the [six-journey controls](../testing/rehearsal.md) using the existing `.build/debug/unbound-driver` executable in place of the Swift launcher. Discovery and schema v1 matched 55 commands and 13 bundled scenarios. All passed. Local reading used reader-smoke (16 steps), local-restart (4) and passage-resume (19). Offline and refresh used cold-restart (4), linked-refresh (16), offline-version (2), linked-storage (11), linked-online (12), linked-schedule (14), policy-restart (4) and lease-restart (2). Private-lock (33) and private-removal (3) used injection and no captures. The deliberate timeout and its replay were identical, exit 1, step 2, seed 38, 12 ms and empty state. `bash -n scripts/rehearsal-fixtures` and `python3 Tests/Checks/rehearsal.py` (4) passed. Redacted counts in `.build/M4/rehearse-38-a508edc1.log`. The table’s earlier personal bookmark exercise is retired. No hardware, first-time reader or hosted result is implied.
