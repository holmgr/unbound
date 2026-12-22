"""Integration tests against a local ad hoc Release archive and the UI test bundle."""
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import unittest

ARCHIVE = Path(sys.argv.pop(1))
TEST_APP = Path(sys.argv.pop(1))


def check(app):
    return subprocess.run(
        [sys.executable, "scripts/check-archive.py", app],
        check=False, capture_output=True, timeout=30
    )


class ArchiveChecks(unittest.TestCase):
    def test_release(self):
        result = check(ARCHIVE)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_rejects_test_profile(self):
        result = check(TEST_APP)
        self.assertEqual(result.returncode, 1)
        self.assertIn(b"archive rejected", result.stderr)

    def test_requires_an_alternate_pdf_viewer(self):
        for field, value in (("CFBundleTypeRole", "Editor"), ("LSHandlerRank", "Owner"),
                             ("LSItemContentTypes", ["public.data"])):
            with self.subTest(field=field), tempfile.TemporaryDirectory() as root:
                app = Path(root) / "Unbound.app"
                subprocess.run(["ditto", ARCHIVE, app], check=True)
                path = app / "Contents" / "Info.plist"
                info = plistlib.loads(path.read_bytes())
                info["CFBundleDocumentTypes"][0][field] = value
                path.write_bytes(plistlib.dumps(info))
                result = check(app)
                self.assertEqual(result.returncode, 1)
                self.assertIn(b"document types", result.stderr)

    def test_rejects_experiment_resource(self):
        with tempfile.TemporaryDirectory() as root:
            app = Path(root) / "Unbound.app"
            subprocess.run(["ditto", ARCHIVE, app], check=True)
            (app / "Contents" / "Resources" / "UnboundLab").touch()
            self.assertEqual(check(app).returncode, 1)

    def test_rejects_resigned_fixture_resources(self):
        for name in ("LocalPublisher", "FixtureRoute", "https_fixture.py", "cold-restart.json",
                     "Unbound_Ordinary_Folder", "local-restart.json", "LocalRestart"):
            with self.subTest(resource=name), tempfile.TemporaryDirectory() as root:
                app = Path(root) / "Unbound.app"
                subprocess.run(["ditto", ARCHIVE, app], check=True)
                (app / "Contents" / "Resources" / name).write_bytes(b"fixture")
                subprocess.run(["codesign", "--force", "--sign", "-", "--options", "runtime",
                                "--preserve-metadata=entitlements", app], check=True, capture_output=True)
                subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
                result = check(app)
                self.assertEqual(result.returncode, 1)
                self.assertIn(b"test resource", result.stderr)

    def test_requires_app_scoped_bookmarks_without_file_write_access(self):
        output = subprocess.run(["codesign", "-d", "--entitlements", "-", "--xml", ARCHIVE],
                                capture_output=True, check=True, timeout=20).stdout
        access = {name: value for name, value in plistlib.loads(output).items()
                  if name.startswith("com.apple.security.files.")}
        self.assertEqual(access, {
            "com.apple.security.files.user-selected.read-only": True,
            "com.apple.security.files.bookmarks.app-scope": True,
        })

    def test_rejects_driver_artifact_without_logging_path(self):
        with tempfile.TemporaryDirectory() as root:
            app = Path(root) / "DO-NOT-LOG.app"
            subprocess.run(["ditto", ARCHIVE, app], check=True)
            (app / "Contents" / "Resources" / "unbound-driver").write_text("unexpected")
            result = check(app)
            self.assertEqual(result.returncode, 1)
            self.assertNotIn(b"DO-NOT-LOG", result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
