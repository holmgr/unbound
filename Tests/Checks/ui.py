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
    if [[ $4 == *ordinarySceneLibraryAndContinueInTheWindow* ]]; then
        [[ $4 == *ordinarySceneKeepsTheEntireMixedListReachableDuringRecovery* &&
           $4 == *ordinarySceneLibraryReturnsToTheSameManualAfterReadingChangesItsRank* ]]
        for name in window-{continue,library}-{480,880,1200} {window-,}{recover,return}-480; do
            echo image > "$name-light.png"
            if [[ $MODE != incomplete || $name != window-return-480 ]]; then
                echo image > "$name-dark.png"
            fi
        done
    else
        for name in find find-incomplete find-no-text; do
            echo image > "$name-light.png"
            if [[ $MODE != incomplete || $name != find-no-text ]]; then
                echo image > "$name-dark.png"
            fi
        done
    fi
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
        self.assertIn("find-incomplete-light.png", first.stdout)
        self.assertIn("find-no-text-dark.png", first.stdout)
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

    def test_library_includes_both_surfaces_recovery_and_keyboard_return(self):
        self.assertEqual(self.invoke("test", "library").returncode, 0)
        self.assertFalse((self.root / ".build").exists())
        result = self.invoke("preview", "library")
        self.assertEqual(result.returncode, 0, result.stderr)
        paths = {Path(p).name for p in result.stdout.splitlines() if p.endswith(".png")}
        self.assertEqual(len(paths), 20)
        self.assertIn("window-continue-480-light.png", paths)
        self.assertIn("window-library-1200-dark.png", paths)
        self.assertIn("recover-480-dark.png", paths)
        self.assertIn("window-return-480-light.png", paths)
        missing = self.invoke("preview", "library", mode="incomplete")
        self.assertNotEqual(missing.returncode, 0)
        self.assertNotIn(".png", missing.stdout)


if __name__ == "__main__":
    unittest.main()
