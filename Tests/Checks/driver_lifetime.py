"""Measure only the ordinary synthetic smoke scenario. Never print the allocation log."""
import json
import re
import subprocess
import sys

result = subprocess.run(
    ["leaks", "--noContent", "--groupByType", "--atExit", "--",
     sys.argv[1], "run", "reader-smoke", "--json"],
    stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=30, check=False)
reports = [json.loads(row) for row in result.stdout.splitlines() if row.startswith(b'{"')]
counts = re.findall(rb"Process [0-9]+: ([0-9]+) leaks for ([0-9]+) total leaked bytes\.", result.stdout)
if len(reports) != 1 or reports[0].get("outcome") != "passed" or len(counts) != 1:
    raise SystemExit("Missing ordinary driver or allocation report")
blocks, size = map(int, counts[0])
if blocks or size or result.returncode:
    raise SystemExit(f"Ordinary reader-smoke reported {blocks} leaks ({size} bytes), status {result.returncode}")
print("Ordinary reader-smoke reported zero leaks.")
