# Unbound agent instructions

These instructions apply throughout the repository. Read [PLAN.md](PLAN.md) before starting. Keep both files consistent as decisions change. For M4, defer live VoiceOver trials to [#56](https://github.com/holmgr/unbound/issues/56). Full Keyboard Access, accessible controls, protected accessibility-state checks and all four automated audits remain required.

Build the [library-first Mac reader](docs/library-first-plan.md). Prefer the smallest robust native solution. Library and Reader share one window. Follow the [frozen Mac design](docs/library-first-plan.md#frozen-mac-design). Use one list ordered by last read and continuous Reader and Original. Import into ordinary Library only. Make Private and Remove from Private are authenticated local moves. Import every new PDF through one operation from a file or a fresh public HTTPS download. Resume offline automatically. Keep one optional source and check only on request. Only the reader can accept an update. Preserve exact PDF bytes. Defer export from both collections and advise readers to keep independent originals. Keep personal bookmarks and EPUB out of the first release.

## Autonomous execution

Read [PROGRESS.md](PROGRESS.md), [ARCHITECTURE.md](ARCHITECTURE.md) and [TESTING.md](TESTING.md) alongside the plan. Use [GitHub issues](https://github.com/holmgr/unbound/issues) as the work queue. Start with the issue assigned to you. When selecting work, check dependencies, existing assignments and open branches or pull requests to avoid duplicating work. Respect the owner’s priorities and coordinate overlapping changes. Default scope is M0 through the M4 release candidate. Continue across milestones without routine approvals. Make reversible engineering decisions locally. Respect any narrower user task. Stop short of distribution, external communication or destructive work without authorization.

Follow [roadmap #62](https://github.com/holmgr/unbound/issues/62) and GitHub’s native blockers. The owner approved Mac library work. Continue #72. Defer #74 and #90. The approved design, automated walkthrough and offline storage checks permit isolated #81 using disposable profiles. Keep app entry points unchanged. Require signed #80 isolation and recovery before production activation in #135 and human #72 validation on the working reader before release in #63. The owner accepts a one-time pre-release break. Use a fresh library with independent storage, restoration and private key identities. No migration or compatibility layer. Never modify previous libraries or keys. #105 proves local moves before #135 switches entry points. #63 gates release. Defer [follow-on work](PLAN.md#follow-on-work-after-the-reader-release-candidate), including mobile, share delivery and sync. Keep one integration owner for shared storage, command registration, ReaderWindow, WindowLibrary, project configuration, entitlements, archive inspection and CI. Coordinate one native desktop session at a time.

On a new repository, establish the baseline in a dedicated commit if needed. At checkpoints and before handoff, append evidence to your own `docs/progress/issue-N.md` or `docs/progress/pr-N.md` per the [evidence rules](PROGRESS.md#append-only-evidence-log). Change the shared tracker only when milestone status or a release gate changes. Record decisions with rationale, alternatives and evidence. If a dependency is unavailable, work on independent items and mark affected checks pending. Surface unresolved safety, scope or irreversible choices with a recommendation. Never weaken a gate to clear a blocker.

Self-review the cumulative diff after each milestone. At M0, before freezing the production persistence or authorization implementation, and before the release candidate, request an independent review from a separate agent when available. Give it the relevant documents, diff and tests without your conclusions. Record findings, responses and retest evidence. If unavailable, record the outstanding independent review and continue unaffected work. Do not count self-review as independent review.

## Label every new GitHub issue

When creating any issue, including a sub-issue, follow-up or tracking issue, apply exactly one model label and one reasoning effort label. Choose both from the issue’s acceptance criteria.

- Use `model: sol 6.2` for scoped implementation, research or repeatable checks. Use `model: astra 6.3` for complex investigations, architecture, integration or high-risk decisions.
- Use `effort: low` for prescribed checks, `effort: medium` for bounded work, `effort: high` for investigations or interacting requirements, and `effort: xhigh` for complex recovery, privacy or consistency problems.

If the creation tool cannot set labels, apply them immediately afterward. Read back each issue’s labels and correct missing or conflicting recommendations while preserving unrelated labels. Report any unresolved labeling failure with the issue link. For human-led checks, the labels recommend agent support only. Required reviews and approvals still apply.

## Design for agent-driven verification from the first commit

- Read the [driver contract](docs/decisions/004-headless-testing.md). Build the shared Swift application layer and development-only unbound-driver in M0. Route SwiftUI and driver actions through the same typed commands, state queries and authorization checks. Keep window and system services behind adapters.
- For each behavior, add a deterministic scenario or extend one. Prefer command and observable-state assertions for logic. Reserve XCUITest for actual macOS interactions and rendering. Provide stable accessibility identifiers without embedding document data.
- Support discovery, versioned JSON input and output, stable error codes, bounded waits, failure exit status and exact replay commands. Document implemented commands in TESTING.md as they land. The command examples in decision 004 are targets until verified on a clean checkout.
- Use isolated temporary profiles, synthetic fixtures, virtual time and controlled local transport. Test cold restart, concurrency and cancellation. Never run against personal data, the live app profile or public servers. Keep diagnostic traces and CI artifacts redacted.
- Script authentication outcomes only through test dependency injection. Never ship a bypass, hidden unlock flag, driver listener or test credentials. Confirm the release archive excludes the driver and fixture adapters.

## Keep the installed reader separate

- Use the shared scheme. Run uses Debug and Profile uses DevRelease. Both share the development identity across worktrees. Reserve the UITest identity and isolated profiles for automated window checks. See [build profiles](docs/testing/app.md#build-and-launch).
- Never launch Release during development or verification on a personal login, including copies in build folders. Never inspect, copy, migrate or reset the personal sandbox, preferences or Keychain. Use a disposable login for signed installation and upgrade trials.
- Stop only processes started by the current task, using their process handles. Never quit apps by name. Leave installation, replacement, signing credentials and default document associations to the owner unless explicitly authorized.

## Standard verification

Run `scripts/test` locally and as the sole required automatic PR suite. It builds Debug without launching it and uses checkout-local products, offscreen Swift tests and the isolated driver. Keep this path free of desktop leases and live input. Follow [CI lanes](TESTING.md#ci-lanes) and the [hosted cutover](TESTING.md#hosted-cutover). Before release, dispatch Full verification manually on main and verify the exact candidate SHA and all six lanes, including every native case and all four audits. Keep personal builds and manual release evidence separate.

For user-visible work, try the intended journey and plausible failures, cancellation and recovery. Use the driver, disposable probes and focused previews. Record observations and gaps. Turn confirmed defects into deterministic tests at the lowest reliable level.

### PR delivery

After opening, reopening or updating a trusted same-repository PR targeting main, run `scripts/ci PR_NUMBER` on the maintainer Mac immediately, before waiting for checks. Repeat after every push or branch update. Review the changes and dependencies first since the suite runs as the local user. Never run fork code locally. GitHub hosts the fork suite.

Confirm the required **Standard suite** passes on the current merge revision. If the Mac or key is unavailable, report verification pending. If the gate failed or timed out, [rerun the gate after local success](TESTING.md#maintainer-run-pr-verification). Never publish a substitute result. These steps do not authorize a push or merge.

## Fast UI feedback

Start with the smallest relevant driver scenario or filtered `scripts/test-swift` check. For view edits use [focused scenes](TESTING.md#focused-scenes) by default. Run `scripts/ui preview find`, `open-url`, `reader` or `library` and inspect the new ordinary images in both appearances. Use `scripts/ui test <scene>` for assertions alone. Keep private checks capture-free.

For input, focus, menus, panels, window behavior, accessibility or displayed pixels, run `scripts/verify ui ClassTests/testMethod` or the [matching groups](TESTING.md#requested-native-coverage) locally on a free desktop. Run `scripts/verify ui all` for startup, app identity or build-profile changes. It includes the isolated launch monitor. Run `scripts/verify app` for packaging, entitlements, build profiles, icons or archive changes. Run both when applicable. Record the revision, outcomes and remaining gaps. Explain material omissions. Exit 75 means pending. Continue independent work and retry on a free desktop.

## Work in small, verified steps

1. Inspect `git status --short`, relevant diffs, recent history and nearby tests. Preserve unrelated work. Identify the current milestone and one observable outcome. Define how you will verify it before editing.
2. For a defect, write a regression test and observe it fail for the expected reason. For new behavior, specify representative success and failure cases. Keep failing intermediate work local.
3. When preparation is needed, commit passing characterization tests first. Make the behavior-preserving refactor in its own commit. Run the same tests before and after it.
4. Implement one behavior with its tests. Include relevant loading, empty, error, cancellation and accessibility states in the design. Run the narrowest useful tests while iterating, then the checks required below.
5. Inspect the working diff. Stage only intended files or hunks. Review `git diff --cached` and run `git diff --cached --check`. **Commit each verified logical step immediately**, before beginning the next one. Check the working tree afterwards.
6. Repeat. Keep every commit independently buildable, reviewable and reversible. Separate functional changes, refactoring and unrelated formatting. Never bundle a milestone into a single end-of-task commit.

Do not rewrite shared history, discard someone else's work, push or publish without authorization. Issue assignment alone does not authorize pushing a branch or opening a pull request. If a necessary check is unavailable, run the remaining checks, record the gap and leave the affected step explicitly unverified. Never claim a passing build based on inspection alone.

## Write scoped commits

Follow [Sumner Evans on scoped commits](https://sumnerevans.com/posts/software-engineering/stop-using-conventional-commits/). Use `area: imperative description`. Choose the actual subsystem or package affected. Prefer a specific, searchable subject. Explain the reason, tradeoffs or compatibility implications in the body when useful. Avoid Conventional Commit type prefixes such as `feat:`, `fix:`, `test:` and `refactor:`.

Example sequence for refresh coordination

```
refresh: capture current behavior for overlapping requests
refresh: extract request identity comparison
refresh: coalesce simultaneous checks for the same revision
```

The middle commit must preserve behavior. The final commit includes regression coverage. Keep release notes separate. Select CI checks from paths and dependencies, never from commit subjects.

## Verification and boundaries

Use [TESTING.md](TESTING.md) for all commands and required evidence. Run affected scenarios before each behavior commit. Follow decisions 001–004 for window state, protected storage, refresh and test isolation. They govern over general defaults. Never attach private screenshots, even on failure. Never ship a test-only trust exception or unlock mechanism.

## Build for macOS

- Use Swift 6 with strict concurrency, SwiftUI and Observation where available. Prefer native controls, menus, settings, file panels and system behaviors. Use AppKit for specific platform gaps. Respect deployment availability. Justify new dependencies and review their licenses.
- Keep presentation on the main actor. Isolate refresh and reading state, bound concurrent work and keep extraction, OCR, archive writing and directory scans off the main actor. Confine PDFKit objects to their processing context. Pass immutable Sendable values between boundaries. Avoid unchecked concurrency escape hatches.
- Keep the reading engine independent of UI. Separate source access, revision storage, extraction and layout where their responsibilities differ. Use structured concurrency and cooperative cancellation between stages and pages. Measure performance with Instruments before optimizing.
- Enable App Sandbox early. Request the least access needed. Balance security-scoped access on every exit path. Retain no file grant after import. A file grant may exclude its parent. Do not request export permissions.
- Use PDFKit for Original. Preserve source ranges in semantic blocks. Evaluate TextKit 2 and WKWebView with real reading and accessibility tests. If using WebKit, isolate generated content from scripts and remote resources.
- Never edit source PDFs. Make unsupported pages easy to inspect in Original. Defer export and OCR.

## Make Dark Mode a release requirement

- Follow macOS by default. Support System, Light and Dark across the entire app, with explicit Reader palette overrides. Resolve appearance before first paint. Use adaptive semantic colors for content, metadata, comments, selection and controls.
- Preserve figure and Original PDF colors. Keep dimming display-only. Inspect bright transitions during launch, loading, unlocking and theme changes. Preserve focus and reading position. Meet the contrast targets in PLAN.md and verify Increase Contrast.
- Treat missing dark states and unreadable text as incomplete work. Headless checks cover theme resolution. Actual pixels, flash-free transitions and VoiceOver require UI verification.

## Treat polish as part of every feature

Follow the [Apple Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines/). Review each changed interaction before moving on.

- Make drag and drop, File → Import PDFs (⌘O), Import from URL (⇧⌘O), paste and keyboard navigation equally usable. Show immediate drop feedback, accurate offline status and honest progress. Keep selection and focus stable. Make cancellation responsive and recovery available inline.
- Use system typography, semantic colors, SF Symbols and standard spacing. Inspect light and dark appearances, minimum and expanded windows, long filenames, localization and right-to-left layouts. Respect Reduce Motion and Increase Contrast.
- Give controls accessible names, values and actions. Convey status beyond color. Verify Full Keyboard Access and VoiceOver, including focus after failure and progress announcements that avoid chatter.
- Exercise real Finder and Safari drops, cold offline relaunch, update deferral, Reader/Original switching, permission prompts, closing and reopening the window, and quitting during work. Pair automation with human review for interactions that need judgment. Track outstanding manual checks explicitly.

## Finish the handoff

Report the user-visible result, logical commits, checks run and outcomes, any unverified behavior and the next remaining milestone if relevant. Distinguish locally verified results from pending CI and manual review. Keep instructions, tests and the implementation plan consistent with decisions made during the work.
