# Issue 20 · Public documentation

## 29 December 2026 · M4 · License and security reporting

Based on `02789ea`. Followed the owner's [publication decisions](https://github.com/holmgr/unbound-pages/issues/19). One license covers the project materials to the extent rights are held. The [security policy](../../SECURITY.md) directs reports to GitHub and asks for synthetic reproduction steps. The public reporting form must be enabled and checked at publication under [#21](https://github.com/holmgr/unbound-pages/issues/21).

The GNU download timed out. Compared [LICENSE](../../LICENSE) byte for byte with the decoded `body` from `gh api licenses/gpl-3.0` (35,149 bytes, SHA-256 `3972dc9744f6499f0f9b2dbf76696f2ae7ad8af9b23dde66d6af86c9dfb36986`). `python3 scripts/check-markdown.py`, `python3 Tests/Checks/markdown.py` and `git diff --check` passed. No app behavior changed.

## 29 December 2026 · M4 · Reader introduction

At `fc632a9`, ran `scripts/ui preview reader` and `scripts/ui preview library` with Xcode 27.3 (27C47). The first restricted run ended before any Swift test completed. With access to the build caches both commands passed (one and three cases). Selected the unedited 880 pt Light Continue Reading window from the Library run. It shows a synthetic cover, the saved page and offline status together. Checked the visible content and PNG metadata for personal information. No private window or installed library was used.

Moved personal build guidance and the configuration table to the [app guide](../testing/app.md#use-unbound-while-developing). Verified the shared scheme uses Debug for Run, DevRelease for Profile, UITest for Test and Release for Archive. Checked the current summary against #10, #42, #44 and #41 without changing milestone or release status.

`python3 scripts/check-markdown.py`, `python3 Tests/Checks/markdown.py`, `python3 Tests/Checks/personal_build.py` and `git diff --check` passed. The clean `scripts/test` run belongs to the revision review in #21. No installation, signing trial or release launch.
