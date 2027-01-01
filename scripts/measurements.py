"""Validate clock samples without recording paths, page text or images."""
from typing import NamedTuple
import re


SURVEY_FIELDS = (
    "pages graphics noText complexLayout tooDense restricted title heading body listItem code "
    "source mapped hyphens internalLinks externalLinks outline openUS firstUS p95US totalUS"
).split()


def survey_record(raw):
    """Return one normalized record. Never include a rejected field in a diagnostic."""
    if raw in (b"password\n", b"invalid\n", b"tooLarge\n"):
        return raw[:-1].decode("ascii")
    if len(raw) > 512 or not raw.endswith(b"\n"):
        raise ValueError("Malformed survey record")
    parts = raw[:-1].split(b" ")
    if parts[0] != b"ok" or len(parts) != 1 + 2 * len(SURVEY_FIELDS):
        raise ValueError("Incomplete survey record")
    counts = {}
    for key, name, value in zip(SURVEY_FIELDS, parts[1::2], parts[2::2]):
        if name != key.encode() or not re.fullmatch(rb"0|[1-9][0-9]{0,11}", value):
            raise ValueError("Malformed survey count")
        counts[key] = int(value)
    if (not 1 <= counts["pages"] <= 20_000 or counts["outline"] > 1
            or sum(counts[key] for key in SURVEY_FIELDS[1:6]) > counts["pages"]
            or counts["openUS"] + max(counts["firstUS"], counts["p95US"]) > counts["totalUS"]):
        raise ValueError("Inconsistent survey counts")
    return "ok " + " ".join(f"{key} {count}" for key, count in counts.items())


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
        if row.startswith(b"LAB:retained:"):
            raise ValueError("Unexpected diagnostic sample in memory trial")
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


def corpus_counts(lines):
    found = {}
    for line in lines:
        if not line.startswith(b"Corpus H"):
            continue
        match = re.fullmatch(
            rb"Corpus (H0[1-5]) pages [1-9][0-9]{0,3} passages [0-9]{1,5} warnings [0-9]{1,4} "
            rb"errors (manual|[0-9]{1,6}/[0-9]{1,6})", line)
        if not match or match[1] in found:
            raise ValueError("Malformed or repeated held-out counts")
        found[match[1]] = line
    if len(found) != 5:
        raise ValueError("Missing held-out counts")
    return [found[key] for key in sorted(found)]


if __name__ == "__main__":
    from datetime import datetime, timezone
    from pathlib import Path
    from tempfile import NamedTemporaryFile
    import sys

    if len(sys.argv) != 2 or sys.argv[1] not in ("core", "release", "address", "thread"):
        raise SystemExit("Expected one Swift verification lane")
    rows = []
    for line in sys.stdin.buffer:
        sys.stdout.buffer.write(line)
        if line.startswith(b"Corpus H"):
            rows.append(line.rstrip(b"\r\n"))
    counts = corpus_counts(rows)
    folder = Path(".build/Quality")
    folder.mkdir(parents=True, exist_ok=True)
    date = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    with NamedTemporaryFile(dir=folder, prefix=f"{date}-{sys.argv[1]}-", suffix=".txt",
                            delete=False) as report:
        report.write(b"\n".join(counts) + b"\n")
