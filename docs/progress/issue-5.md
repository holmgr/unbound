# Issue 5 · Diagnose incomplete accessibility audits

## Baseline

26 December 2026 · M4 verification · `028cf76` · Mac14,9, macOS 27.3 (26C62), Xcode 27.3 (27C47). Set `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`. `xcodebuild -checkFirstLaunchStatus` returned 0 and `DevToolsSecurity -status` reported disabled. The session was logged in and unlocked with the primary display awake at the checks. No restart or system setting change was made. Continuous visibility and occlusion were not independently observed.

On the ordinary UITest fixture, run the following from the checkout. The first call builds and tests. Subsequent isolated attempts can use `test-without-building` in place of `test` on the same revision.

```sh
xcodebuild -project Unbound.xcodeproj -scheme Unbound -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/DerivedData test -testPlan Ordinary -parallel-testing-enabled NO -only-testing:UnboundUITests/WelcomeTests/testWelcomeAccessibility
```

- The complete welcome audit passed in both appearances on three separate runs in 28.304, 18.198 and 6.396 seconds. The gap between the last Light button query and termination was 16.51, 10.50 and 0.23 seconds. That interval includes the audit and may also include test harness work.
- Add `-only-testing:UnboundUITests/WelcomeTests/testWelcomeAccessibilityWhileHoveringOpen` and `-only-testing:UnboundUITests/LinkEntryTests/testAddressPanelAccessibility` to the isolated command. All three full tests passed together. Open URL took 12.659 seconds, Welcome 6.619 seconds and hover 11.208 seconds. Both appearances ran. This predates the separate contrast changes.
- For a control, I exported `git archive 6d1414a` into an ignored directory and built the same scheme and plan there using `build-for-testing`. The same welcome test with `test-without-building` passed in 6.904 seconds. The welcome audit source and Ordinary plan match across these revisions.
- The [earlier automation timeout](issue-24.md#integrated-verification) happened before any test started. The historical [audit timeout](m0.md) occurred inside an audit. Neither failure reproduced here. A disabled developer mode alone did not prevent the tests from running. There is insufficient evidence to assign the earlier failures to a revision, display state or a particular audit type.
- In the [hosted job](https://github.com/holmgr/unbound-pages/actions/runs/51300171192/job/158472946071), the Light Open URL audit returned contrast findings at 3.48–4.52 seconds. The instructions and retention text nearly passed, while the publisher placeholder and schedule failed. The app terminated at 5.67 seconds and the next launch at 6.69 seconds timed out. Thirteen tests exceeded their allowances overall. The [later PR](https://github.com/holmgr/unbound-pages/actions/runs/51317436900) skipped UI. The hosted ordering still needs an authorized manual run with UI selected.

## Diagnostic isolation

Commit `e6cb7d4` adds [opt-in probes](../../TESTING.md#ci-lanes). They isolate the macOS audit types on an ordinary Welcome window. They deliberately leave the full tests, plan, limits and UI command unchanged.

- `python3 Tests/Checks/audit_probe.py` failed two cases before implementation. A further control using the observed `com.apple.dt.XCTest.XCTFuture` domain caught a diagnostic mismatch. All three checks now pass, including incomplete execution, nonzero XCTest status, invalid selectors and redacted output.
- Ran `scripts/verify audit-probe` separately with `action`, `parentChild`, `contrast`, `elementDetection`, `hitRegion` and `sufficientElementDescription`. All six completed Light and Dark successfully. Only the diagnostic build receives the probe compilation flag.
- Ran `xcodebuild -project Unbound.xcodeproj -scheme Unbound -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/DerivedData build-for-testing -testPlan Ordinary`. Examined both UITest binaries with `nm` piped through `xcrun swift-demangle`. Both contain all three mandatory test methods. Only the diagnostic build contains the six probe methods. `xcrun swift-format lint --strict UITests/AuditProbeTests.swift` passed.
- Local logs include `.build/audit.log`, `.build/audit-2.log`, `.build/audit-3.log`, `.build/audits.log` and `.build/witness/.build/audit.log`. Diagnostic result bundles stay under `.build/AuditProbe/Logs/Test`. Keep them local.

**Remaining evidence** The timeout is intermittent. No reproducible cause or Apple-ready failure was found on this machine. Capture the failed stage if it recurs on a free logged-in display, record whether another window obscured the fixture and repeat the same diagnostic on the historical revision. A fresh-boot comparison and hosted UI run remain pending. Passing probes cannot establish VoiceOver support or substitute for the full integrated UI lane.
