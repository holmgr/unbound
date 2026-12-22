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


class Footprint(NamedTuple):
    peak: int
    reading: int
    groups: tuple
    within_budget: bool


def footprint(rows):
    cycles = []
    peak = 0
    reading = 0
    for row in rows:
        if not row.startswith(b"LAB:memory:"):
            continue
        if not re.fullmatch(rb"LAB:memory:([1-9][0-9]?:)([1-9][0-9]{0,11}:){2}[1-9][0-9]{0,11}", row):
            raise ValueError("Malformed memory sample")
        number, active, closed, total = map(int, row.split(b":")[2:])
        if number != len(cycles) + 1 or total < max(active, closed, peak):
            raise ValueError("Inconsistent process high-water mark or sample number")
        peak = total
        reading = max(reading, active)
        cycles.append(closed)
    if len(cycles) != 20:
        raise ValueError("Incomplete memory samples")
    medians = [sorted(cycles[i:i+5])[2] for i in range(0, 20, 5)]
    sustained = all(later > earlier for earlier, later in zip(medians, medians[1:]))
    return Footprint(peak, reading, tuple(round(v/1e6, 3) for v in medians), peak < 1e9 and not sustained)


def traversal(rows):
    groups = {"light": [], "dark": []}
    for row in rows:
        if not row.startswith(b"LAB:travel:"):
            continue
        if not re.fullmatch(rb"LAB:travel:(light|dark):[0-9]{2,3}(:[1-9][0-9]{0,9}){3}", row):
            raise ValueError("Malformed traversal sample")
        parts = row.split(b":")
        group = groups[parts[2].decode("ascii")]
        if int(parts[3]) != 15 * (len(group) + 1):
            raise ValueError("Missing or repeated section")
        group.append(tuple(map(int, parts[4:])))
    if any(len(group) != 20 for group in groups.values()):
        raise ValueError("Incomplete traversal")
    return {name: tuple(sorted(column)[18] for column in zip(*group)) for name, group in groups.items()}
