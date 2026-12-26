# Issue 14 · Repository introduction

26 December 2026 · M4 · `19fc9a7`

Added a [root README](../../README.md) with the unreleased status, offline and revision choices, build requirements and six local references. The signing note distinguishes test archives from a distributable build. No license or screenshots were added.

- `python3 scripts/check-markdown.py` passed all six README links. `python3 Tests/Checks/markdown.py` passed four checks.
- `test -x scripts/verify` and `bash -n scripts/verify` passed. Both README commands match the [documented checks](../../TESTING.md#ci-lanes). Confirmed Xcode 27.3 (27C47) in the toolchain pin and script, and macOS 14 in all three project configurations.
- `scripts/verify core` and `scripts/verify app` passed locally at `bf00a4b` in the [integrated run](issue-8.md#integrated-verification). `git diff --exit-code bf00a4b -- scripts/verify .xcode-version TESTING.md` confirmed those files are unchanged. Fresh builds are pending the next integrated run to keep concurrent load measurements isolated. This documentation change requires no new device or window checks.

## Documented commands

26 December 2026 · M4 · Fresh integrated runs of `scripts/verify core` at `8be7bd6` and `scripts/verify app` at `3959aae` passed. The [combined results](issue-9.md#integrated-verification) include the 15-second launch check and archive verification. The local archive is ad hoc signed. Distribution remains out of scope.
