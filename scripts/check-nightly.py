"""Check the scheduled Mac job independently of manual verification."""
from datetime import datetime, timezone
import json
import os
import subprocess
import sys


def api(path):
    endpoint = f"repos/{os.environ['GITHUB_REPOSITORY']}/actions/{path}"
    return json.loads(subprocess.check_output(["gh", "api", endpoint], timeout=30))


today = datetime.now(timezone.utc).date().isoformat()
runs = api(f"workflows/nightly.yml/runs?event=schedule&branch=main&created={today}")["workflow_runs"]
# The only two scheduled runs are the Mac suite and this check itself.
other = [run for run in runs if run["id"] != int(os.environ["GITHUB_RUN_ID"])]
if len(other) != 1 or other[0]["conclusion"] != "success":
    sys.exit("Scheduled nightly on main is missing, incomplete or failed. Check Actions.")
jobs = api(f"runs/{other[0]['id']}/jobs")["jobs"]
if [job["conclusion"] for job in jobs if job["name"] == "nightly"] != ["success"]:
    sys.exit("No successful scheduled nightly Mac job. Check Actions.")
print(f"Verified scheduled nightly run {other[0]['id']} for {today} UTC.")
