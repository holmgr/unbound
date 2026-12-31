"""Resolve the required Standard suite check using evidence from the PR revision."""
import json
import os
from pathlib import Path
import subprocess
import sys
import time
from urllib.parse import urlencode

LOCAL_APP = 6474543
LOCAL_CHECK = "Standard suite (local pilot)"
HOSTED_JOB = "Hosted Standard suite"
INTERVAL = 15
TIMEOUT = 40 * 60


def check_result(checks, head, merge):
    matching = [
        check for check in checks
        if check["name"] == LOCAL_CHECK and (check.get("app") or {}).get("id") == LOCAL_APP
        and check["head_sha"] == head and check["external_id"] == merge
    ]
    if matching:
        latest = max(matching, key=lambda check: check["id"])
        if latest["status"] == "completed":
            return latest["conclusion"]
    return None


def entries(endpoint, collection):
    for attempt in range(3):
        try:
            response = subprocess.check_output(
                ["gh", "api", "--paginate", "--slurp", endpoint], timeout=20
            )
            return [entry for page in json.loads(response) for entry in page[collection]]
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
            if attempt == 2:
                raise
            time.sleep(2)


def wait_for_result(read, local_endpoint, hosted_endpoint, head, merge, clock, sleep):
    deadline = clock() + TIMEOUT
    while clock() < deadline:
        if local_endpoint:
            local = check_result(read(local_endpoint, "check_runs"), head, merge)
            if local is not None:
                return local == "success", "Unbound Local CI"
        else:
            jobs = read(hosted_endpoint, "jobs")
            hosted = max(
                (job for job in jobs if job["name"] == HOSTED_JOB),
                key=lambda job: job["run_attempt"], default=None,
            )
            if hosted and hosted["status"] == "completed":
                return hosted["conclusion"] == "success", HOSTED_JOB
        sleep(INTERVAL)
    return False, "Timed out waiting for a verified Standard suite result"


def main():
    repository = os.environ["GITHUB_REPOSITORY"]
    event = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text())
    pull = event["pull_request"]
    head = pull["head"]["sha"]
    merge = os.environ["GITHUB_SHA"]
    local_endpoint = None
    if pull["base"]["ref"] == "main" and (pull["head"].get("repo") or {}).get("full_name") == repository:
        query = urlencode({"check_name": LOCAL_CHECK, "filter": "all", "per_page": 100})
        local_endpoint = f"repos/{repository}/commits/{head}/check-runs?{query}"

    run = os.environ["GITHUB_RUN_ID"]
    hosted_endpoint = f"repos/{repository}/actions/runs/{run}/jobs?filter=all"
    if local_endpoint:
        print(f"Run scripts/ci {pull['number']} on the maintainer Mac. "
              "If this gate fails or expires, rerun it after local success.")
    print(f"Waiting for Standard suite on {merge}.", flush=True)
    passed, source = wait_for_result(
        entries, local_endpoint, hosted_endpoint, head, merge, time.monotonic, time.sleep
    )
    print(f"{'Passed' if passed else 'Failed'} · {source}")
    return 0 if passed else 1


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, KeyError, subprocess.SubprocessError):
        sys.exit("Unable to verify the Standard suite result through GitHub.")
