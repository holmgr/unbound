"""Validate clock samples without recording paths, page text or images."""
from typing import NamedTuple
import re


class Latency(NamedTuple):
    first: int
    p95: int
    peak: int
    within_budget: bool


def timings(rows):
    groups = {f"{source}-{scheme}": {} for source in ("local", "cache") for scheme in ("light", "dark")}
    for row in rows:
        if not row.startswith(b"LAB:timing:"):
            continue
        match = re.fullmatch(rb"LAB:timing:(local|cache)-(light|dark):([1-9][0-9]?):([1-9][0-9]{0,9})", row)
        if not match:
            raise ValueError("Malformed clock sample")
        source, scheme, number, value = match.groups()
        group = groups[(source + b"-" + scheme).decode("ascii")]
        if int(number) in group or int(number) > 20:
            raise ValueError("Unexpected clock sample")
        group[int(number)] = int(value)
    results = {}
    for key, group in groups.items():
        if len(group) != 20:
            raise ValueError("Incomplete clock samples")
        ordered = sorted(group.values())
        budget = 1_000_000 if key.startswith("cache-") else 2_000_000
        results[key] = Latency(group[1], ordered[18], ordered[19], ordered[18] <= budget)
    return results
