"""Emit only test counts, known source locations and fixed categories.

Swift Testing can expand the entire graph of a failed assertion, including
the text of an open PDF. Treat both output streams as sensitive on every run.
"""
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
SOURCES = {p.name.encode() for base in ("App", "Sources", "Tests", "UITests")
           for p in (ROOT / base).rglob("*.swift")
           if re.fullmatch(r"[A-Za-z0-9_+]+\.swift", p.name)}
SUMMARY = re.compile(
    r"(?:✔|✘) Test run with ([0-9]{1,8}) tests? in \d{1,8} suites? "
    r"(?:passed|failed) after [0-9.]{1,14} seconds?(?: with \d{1,8} issues?)?\.".encode())
CORPUS = re.compile(
    rb"Corpus [HD][0-9]{2} pages [1-9][0-9]{0,3} passages [0-9]{1,5} warnings [0-9]{1,4} "
    rb"errors (?:manual|[0-9]{1,6}/[0-9]{1,6})")
REFLOW = re.compile(rb"Reflow [12]x width (?:500|1010) (?:delta|refined) (?:0|[1-9][0-9]{0,5})\.[0-9]{3} pt")
ORDINAL = rb"(?:[1-9][0-9]?|99\+)"
COUNT = rb"(?:0|" + ORDINAL + rb")"
PUBLISHER = re.compile(
    rb"Publisher ([A-Za-z0-9_+]+Tests\.swift):[1-9][0-9]{0,6} address-in-use (?:waiting|failed) "
    rb"(?:no-path|no-port|port) (?:0|[1-9][0-9]{0,6}) us"
    rb"(?: listener " + ORDINAL + rb" client " + ORDINAL + rb" created " + ORDINAL
    + rb" admitted " + COUNT + rb" gets " + COUNT + rb")?")
LOCATION = re.compile(rb"([A-Za-z0-9_+]+\.swift):([0-9]{1,7}:[0-9]{1,7}):")
SANITIZER = re.compile(rb"(?:WARNING|ERROR|SUMMARY): (AddressSanitizer|ThreadSanitizer|LeakSanitizer):")
THREAD_KIND = re.compile(
    rb" (data race|Swift access race|lock-order-inversion|heap-use-after-free|thread leak|"
    rb"use of an invalid mutex|unlock of an unlocked mutex)(?=\s|$)")
THREAD_FRAME = re.compile(
    rb"^\s*#[0-9]{1,3}\s+.*[ /]([A-Za-z0-9_+]+\.swift):([0-9]{1,7}(?::[0-9]{1,7})?)(?=\s|$)")


def filter_errors(lines):
    has_tests = False
    malformed = False
    thread_frames = None
    publisher_reports = 0
    for raw in lines:
        line = raw.rstrip(b"\r\n")
        if summary := SUMMARY.fullmatch(line):
            thread_frames = None
            has_tests |= int(summary[1]) > 0
            yield line
        elif CORPUS.fullmatch(line) or REFLOW.fullmatch(line):
            yield line
        elif conflict := PUBLISHER.fullmatch(line):
            if publisher_reports < 12 and conflict[1] in SOURCES:
                publisher_reports += 1
                yield line
        elif line.startswith(b"Corpus H"):
            malformed = True
        elif match := SANITIZER.search(line):
            thread_frames = None
            if match[1] == b"ThreadSanitizer" and not match[0].startswith(b"SUMMARY"):
                thread_frames = set()
                if kind := THREAD_KIND.match(line, match.end()):
                    yield b"error: ThreadSanitizer: " + kind[1]
                    continue
            yield b"error: " + match[1] + b" reported an issue"
        elif thread_frames is not None and len(thread_frames) < 12 and (frame := THREAD_FRAME.match(line)):
            if frame[1] in SOURCES and frame.groups() not in thread_frames:
                thread_frames.add(frame.groups())
                yield b"  ThreadSanitizer frame: " + frame[1] + b":" + frame[2]
        elif b"recorded an issue" in line or b"error:" in line or b"warning:" in line:
            severity = b"warning:" if b"warning:" in line and b"error:" not in line else b"error:"
            match = LOCATION.search(line)
            if match and match[1] in SOURCES:
                yield severity + b" " + match[1] + b":" + match[2] + b" (test details withheld)"
            else:
                yield severity + b" test details withheld"
    if malformed:
        raise SystemExit("Malformed held-out counts")
    if not has_tests:
        raise SystemExit("error: No completed Swift test results")


if __name__ == "__main__":
    for diagnostic in filter_errors(sys.stdin.buffer):
        sys.stdout.buffer.write(diagnostic + b"\n")
