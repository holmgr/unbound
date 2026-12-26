"""Use isolated lock directories and simulated screen state. No desktop required."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest

RUN = Path(__file__).resolve().parents[2] / "scripts/desktop.py"


class DesktopTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        for name, body in [("getconf", 'echo "$LOCK_DIR"'), ("swift", 'exit "$DISPLAY_STATUS"')]:
            path = self.root / name
            path.write_text("#!/bin/sh\n" + body)
            path.chmod(0o700)
        self.env = dict(os.environ, PATH=str(self.root) + ":" + os.environ["PATH"],
                        DISPLAY_STATUS="0", LOCK_DIR=str(self.root))
        self.other = self.root / "other"
        self.other.mkdir()

    def invoke(self, mode):
        return subprocess.run([sys.executable, RUN, mode, "touch", "ran"], cwd=self.other,
                              env=self.env, capture_output=True, timeout=3)

    def test_locked_session_blocks_input_but_allows_launch_monitor(self):
        self.env["DISPLAY_STATUS"] = "1"
        result = self.invoke("ui")
        self.assertIn(b"blocked", result.stderr)
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((self.other / "ran").exists())
        self.assertEqual(self.invoke("launch").returncode, 0)

    def test_contention_across_checkouts_and_interrupted_owner(self):
        for mode in ("ui", "launch"):
            with subprocess.Popen([sys.executable, RUN, mode, "/bin/sh", "-c",
                                   "echo ready; exec sleep 15"], cwd=self.root, env=self.env,
                                  stdout=subprocess.PIPE) as owner:
                try:
                    self.assertEqual(owner.stdout.readline(), b"ready\n")
                    start = time.monotonic()
                    result = self.invoke("ui")
                    self.assertEqual(result.returncode, 75)
                    self.assertIn(b"busy", result.stderr)
                    self.assertLess(time.monotonic() - start, 2)
                finally:
                    owner.terminate()
            self.assertEqual(self.invoke("ui").returncode, 0)


if __name__ == "__main__":
    unittest.main()
