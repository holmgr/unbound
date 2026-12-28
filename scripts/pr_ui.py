"""Plan Ordinary coverage from the PR event and verify the live merge candidate."""
import json
import os
from pathlib import Path
import subprocess
import sys
import time

from ui_groups import GROUPS

LABELS = {"ui: " + group: group for group in GROUPS}


def relevant(action, label):
    return action in ("opened", "reopened", "synchronize") or (
        action in ("labeled", "unlabeled") and label in LABELS)


def selection(pull):
    names = {label["name"] for label in pull["labels"]}
    groups = {LABELS[name] for name in names & LABELS.keys()}
    return "all" if "all" in groups else ",".join(sorted(groups))


def require_selection(sha, groups, current):
    if current["merge_commit_sha"] != sha or selection(current) != groups:
        sys.exit("Stale UI revision or selection")


def require_current(sha, groups, result, current):
    require_selection(sha, groups, current)
    if groups and result != "success":
        sys.exit("Missing successful native verification")


def latest_request(runs, number, sha):
    # A label outside the allowlist still creates a check suite. Find the
    # most recent real request, even if it failed or was cancelled.
    prefix = f"UI {number} {sha} "
    matches = []
    for run in runs:
        title = run["display_title"]
        if title.startswith(prefix):
            action, _, label = title[len(prefix):].partition(" ")
            if relevant(action, label):
                matches.append(run["id"])
    if not matches:
        sys.exit("No matching UI request")
    return max(matches)


def passed(jobs, groups):
    return [job["conclusion"] for job in jobs if job["name"] == "Native " + groups] == ["success"]


def api(endpoint):
    return json.loads(subprocess.check_output(
        ["gh", "api", f"repos/{os.environ['GITHUB_REPOSITORY']}/{endpoint}"], timeout=30))


def prior_result(event, sha, groups):
    head = event["pull_request"]["head"]["sha"]
    runs = api(f"actions/workflows/ui.yml/runs?event=pull_request&head_sha={head}&per_page=100")
    request = latest_request(runs["workflow_runs"], event["number"], sha)
    path = f"actions/runs/{request}"
    deadline = time.monotonic() + 35 * 60
    while time.monotonic() < deadline:
        run = api(path)
        if run["status"] == "completed":
            if run["conclusion"] == "success" and passed(api(path + "/jobs")["jobs"], groups):
                return "success"
            return "failure"
        time.sleep(20)
    sys.exit("Native verification still pending")


def main():
    event = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text())
    sha = os.environ["GITHUB_SHA"]
    groups = selection(event["pull_request"])
    requested = relevant(event["action"], event.get("label", {}).get("name"))
    print(f"Merge {sha}, UI groups {groups or 'none'}")
    if sys.argv[1:] == ["plan"]:
        # A late plan (including a rerun) must not cancel newer native work.
        if requested:
            require_selection(sha, groups, api(f"pulls/{event['number']}"))
        with open(os.environ["GITHUB_OUTPUT"], "a") as output:
            print(f"groups={groups}", file=output)
            print(f"requested={str(requested).lower()}", file=output)
    elif sys.argv[1:] == ["check"]:
        if os.environ["PLAN_RESULT"] != "success" or os.environ["PLANNED_GROUPS"] != groups:
            sys.exit("Missing UI selection")
        result = os.environ["NATIVE_RESULT"]
        if not requested and groups:
            result = prior_result(event, sha, groups)
        require_current(sha, groups, result, api(f"pulls/{event['number']}"))
    else:
        sys.exit("Expected plan or check")


if __name__ == "__main__":
    main()
