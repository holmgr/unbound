"""Build and check a synthetic, in-process NSItemProvider study. No app or extension."""
import argparse
import os
from pathlib import Path
import platform
import subprocess
import tempfile

# Item count and ordered attachment counts. Other cases offer one of each.
SHAPES = {
    "multiple": (1, "2"),
    "split": (2, "1,1"),
    "mixed": (1, "2"),
    "mixed-split": (2, "1,1"),
    "text-companion": (2, "1,0"),
    "empty-first": (2, "0,1"),
}

# Advertised types, acquisition, file identity, byte comparison, inspected bytes, loads.
CASES = {
    "copy": "pdf temporary different identical 8192 1",
    "in-place": "pdf inPlace same identical 8192 1",
    "fallback": "pdf fallback different identical 8192 1",
    "file-limit": "pdf temporary different identical 262144 1",
    "file-over": "pdf temporary different overLimit 262145 1",
    "data": "pdf data none identical 8192 1",
    "data-limit": "pdf data none identical 262144 1",
    "data-over": "pdf data none overLimit 1048576 1",
    "data-as-file": "pdf temporary different overLimit 262145 1",
    "generated": "pdf data none different 8192 1",
    "malformed": "pdf data none invalid 6 1",
    "link": "url unvalidatedCandidate none none 0 1",
    "disguised-file": "url reject none none 0 1",
    "file-url": "fileURL select none none 0 0",
    "unknown": "other select none none 0 0",
    "alternatives": "url,pdf data none identical 8192 1",
    "multiple": "pdf/pdf select none none 0 0",
    "split": "pdf|pdf select none none 0 0",
    "mixed": "pdf/text select none none 0 0",
    "mixed-split": "url|pdf select none none 0 0",
    "text-companion": "pdf|- select none none 0 0",
    "empty-first": "-|pdf select none none 0 0",
    "cancel": "pdf cancelled none itemUnavailable 0 1",
    "late": "pdf revoked entry discarded 8192 1",
    "provider-error": "pdf unavailable none itemUnavailable 0 1",
    "vanished": "pdf unavailable none itemUnavailable 0 1",
}


def trials():
    for case, expected in CASES.items():
        yield case, [], expected
    for case in ("copy", "in-place", "fallback", "data", "link"):
        kind = "url" if case == "link" else "pdf"
        received = 8192 if case == "data" else 0
        inspected = received if case in ("data", "link") else 16384
        yield case, ["entry"], f"{kind} revoked entry discarded {received} 1"
        yield case, ["inspection"], f"{kind} revoked inspection discarded {inspected} 1"
    # Also cover zero-load selections, failures, and limits. Cancel and late already withdrew.
    for case, expected in CASES.items():
        if case not in ("cancel", "late"):
            kind, *_, loads = expected.split()
            yield case, ["publication"], f"{kind} revoked publication discarded 0 {loads}"
    # Denied deliveries must never satisfy successful callback expectations.
    for case in ("copy", "in-place", "fallback", "link"):
        kind = "url" if case == "link" else "pdf"
        failure = "callbackError" if case == "link" else "itemUnavailable"
        yield case, ["entry", "deny"], f"{kind} revoked entry discarded 0 1"
        yield case, ["inspection", "deny"], f"{kind} unavailable none {failure} 0 1"
        yield case, ["publication", "deny"], f"{kind} revoked publication discarded 0 1"


def coordinated(rounds):
    for _ in range(rounds):
        for case, stage, expected in trials():
            if case in ("in-place", "fallback") and stage in ([], ["publication"]):
                yield case, stage, expected


# Keep in sync with ProbeFailure. Do not expose raw status or error text.
FAILURES = {10: "start-timeout", 11: "reply-timeout", 12: "callback-timeout", 13: "source-integrity"}


def check(directory, cases):
    source = Path(__file__).resolve().with_name("Probe.swift")
    executable = directory / "probe"
    env = {
        "HOME": str(directory),
        "TMPDIR": str(directory) + "/",
        "PATH": os.defpath,
        "DEVELOPER_DIR": os.getenv("DEVELOPER_DIR", "/Applications/Xcode.app/Contents/Developer"),
    }
    build = subprocess.run([
        "xcrun", "swiftc", "-j", "1", "-swift-version", "6", "-strict-concurrency=complete",
        "-warnings-as-errors", "-target", platform.machine() + "-apple-macosx14.0",
        "-module-cache-path", directory / "modules", "-o", executable, source,
    ], cwd=directory, env=env, capture_output=True, timeout=120)
    if build.returncode or build.stderr:
        raise SystemExit("FAIL build (diagnostics withheld)")
    failed = False
    for case, stage, expected in cases:
        label = "-".join([case, *stage])
        items, counts = SHAPES.get(case, (1, "1"))
        if "deny" in stage or case in ("cancel", "provider-error", "vanished"):
            callback = "error"
        else:
            callback = "none" if expected.endswith(" 0") else "success"
        expected = f"items={items} attachments={counts} {expected} callback={callback}"
        # Never echo compiler, Foundation, provider or unexpected child diagnostics.
        try:
            child = subprocess.run([executable, case, *stage], cwd=directory, env=env,
                                   capture_output=True, timeout=10)
        except subprocess.TimeoutExpired:
            print("FAIL", label, "deadline")
            failed = True
            continue
        values, _, peak = child.stdout.rstrip(b"\n").rpartition(b" ")
        if child.returncode:
            category = "signal" if child.returncode < 0 else FAILURES.get(child.returncode, "process")
        elif child.stderr:
            category = "diagnostic"
        elif values != expected.encode():
            category = "result"
        elif not peak.isdigit() or len(peak) > 12 or int(peak) == 0:
            category = "measurement"
        else:
            print("PASS", label, expected, "peakRSSBytes", int(peak))
            continue
        print("FAIL", label, category)
        failed = True
    if failed:
        raise SystemExit(1)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--coordinated", type=int, metavar="ROUNDS",
                        help="only repeat in-place and fallback with and without publication withdrawal")
    rounds = parser.parse_args().coordinated
    if rounds is not None and not 1 <= rounds <= 1000:
        parser.error("expected 1 to 1000 rounds")
    try:
        with tempfile.TemporaryDirectory() as work:
            check(Path(work), trials() if rounds is None else coordinated(rounds))
    except (OSError, subprocess.TimeoutExpired):
        raise SystemExit("FAIL isolated process or deadline (diagnostics withheld)") from None
