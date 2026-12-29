"""Build and check a synthetic, in-process NSItemProvider study. No app or extension."""
import os
from pathlib import Path
import platform
import subprocess
import tempfile

# Advertised types, acquisition, file identity, byte comparison, inspected bytes, loads.
CASES = {
    "copy": "pdf temporary different identical 8192 1",
    "in-place": "pdf inPlace same identical 8192 1",
    "fallback": "pdf fallback different identical 8192 1",
    "file-limit": "pdf temporary different identical 262144 1",
    "file-over": "pdf temporary different overLimit 262145 1",
}


def check(directory):
    source = Path(__file__).resolve().with_name("Probe.swift")
    executable = directory / "probe"
    env = dict(os.environ, TMPDIR=str(directory) + "/")
    env.setdefault("DEVELOPER_DIR", "/Applications/Xcode.app/Contents/Developer")
    build = subprocess.run([
        "xcrun", "swiftc", "-j", "1", "-swift-version", "6", "-strict-concurrency=complete",
        "-warnings-as-errors", "-target", platform.machine() + "-apple-macosx14.0",
        "-module-cache-path", directory / "modules", "-o", executable, source,
    ], cwd=directory, env=env, capture_output=True, timeout=120)
    if build.returncode or build.stderr:
        raise SystemExit("FAIL build (diagnostics withheld)")
    failed = False
    for case, expected in CASES.items():
        # Never echo compiler, Foundation, provider or unexpected child diagnostics.
        child = subprocess.run([executable, case], cwd=directory, env=env,
                               capture_output=True, timeout=10)
        values, _, peak = child.stdout.rstrip(b"\n").rpartition(b" ")
        if (child.returncode or child.stderr or values != expected.encode()
                or not peak.isdigit() or len(peak) > 12 or int(peak) == 0):
            print("FAIL", case)
            failed = True
        else:
            print("PASS", case, expected, "peakRSSBytes", int(peak))
    if failed:
        raise SystemExit(1)


if __name__ == "__main__":
    try:
        with tempfile.TemporaryDirectory() as work:
            check(Path(work))
    except (OSError, subprocess.TimeoutExpired):
        raise SystemExit("FAIL isolated process or deadline (diagnostics withheld)") from None
