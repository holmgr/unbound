"""Report only known diagnostic milestones. The pipeline also requires xcodebuild success."""
import re
import sys

expected = [appearance + b" " + event for appearance in (b"light", b"dark") for event in (b"start", b"finish")]
seen = []
for line in sys.stdin.buffer:
    if match := re.fullmatch(rb"UNBOUND-AUDIT ((?:light|dark) (?:start|finish))", line.strip()):
        seen.append(match[1])
        print("Welcome audit", match[1].decode("ascii"), flush=True)
    elif b"accessibilityAudit Code=-56" in line or b"Audit failed to complete in time" in line:
        print("Accessibility audit code -56", flush=True)
    elif b"com.apple.dt.XCTest.XCTFuture Code=1000" in line:
        print("XCTest code 1000", flush=True)
if seen != expected:
    sys.exit("Incomplete probe. Check the local Xcode result under .build/AuditProbe/Logs/Test.")
