# Rehearse the six Mac journeys

These are release targets for [the library-first Mac candidate](../../PLAN.md#what-the-first-release-must-demonstrate). [Earlier results](../progress/issue-38.md) apply to the prior reader. Mark unimplemented journeys pending. A guided dry run does not count as a first-time participant pass.

## Prepare privately

1. Record the full commit, build, signing profile category, date, model, RAM, macOS build, Xcode build and appearance. Repeat after any applicable fix. Use [separate identities](app.md#build-and-launch) and a disposable login for all app trials. No personal data. Do not launch an archive directly. Use one free desktop. Disable recording, screenshots, audio and accessibility dumps before any private trial.
2. Run `scripts/rehearsal-fixtures` from the checkout. The command prints a new temporary directory containing the four synthetic editions of *A Field Guide to Tides*. `--performance` also writes the [scale manuals](renderer.md#first-page-timings). No paths are accepted. Keep the fixtures available through relaunch.
3. For the app trials use an isolated, controlled HTTPS publisher that meets the [production URL and trust rules](transport.md#system-tls-checks). Keep a stable address per trial, serve the selected bytes as `application/pdf`, change the ETag with each edition, support fresh downloads. Start with `original.pdf` as A. A new endpoint and fresh disposable profile reset a trial without removing real data. The driver supplies its own loopback transport. It cannot provide a URL to the signed reader. Without the controlled host, leave app network trials pending.
4. Give participants **only the task** for the current row. Observe silently first. Ask what is on screen, whether it is safe to disconnect, which edition is open and what they would do next. Record wrong turns before intervening. Mark any coached result assisted. Repeat unassisted with a fresh trial and retain both results.

## Participant tasks

1. “Add this guide, adjust the type and find ‘Compare the two readings’. Inspect the gauge drawing and return to the sentence. Quit the app. Once offline, reopen the guide and find your place again.”
2. “You’ll lose your connection on a journey. Add this guide from its address, tell me when it’s safe to disconnect, then quit. Once offline, continue from the same line.”
3. “Check for a new edition. Keep your copy for now. After restarting offline, try the new edition, find your place and switch back.”
4. “Check whether the guide has changed. Tell me which copy you can read, what you know about its age and how you would try again.”
5. “Add this guide, make it private and read it in the dark. Switch to the editor and back. Resume offline. Try again after cancelling the first prompt.”
6. For a terminal operator, “Show that the reader can be checked without a window. Identify the failing step in the supplied negative case, then reproduce it.”

## Observer checks

| Task and procedure | Starting state and event | Pass, failure and reset |
| --- | --- | --- |
| 1 · File import and resume | Supply A from Finder. Use a disposable original and an independent fixture reference. | Verify page 2 passage, gauge in Original on page 3, return to the line and same Library row. Compare stored bytes with A in the test harness. Check source unchanged, remove only the fixture original after confirmed import and resume offline. |
| 2 · URL import | Offer A from controlled HTTPS. Quit after import. Disconnect after process exit. | Resume in Reader and Original without a request. Verify exact stored bytes and reopen after removing the source. Keep a separate copy with source for task 3. |
| 3 · Manual update | Keep two windows on A. Serve inserted.pdf as B. Check explicitly, choose Later and restart offline. Repeat with duplicated.pdf and deleted.pdf. | Review Update remains available. Only acceptance switches to B, at the same paragraph on page 3. Other window stays on A. Ask on ambiguous or missing matches. Restore Previous PDF returns to A. Repeat with A served again after a deferred B and verify the stale offer disappears. |
| 4 · Failure | With imported A, simulate 404, interruption, truncated PDF, full disk and HTML login separately. Then allow a valid retry. | Require understandable failure, readable A, unchanged progress and successful retry. No automatic replacement. Cancel a first import and verify no partial row. |
| 5 · Private in Library | Start in Dark Mode on a provisioned test account. Import A into ordinary Library, choose Make Private, verify ordinary removal and unlock Private. Disconnect. Switch apps, cancel authentication, unlock again and return to Library. | Immediate denial and cover by next frame. No title, passage or accessible detail before authentication. Resume offline. Leaving Private locks that window. Repeat with late lock during a move or update. Test Remove from Private with explicit consent and verify ordinary recovery only after success. No recording. |
| 6 · [Terminal replay](driver.md#scenario-commands) | Clean macOS worker with the candidate’s toolchain. Run the commands below. Each operation creates its own isolated profile. | Each named scenario exits 0. The final input exits 1 with `timeout` at step 2 and seed 38. Inspect its reproduction command and rerun that exact synthetic input. Fail for a window, data disclosure, different result or unexpected exit. Repeat in a fresh process. |

Before acceptance, also exercise #135 on the candidate. Upgrade the app in isolation with an earlier synthetic library present. Verify empty collections, separate protected identity and no old restoration or cleanup. Test a mixed ten-file batch, cancellation and retry, stale permanent removal after Restore, protected revision fidelity and two cold restarts.

The terminal examples below are the existing regression baseline. Add the implemented library-first scenario names here alongside the driver changes. Task 6 requires actual file and URL imports, manual update, lock, recovery and fresh restart replay. An old suite alone cannot pass it.

```sh
(
set -e
swift run unbound-driver list --json
swift run unbound-driver schema --json
for scenario in reader-smoke local-restart cold-restart linked-refresh offline-version \
  linked-storage linked-online linked-schedule passage-history passage-resume policy-restart lease-restart \
  private-lock private-removal
do
  swift run --skip-build unbound-driver run "$scenario" --json
done
)
```

Only after all positive cases pass, run the expected failure separately.

```sh
printf '%s' '{"version":1,"steps":[{"command":"read","expect":{"error":"empty"}},{"wait":"locked","timeoutMS":12}]}' |
  swift run unbound-driver run - --seed 38 --json
```

[Restart workers](driver.md#restart-and-interruption-recovery) launch separate processes. `linked-refresh` recreates a store in process. Neither replaces quitting and relaunching the signed app. The lock script injects authentication. Compare the [reading survey](../progress/issue-12.md) separately from this synthetic exercise.

## Record each attempt

Use one row per trial. Keep observations anonymous and categorical. Record a defect reference for a failure and link the retest to the original row. Leave missing evidence pending. Use the same setup ID in the [owner trial register](../progress/issue-22.md#trial-register). Use the [Library rehearsal](library-rehearsal.md) for controlled partial failures.

| Trial / task / variant | Revision and environment | Result and last completed step | Safe to disconnect? / edition identified? / recovery found? | Wrong turn / intervention / retest |
| --- | --- | --- | --- | --- |
| — | — | Pending | — | — |

Track [linked failures](https://github.com/holmgr/unbound/issues/31), [hardware and human checks](https://github.com/holmgr/unbound/issues/22) and [the release decision](https://github.com/holmgr/unbound/issues/63) separately. A passed dry run leaves those gates open. [Live VoiceOver](https://github.com/holmgr/unbound/issues/56) is a deferred follow-up.
