# Issue 37 · Offline availability

## 31 December 2026 — M4 implementation baseline

- Baseline `21dd0c1`. The branch started clean. [Issue 37](https://github.com/holmgr/unbound/issues/37) is open and optional for M4. [Issue 35](https://github.com/holmgr/unbound/issues/35) is closed. Its independent source listings and catalog recovery gate govern the check.
- Visible Library rows already inspect their own default revision. The intended change checks every requested linked pin in the authorized catalog, including paused and offscreen pins. Use the same body integrity and cache policy rules with one inspection in flight. Invalidate the report when it can no longer support its claims.
- Verify with a controlled request counter, a virtual clock, cold reopen, catalog-state comparisons and isolated Library UI checks. Live VoiceOver trials follow [issue 56](https://github.com/holmgr/unbound/issues/56).
