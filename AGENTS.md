# Unbound agent instructions

Build a native macOS PDF reader for local files and linked public HTTPS PDFs. Optimize for comfortable reading, reliable offline reopening and safe automatic updates. Readers control when they change revisions. EPUB export is optional and secondary. Never route reading through an EPUB conversion or require library import.

## Start with the task

These rules apply throughout the repository. Use headings to read just the sections you need. Use the issue and the changed behavior to select sections, then expand the selection whenever scope or dependencies change.

1. Before editing, read the relevant journeys, milestone and exit criteria in [PLAN.md](PLAN.md), the current status and affected gates in [PROGRESS.md](PROGRESS.md) and the [architecture map](ARCHITECTURE.md). Read the applicable decisions. Decisions 001–004 govern over general defaults.
2. Follow [Select checks](TESTING.md#select-checks), including its mandatory sections. Use the linked procedures for commands and required evidence. Issue checklists supplement these requirements.
3. For code or test changes, follow the [driver](docs/engineering.md#design-for-agent-driven-verification-from-the-first-commit) and [macOS](docs/engineering.md#build-for-macos) requirements and read [decision 004](docs/decisions/004-headless-testing.md). For any user-facing change, also follow the [Dark Mode](docs/engineering.md#make-dark-mode-a-release-requirement) and [polish](docs/engineering.md#treat-polish-as-part-of-every-feature) requirements and [appearance contract](PLAN.md#appearance-contract).
4. For planning, milestone reviews and release work, read the full plan, tracker and verification index. Check all applicable guides and evidence before closing a gate.

Use the current issue or PR record for history. Open other evidence when a dependency, failure or review calls for it. Keep the plan and instructions consistent as decisions change.

## Autonomous execution

Use [GitHub issues](https://github.com/holmgr/unbound-pages/issues) as the work queue. Start with the assigned issue. Check dependencies, assignments, branches and open PRs before selecting work. Respect owner priorities and coordinate overlaps. Follow narrower user requests. Otherwise continue through M0–M4 without routine approvals. Make reversible engineering decisions locally. Obtain authorization before distribution, external communication or destructive work.

On a new repository, establish a baseline in a dedicated commit if needed. At checkpoints and handoff, append to your own `docs/progress/issue-N.md` or `docs/progress/pr-N.md` using the [evidence rules](PROGRESS.md#append-only-evidence-log). Change the tracker only for milestone status or release gates. Record decisions, rationale, alternatives and evidence. Surface unresolved safety, scope or irreversible choices with a recommendation. Never weaken a gate to clear a blocker.

Self-review the cumulative diff after each milestone. At M0, before freezing the production persistence or authorization implementation, and before the release candidate, request an independent review from a separate agent when available. Give it the relevant documents, diff and tests without your conclusions. Record findings, responses and retest evidence. If unavailable, record the outstanding independent review and continue unaffected work. Do not count self-review as independent review.

## Test isolation

- Never attach private screenshots, even on failure. Never ship a test-only trust exception or unlock mechanism.
- Use isolated temporary profiles, synthetic fixtures, virtual time and controlled local transport. Test cold restart, concurrency and cancellation. Never run against personal data, the live app profile or public servers. Keep diagnostic traces and CI artifacts redacted.
- Script authentication outcomes only through test dependency injection. Never ship a bypass, hidden unlock flag, driver listener or test credentials. Confirm the release archive excludes the driver and fixture adapters.

## Work in small, verified steps

1. Inspect `git status --short`, relevant diffs, recent history and nearby tests. Preserve unrelated work. Identify the current milestone and one observable outcome. Define how you will verify it before editing.
2. For a defect, write a regression test and observe it fail for the expected reason. For new behavior, specify representative success and failure cases. Keep failing intermediate work local.
3. When preparation is needed, commit passing characterization tests first. Make the behavior-preserving refactor in its own commit. Run the same tests before and after it.
4. Implement one behavior with its tests. Include the regression test in the fix commit. Include relevant loading, empty, error, cancellation and accessibility states. Run narrow tests while iterating and all affected scenarios before each behavior commit.
5. Inspect the working diff. Stage only intended files or hunks. Review `git diff --cached` and run `git diff --cached --check`. **Commit each verified logical step immediately**, before beginning the next one. Check the working tree afterwards.
6. Repeat. Keep every commit independently buildable, reviewable and reversible. Separate functional changes, refactoring and unrelated formatting. Never bundle a milestone into a single end-of-task commit.

Do not rewrite shared history, discard someone else's work, push or publish without authorization. Issue assignment alone does not authorize pushing a branch or opening a pull request. If a necessary check is unavailable, run the remaining checks, record the gap and leave the affected step explicitly unverified. Never claim a passing build based on inspection alone.

## Write scoped commits

Follow [Sumner Evans on scoped commits](https://sumnerevans.com/posts/software-engineering/stop-using-conventional-commits/). Use `area: imperative description`. Choose the actual subsystem or package affected. Prefer a specific, searchable subject. Explain the reason, tradeoffs or compatibility implications in the body when useful. Avoid Conventional Commit type prefixes such as `feat:`, `fix:`, `test:` and `refactor:`.

Keep release notes separate. Select CI checks from paths and dependencies, never from commit subjects.

## Finish the handoff

Report the user-visible result, logical commits, checks run and outcomes, any unverified behavior and the next remaining milestone if relevant. Distinguish locally verified results from pending CI and manual review. Keep instructions, tests and the implementation plan consistent with decisions made during the work.
