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

## Address contrast and minimal comparison

26 December 2026 · M4 · `d9df696`. The four Light findings in the hosted job all used primary text at 80% opacity. The standard-density and Retina text checks in `17e4363` passed locally even before changing the color. This establishes local coverage of the four text frames and the 4.5:1 threshold, without reproducing the hosted result.

- `87491cb` uses the full adaptive foreground for those four instructions. `UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift -Xswiftc -warnings-as-errors --filter LinkEntrySceneTests` passed four tests. Checked the ordinary previews in `.build/OrdinaryScene/link-empty-{light,dark}.png`. The [isolated command](#baseline) with `-only-testing:UnboundUITests/LinkEntryTests/testAddressPanelAccessibility` in place of the Welcome selector passed both appearances in 17.590 seconds. Local log at `.build/issues58-contrast-ui.log`. Verification on the original hosted configuration remains open.
- A smaller comparison uses `git archive 6858a84` extracted into a fresh temporary directory. That app only had the welcome screen and settings. The [same isolated Welcome command](#baseline) completed both audits in 6.778 seconds. XCTest reported a group without a description in each appearance, so the historical test failed. The [original timeout](m0.md) did not recur. The app later named the window in `d07fad0`. Keep the old control separate from current results. Local log at `.build/issues58-early-welcome.log`.

## Integrated window tests

26 December 2026 · M4 · [Combined verification](issue-8.md#integrated-verification) with bookmark controls. The three complete audits ran after the ordinary tests in both local runs of `scripts/verify ui`. The audits passed even when two ordinary tests failed at `a507e82`. The overall lane correctly failed. At `c7503f1` all 31 ordinary cases passed in 604.840 seconds, then the three full audits passed in 29.490 seconds. Both appearances ran. See `.build/issues58-ui-final.log`.

This confirms the local ordering and current coverage. The historical timeouts did not recur, so their cause remains open. Paid hosted UI verification was not started. A future authorized run should check the ordering and the four Light contrast findings on the hosted image. Keep the two stages and the original audit limits.

## 29 December 2026 · M4 automation startup

At `d5630c8` on Mac14,9, macOS 27.3 (26C62), Xcode 27.3 (27C47), `xcodebuild -checkFirstLaunchStatus` returned 0 and `DevToolsSecurity -status` reported disabled. `swift scripts/display.swift` returned 0 before and after the attempt. The console was awake and unlocked at both checks. No independent occlusion observation. The last boot was 15 December, so the fresh-boot comparison remains pending.

`scripts/verify ui WelcomeTests/testWelcomeAccessibility` exited 65. The last runner marker was “Running tests”. After 60 seconds XCTest reported code 1000 enabling automation, before either appearance reached the audit. No evidence of an in-audit −56. `xcrun xcresulttool get test-results summary --path .build/WindowTests/Runs/tmp21ci3aj9/focused.xcresult` reported failure and zero passes. Only the ordinary fixture was requested. No settings changed. Repeat on a fresh boot with working automation. Use the individual probes and historical control if an audit itself stalls.

## 30 December 2026 · M4 retry after native reader changes

At `5d297b7` on Mac14,9, macOS 27.3 (26C62), Xcode 27.3 (27C47), `xcodebuild -checkFirstLaunchStatus` returned 0 and `DevToolsSecurity -status` reported disabled. The repository display probe found an awake, unlocked console with active primary display before and after the run. Occlusion remains unverified. The boot date remained 15 December, so this is not the fresh-boot comparison.

The ordinary runner reached “Running tests” at 10:58:24 local time. At 10:59:25 it reported XCTFuture code 1000 while enabling automation. The command exited 65 and the result summary identifies the runner as the sole failure, with zero passes. Neither appearance reached the Welcome audit. This does not reproduce the historical audit timeout (−56). No settings or permissions changed. The individual audit probes and historical comparison still depend on reaching an audit.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift scripts/display.swift
scripts/verify ui WelcomeTests/testWelcomeAccessibility
swift scripts/display.swift
xcrun xcresulttool get test-results summary --path .build/WindowTests/Runs/tmp33qx3nk5/focused.xcresult
```

## 30 December 2026 · Automation reached the native resume cases

At `00f10c9`, `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer scripts/verify ui RememberedReadingTests` passed all four cases, zero failures, 99.181 seconds. The isolated UITest application renewed access through the file panel, kept the last page when quitting after window close and resumed in Light and Dark. Xcode 27.3 reported developer mode disabled on the preflight and the desktop was ready after the run. No system setting was changed. This run got past the earlier automation startup timeout. It did not run an accessibility audit or establish a cause for earlier failures. Repeat integrated native coverage on the final candidate.

## 30 December 2026 · Integrated Mac accessibility checks

At `7644fcb`, macOS 27.3 arm64, Xcode 27.3 (27C47), the display probe passed before and after the [integration run](issue-63.md#30-december-2026--independent-review-before-the-integration-pr). The isolated UITest launch check passed. All 33 ordinary cases passed in 552.609 seconds, followed by all four accessibility audits in 59.823 seconds. The latter covered Library and Continue Reading, the address panel and Welcome both with and without the pointer over Open. The two result summaries showed zero failures, skips or expected failures. See `.build/M4/pr-7644fcb-ui-J0cvILC6/out.log`. Neither the automation startup timeout nor the audit timeout recurred. Their cause remains open. Repeat on the hosted release candidate and keep [live VoiceOver](issue-56.md) pending.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift scripts/display.swift
scripts/verify ui all
swift scripts/display.swift
for stage in ordinary audits
do
    xcrun xcresulttool get test-results summary --path ".build/WindowTests/Runs/tmpv3j_34cc/$stage.xcresult"
done
```

## 2 January 2027 · Local audit control during isolated storage work

At `8742a77` on Mac14,9, macOS 27.3 (26C62), Xcode 27.3 (27C47),
first-launch status returned 0. The awake, unlocked display check passed
before and after. Continuous occlusion was unobserved. The boot date was
15 December 2026. No reboot or settings change.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild -checkFirstLaunchStatus
swift scripts/display.swift
scripts/verify ui WelcomeTests/testWelcomeAccessibility
scripts/verify ui accessibility
swift scripts/display.swift
python3 Tests/Checks/audit_probe.py
```

Welcome passed alone in 8.024 s. The group completed Library (31.764 s),
Open URL (13.734 s), Welcome (7.236 s) and Welcome hover (12.250 s).
The last marker was the hover pass. The local xcresult summaries under
`.build/WindowTests/Runs/` confirmed one pass in `tmphe8_gv7w/focused.xcresult`
and four in `tmp7yfdtifc/audits.xcresult`, with zero skips or failures.
All four diagnostic runner tests passed.

Neither timeout recurred. Keep the fresh-boot comparison and cause open.
This covers the current app only. The standalone study, human accessibility
trials and full candidate verification remain separate.
