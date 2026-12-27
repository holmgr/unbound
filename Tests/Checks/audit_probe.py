"""Exercise the opt-in audit selector without a login session."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

VERIFY = Path(__file__).resolve().parents[2] / "scripts" / "verify"


class AuditProbeTests(unittest.TestCase):
    def probe(self, *args, lines="", status=0, locked=False):
        with tempfile.TemporaryDirectory() as work:
            for name, body in [("getconf", 'echo "$LOCK_DIR"'), ("swift", "exit 1" if locked else "exit 0")]:
                stub = Path(work) / name
                stub.write_text("#!/bin/sh\n" + body)
                stub.chmod(0o700)
            runner = Path(work) / "xcodebuild"
            runner.write_text("""#!/bin/bash
if [[ $1 == -version ]]; then printf 'Xcode 27.3\\nBuild version 27C47\\n'; exit; fi
[[ " $* " == *" -configuration UITest "* ]] || exit 78
echo 'PRIVATE-MARKER' >&2
echo "$LINES"
exit "$RESULT"
""")
            runner.chmod(0o700)
            env = dict(os.environ, LOCK_DIR=work, PATH=work + ":" + os.environ["PATH"], LINES=lines, RESULT=str(status))
            result = subprocess.run([VERIFY, "audit-probe", *args], env=env, timeout=5,
                                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        self.assertNotIn(b"PRIVATE-MARKER", result.stdout)
        return result

    def test_reports_blocked_session_before_audit_pipeline(self):
        result = self.probe("action", locked=True)
        self.assertEqual(result.returncode, 75)
        self.assertIn(b"UI blocked", result.stdout)

    def test_requires_an_explicit_single_type(self):
        for args in [(), ("action", "contrast"), ("-skip-testing:UnboundUITests",), ("unknown",)]:
            self.assertEqual(self.probe(*args).returncode, 2)

    def test_requires_both_appearances_and_successful_xctest(self):
        light = "UNBOUND-AUDIT light start\nUNBOUND-AUDIT light finish"
        complete = light + "\n" + light.replace("light", "dark")
        for kind in ["action", "parentChild", "contrast", "elementDetection",
                     "hitRegion", "sufficientElementDescription"]:
            self.assertEqual(self.probe(kind, lines=complete).returncode, 0)
        for incomplete in ("", light, complete + "\n" + light):
            self.assertNotEqual(self.probe("action", lines=incomplete).returncode, 0)
        self.assertNotEqual(self.probe("action", lines=complete, status=65).returncode, 0)

    def test_distinguishes_automation_startup_from_audit_timeout(self):
        startup = self.probe("action", lines="Error Domain=com.apple.dt.XCTest.XCTFuture Code=1000", status=65)
        timeout = self.probe("action", lines="UNBOUND-AUDIT light start\n"
                             "Error Domain=com.apple.xcode.xctest.accessibilityAudit Code=-56", status=65)
        self.assertIn(b"XCTest code 1000", startup.stdout)
        self.assertIn(b"audit code -56", timeout.stdout)
        self.assertNotIn(b"audit code -56", startup.stdout)
        self.assertNotEqual(startup.returncode, 0)
        self.assertNotEqual(timeout.returncode, 0)


if __name__ == "__main__":
    unittest.main()
