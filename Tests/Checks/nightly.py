"""Check orchestration without building or acquiring a desktop lease."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


class NightlyChecks(unittest.TestCase):
    def test_runs_every_lane_and_preserves_pending_and_failures(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            (root / "scripts").mkdir()
            shutil.copy("scripts/verify", root / "scripts/nightly")
            shutil.copy(".xcode-version", root)
            for name, body in [
                ("xcodebuild", "printf 'Xcode 27.3\\nBuild version 27C47\\n'"),
                ("scripts/verify", 'echo "$1" >> lanes\n'
                 'if [ "$1" = ui ]; then exit "$UI"; fi\n'
                 'if [ "$1" = address ]; then exit "$ADDRESS"; fi\nexit 0'),
            ]:
                stub = root / name
                stub.write_text("#!/bin/sh\n" + body)
                stub.chmod(0o700)
            for ui, address, expected in [(0, 0, 0), (75, 0, 75), (75, 1, 1), (65, 0, 1)]:
                summary = root / "summary"
                summary.write_text("")
                env = dict(os.environ, GITHUB_STEP_SUMMARY=str(summary), PATH=work + ":" + os.environ["PATH"],
                           UI=str(ui), ADDRESS=str(address))
                result = subprocess.run([root / "scripts/nightly", "nightly"], env=env, capture_output=True)
                self.assertEqual(result.returncode, expected, result.stderr)
                self.assertEqual((root / "lanes").read_text().split(), "core app ui release address thread".split())
                (root / "lanes").unlink()
                rows = [line.split("|") for line in summary.read_text().splitlines() if line.startswith("| ")][1:]
                self.assertEqual([row[1].strip() for row in rows], "core app ui release address thread".split())
                self.assertEqual([row[2].strip() for row in rows], [
                    "Passed", "Passed", {0: "Passed", 75: "Pending", 65: "Failed"}[ui],
                    "Passed", "Failed" if address else "Passed", "Passed"])
                for row in rows:
                    self.assertRegex(row[3].strip(), r"^[0-9]+s$")


if __name__ == "__main__":
    unittest.main()
