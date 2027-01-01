# Rehearse the six Mac journeys

Use this sheet with [one recorded candidate](../progress/issue-38.md) and the [release criteria](../../PLAN.md#what-the-first-release-must-demonstrate). A guided dry run does not count as a first-time participant pass.

## Prepare privately

1. Record the full commit, build, signing profile category, date, model, RAM, macOS build, Xcode build and appearance. Repeat after any applicable fix. Use [separate identities](app.md#build-and-launch) and a disposable login for all app trials. No personal data. Do not launch an archive directly. Use one free desktop. Disable recording, screenshots, audio and accessibility dumps before any private trial.
2. Run `scripts/rehearsal-fixtures` from the checkout. The command prints a new temporary directory containing the four synthetic editions of *A Field Guide to Tides*. `--performance` also writes the [scale manuals](renderer.md#first-page-timings). No paths are accepted. Keep the fixtures available through relaunch.
3. For the app trials use an isolated, controlled HTTPS publisher that meets the [production URL and trust rules](transport.md#system-tls-checks). Keep a stable address per trial, serve the selected bytes as `application/pdf`, change the ETag with each edition, allow offline reuse and support conditional GET. Start with `original.pdf` as A. A new endpoint and fresh disposable profile reset a trial without removing real data. The driver supplies its own loopback transport. It cannot provide a URL to the signed reader. Without the controlled host, leave app network trials pending.
4. Give participants **only the task** for the current row. Observe silently first. Ask what is on screen, whether it is safe to disconnect, which edition is open and what they would do next. Record wrong turns before intervening. Mark any coached result assisted. Repeat unassisted with a fresh trial and retain both results.

## Participant tasks

1. “Read this local guide at a comfortable size. Find ‘Compare the two readings’, inspect the gauge drawing, then continue where you left off.”
2. “You’ll lose your connection on a journey. Make this linked guide ready, tell me when it’s safe to disconnect, then quit. Once offline, continue from the same line.”
3. “The publisher has revised the guide. Keep reading your copy for now. When you’re ready, try the new edition and find your place.”
4. “Check whether the guide has changed. Tell me which copy you can read, what you know about its age and how you would try again.”
5. “Read the private guide in the dark. Switch to the editor and back. Resume offline. Try again after cancelling the first prompt.”
6. For a terminal operator, “Show that the reader can be checked without a window. Identify the failing step in the supplied negative case, then reproduce it.”

## Observer checks

| Task and procedure | Starting state and event | Pass, failure and reset |
| --- | --- | --- |
| 1 · [Local reading](app.md#local-files-and-reading-progress) | Fresh ordinary window. Supply A from Finder. Allow the reader to choose how to open it. | No import required. Typography changes, page 2 passage, blue and yellow gauge in Original on page 3, return to the same selection and line. Fail for a page-start jump, silent loss of the match or an altered original. Close without remembering and start with a new copy. |
| 2 · [Offline reopening](app.md#transfers-and-publisher-updates) | A on the controlled host. Observe the pin and confirmed offline status before quitting. Wait for actual process exit, then disconnect only the isolated test device. | Relaunch offline and compare the selected passage and view. Repeat in Reader and Original. Fail for premature readiness, required contact or lost position. Reconnect and use a new endpoint for each repeat. Keep one saved A for task 3. |
| 3 · [Revision choices](transport.md#update-preferences-and-saved-revisions) | A at the page 2 comparison. Keep a second reader on A. Reconnect and serve B, `inserted.pdf`, while the participant reads. Repeat from fresh A with `duplicated.pdf` and `deleted.pdf`. | Checking and Later keep A and its position. Only explicit acceptance opens B, at the same paragraph on page 3. The other reader stays on A. Duplicated or missing text requires an honest choice. Fail for an automatic switch or guessed location. Cancel should retain A. Reset to a fresh A per variant. |
| 4 · [Failed checks](transport.md#publisher-checks-and-scheduling) | Start each variant with a verified, pinned A. Script a 404, a truncated PDF response and a 200 HTML login page in separate trials. Then allow a valid retry. | Require an understandable error, the open revision and its unchanged verification time, usable A and an explicit retry. No login or silent replacement. A successful conditional 304 can renew verification. Fail for lost bytes, unexplained switches or a failed check shown as success. Reset endpoint and profile per trial. |
| 5 · [Private reading](storage.md#device-authentication) | On a provisioned test account, start in macOS Dark. Prepare a private, eligible cached A at the same line. Disconnect, then observe app switches, Cancel and another unlock. | Cover by the next frame and deny commands immediately. No title, passage or accessible detail before authentication or after Cancel. Offline unlock resumes the line. Fail any exposure or unintended access. Lock and close only the test windows. No recording. |
| 6 · [Terminal replay](driver.md#scenario-commands) | Clean macOS worker with the candidate’s toolchain. Run the commands below. Each operation creates its own isolated profile. | Each named scenario exits 0. The final input exits 1 with `timeout` at step 2 and seed 38. Inspect its reproduction command and rerun that exact synthetic input. Fail for a window, data disclosure, different result or unexpected exit. Repeat in a fresh process. |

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
