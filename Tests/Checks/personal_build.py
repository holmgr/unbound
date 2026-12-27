"""Personal builds must come from the intended clean Git snapshot."""
from pathlib import Path
import runpy
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[2] / "scripts/build-personal"


class PersonalBuild(unittest.TestCase):
    def git(self, *args):
        return subprocess.check_output(["git", *args], cwd=self.root, text=True).strip()

    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.git("init", "--quiet", "-b", "main")
        self.git("config", "user.name", "Fixture")
        self.git("config", "user.email", "fixture@example.invalid")
        self.git("-c", "commit.gpgsign=false", "commit", "--quiet", "--allow-empty", "-m", "baseline")
        self.git("update-ref", "refs/remotes/origin/main", "HEAD")

    def test_selects_clean_main_at_fetched_revision(self):
        self.assertTrue(SCRIPT.is_file(), "missing personal build command")
        select = runpy.run_path(str(SCRIPT))["personal_revision"]
        self.assertEqual(select(self.root), self.git("rev-parse", "HEAD"))

    def test_rejects_worktree_edits_and_unpublished_commits(self):
        select = runpy.run_path(str(SCRIPT))["personal_revision"]
        (self.root / "source.swift").write_text("untracked")
        with self.assertRaisesRegex(SystemExit, "clean"):
            select(self.root)
        self.git("add", "source.swift")
        with self.assertRaisesRegex(SystemExit, "clean"):
            select(self.root)
        self.git("-c", "commit.gpgsign=false", "commit", "--quiet", "-m", "local")
        with self.assertRaisesRegex(SystemExit, "origin/main"):
            select(self.root)

    def test_refuses_a_feature_branch_even_at_the_same_commit(self):
        self.git("switch", "--quiet", "-c", "feature")
        result = subprocess.run([SCRIPT, "--ad-hoc"], cwd=self.root, capture_output=True, timeout=5)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b"main", result.stderr)
        self.assertFalse((self.root / ".build").exists())


if __name__ == "__main__":
    unittest.main()
