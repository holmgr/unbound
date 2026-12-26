"""Exercise the launch monitor with disposable stand-ins for the UITest app."""
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import time
import unittest

CHECK = Path(__file__).resolve().parents[2] / "scripts/check-launch.py"


class LaunchChecks(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.work = Path(directory.name)
        contents = self.work / ".build/DerivedData/Build/Products/UITest/Unbound.app/Contents"
        self.app = contents / "MacOS/Unbound"
        self.app.parent.mkdir(parents=True)
        self.info = contents / "Info.plist"
        self.info.write_bytes(plistlib.dumps({"CFBundleIdentifier": "com.holmgr.Unbound.UIFixture"}))

    def launch(self, body):
        self.app.write_text(
            "#!/bin/bash\n"
            '[[ "$*" == "-ApplePersistenceIgnoreState YES -NSApplicationCrashOnExceptions YES" ]] || exit 78\n'
            "echo PRIVATE-MARKER\necho PRIVATE-MARKER >&2\n" + body)
        self.app.chmod(0o700)
        return subprocess.Popen([sys.executable, CHECK], cwd=self.work,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT)

    def test_even_a_clean_early_exit_fails_without_exposing_output(self):
        for status in (0, 37):
            with self.launch(f"exit {status}") as monitor:
                output, _ = monitor.communicate(timeout=5)
                self.assertNotEqual(monitor.returncode, 0)
                self.assertIn(f"status {status}".encode(), output)
                self.assertNotIn(b"PRIVATE-MARKER", output)

    def test_refuses_real_profile_before_launch(self):
        self.info.write_bytes(plistlib.dumps({"CFBundleIdentifier": "com.holmgr.Unbound"}))
        with self.launch("touch started") as monitor:
            monitor.communicate(timeout=5)
            self.assertNotEqual(monitor.returncode, 0)
            self.assertFalse((self.work / "started").exists())

    def test_interruption_reaps_a_child_that_ignores_termination(self):
        marker = self.work / "pid"
        with self.launch("trap '' TERM\necho $$ > pid\nexec /bin/sleep 20") as monitor:
            deadline = time.monotonic() + 4
            while not marker.exists() and monitor.poll() is None and time.monotonic() < deadline:
                time.sleep(0.01)
            monitor.terminate()
            output, _ = monitor.communicate(timeout=5)
            self.assertNotEqual(monitor.returncode, 0)
            self.assertNotIn(b"PRIVATE-MARKER", output)
            self.assertTrue(marker.exists())
            with self.assertRaises(ProcessLookupError):
                os.kill(int(marker.read_text()), 0)


if __name__ == "__main__":
    unittest.main()
