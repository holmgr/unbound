"""Integration tests against a local ad hoc Release archive and the UI test bundle."""
from pathlib import Path
import plistlib
import runpy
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

    def test_ad_hoc_archive_cannot_satisfy_personal_team_signing(self):
        verify = runpy.run_path("scripts/build-personal").get("check_signing")
        self.assertIsNotNone(verify)
        verify(ARCHIVE, ad_hoc=True)
        with self.assertRaisesRegex(SystemExit, "signing"):
            verify(ARCHIVE, ad_hoc=False)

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

    def test_requires_an_alternate_web_location_viewer_without_claiming_schemes(self):
        actual = plistlib.loads((ARCHIVE / "Contents" / "Info.plist").read_bytes())
        self.assertIn({
            "CFBundleTypeName": "Web Internet Location", "CFBundleTypeRole": "Viewer",
            "LSHandlerRank": "Alternate", "LSItemContentTypes": ["com.apple.web-internet-location"],
        }, actual["CFBundleDocumentTypes"])
        self.assertNotIn("CFBundleURLTypes", actual)
        for field, value in (("CFBundleTypeRole", "Editor"), ("LSHandlerRank", "Owner"),
                             ("LSItemContentTypes", ["public.url"]), ("CFBundleURLTypes", ["https"])):
            with self.subTest(field=field), tempfile.TemporaryDirectory() as root:
                app = Path(root) / "Unbound.app"
                subprocess.run(["ditto", ARCHIVE, app], check=True)
                path = app / "Contents" / "Info.plist"
                info = plistlib.loads(path.read_bytes())
                if field == "CFBundleURLTypes":
                    info[field] = [{"CFBundleURLSchemes": value}]
                else:
                    info["CFBundleDocumentTypes"][1][field] = value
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
        driver = Path(__file__).resolve().parents[2] / "Sources" / "UnboundDriver"
        scenarios = {path.name for path in (driver / "Scenarios").glob("*.json")}
        workers = {path.stem for path in driver.glob("*Restart.swift")}
        self.assertIn("reader-smoke.json", scenarios)
        self.assertIn("ColdRestart", workers)
        other = {"StorageTrialApp", "TrialProfile", "FixtureEnrollmentItems", "LocalPublisher", "FixtureRoute", "https_fixture.py", "Unbound_Ordinary_Folder",
                 "LinkedScenario", "RemovalFixtureOwner", "Review.webloc", "UNBOUND_DRIVER_PROFILE_FD"}
        for name in sorted(scenarios | workers | other):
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

    def test_requires_only_client_networking(self):
        output = subprocess.run(["codesign", "-d", "--entitlements", "-", "--xml", ARCHIVE],
                                capture_output=True, check=True, timeout=20).stdout
        entitlements = plistlib.loads(output)
        client = "com.apple.security.network.client"
        server = "com.apple.security.network.server"
        with self.subTest(capabilities="release"):
            self.assertEqual({name: value for name, value in entitlements.items()
                              if name.startswith("com.apple.security.network.")}, {client: True})
        for label, reason in (("missing-client", b"sandbox"), ("listener", b"unexpected capability")):
            with self.subTest(capabilities=label), tempfile.TemporaryDirectory() as root:
                app = Path(root) / "Unbound.app"
                subprocess.run(["ditto", ARCHIVE, app], check=True)
                modified = dict(entitlements)
                if label == "listener":
                    modified.update({client: True, server: True})
                else:
                    modified.pop(client, None)
                config = Path(root) / "capabilities.plist"
                config.write_bytes(plistlib.dumps(modified))
                subprocess.run(["codesign", "--force", "--sign", "-", "--options", "runtime",
                                "--entitlements", config, app], capture_output=True, check=True, timeout=20)
                subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
                result = check(app)
                self.assertEqual(result.returncode, 1)
                self.assertIn(reason, result.stderr)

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
