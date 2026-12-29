# Issue 20 · Public documentation

## 29 December 2026 · M4 · License and security reporting

Based on `02789ea`. Followed the owner's [publication decisions](https://github.com/holmgr/unbound-pages/issues/19). One license covers the project materials to the extent rights are held. The [security policy](../../SECURITY.md) directs reports to GitHub and asks for synthetic reproduction steps. The public reporting form must be enabled and checked at publication under [#21](https://github.com/holmgr/unbound-pages/issues/21).

The GNU download timed out. Compared [LICENSE](../../LICENSE) byte for byte with the decoded `body` from `gh api licenses/gpl-3.0` (35,149 bytes, SHA-256 `3972dc9744f6499f0f9b2dbf76696f2ae7ad8af9b23dde66d6af86c9dfb36986`). `python3 scripts/check-markdown.py`, `python3 Tests/Checks/markdown.py` and `git diff --check` passed. No app behavior changed.
