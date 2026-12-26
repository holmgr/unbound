"""Exercise the local scene command with controlled Swift test output."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


class PreviewTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        scripts = self.root / "scripts"
        scripts.mkdir()
        self.assertTrue((ROOT / "scripts/ui").is_file(), "missing focused scene command")
        shutil.copy(ROOT / "scripts/ui", scripts)
        runner = scripts / "test-swift"
        runner.write_text("""#!/bin/bash
set -eu
if [[ ${UNBOUND_ORDINARY_PREVIEWS:-} == 1 ]]; then
    cd ".build/OrdinaryScene/$UNBOUND_PREVIEW_RUN"
    echo image > find-light.png
    if [[ $MODE != incomplete ]]; then echo image > find-dark.png; fi
fi
if [[ $MODE == failed ]]; then exit 1; fi
""")
        runner.chmod(0o700)

    def invoke(self, *args, mode="complete"):
        return subprocess.run([self.root / "scripts/ui", *args], timeout=5,
                              env=dict(os.environ, MODE=mode, UNBOUND_ORDINARY_PREVIEWS="1"),
                              capture_output=True, text=True)

    def test_only_complete_fresh_runs_publish_results(self):
        first = self.invoke("preview", "find")
        self.assertEqual(first.returncode, 0, first.stderr)
        self.assertIn("find-light.png", first.stdout)
        self.assertIn("find-dark.png", first.stdout)
        self.assertIn("scripts/ui preview find", first.stdout)
        for mode in ("incomplete", "failed"):
            result = self.invoke("preview", "find", mode=mode)
            self.assertNotEqual(result.returncode, 0)
            self.assertNotIn(".png", result.stdout)
        self.assertEqual(len(list(self.root.glob(".build/OrdinaryScene/*/find-light.png"))), 3)

    def test_test_mode_never_exports_and_rejects_unknown_selections(self):
        self.assertEqual(self.invoke("test", "reader").returncode, 0)
        self.assertFalse((self.root / ".build").exists())
        for args in (("preview", "private"), ("test", ".*"), ("preview", "find", "extra")):
            self.assertEqual(self.invoke(*args).returncode, 2)


if __name__ == "__main__":
    unittest.main()
