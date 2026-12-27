"""Check the shared scheme and signed products without launching a reader."""
from pathlib import Path
import json
import plistlib
import subprocess
import unittest
import xml.etree.ElementTree as ET


class BuildProfiles(unittest.TestCase):
    def test_scheme_reserves_personal_identity_for_archive(self):
        scheme = ET.parse("Unbound.xcodeproj/xcshareddata/xcschemes/Unbound.xcscheme")
        for action, expected in (("Launch", "Debug"), ("Profile", "DevRelease"),
                                 ("Test", "UITest"), ("Analyze", "Debug"), ("Archive", "Release")):
            with self.subTest(action=action):
                self.assertEqual(scheme.find(action + "Action").get("buildConfiguration"), expected)

    def test_implicit_build_uses_development(self):
        project = plistlib.loads(subprocess.check_output(
            ["plutil", "-convert", "xml1", "-o", "-", "Unbound.xcodeproj/project.pbxproj"]))
        lists = [obj for obj in project["objects"].values() if obj["isa"] == "XCConfigurationList"]
        self.assertTrue(lists)
        for settings in lists:
            self.assertEqual(settings["defaultConfigurationName"], "Debug")

    def test_profile_build_uses_release_optimization(self):
        settings = json.loads(subprocess.check_output([
            "xcodebuild", "-project", "Unbound.xcodeproj", "-scheme", "Unbound",
            "-destination", "platform=macOS,arch=arm64", "-derivedDataPath", ".build/DerivedData",
            "-configuration", "DevRelease", "-showBuildSettings", "-json",
        ], timeout=90))
        app = next(item["buildSettings"] for item in settings if item["target"] == "Unbound")
        self.assertEqual(app["SWIFT_OPTIMIZATION_LEVEL"], "-O")
        self.assertEqual(app["SWIFT_COMPILATION_MODE"], "wholemodule")
        self.assertNotIn("DEBUG", app.get("SWIFT_ACTIVE_COMPILATION_CONDITIONS", "").split())

    def test_sandboxed_development_and_test_products(self):
        products = Path(".build/DerivedData/Build/Products")
        for config in ("Debug", "DevRelease", "UITest"):
            with self.subTest(config=config):
                fixture = config == "UITest"
                name = "Unbound Test" if fixture else "Unbound Dev"
                identifier = "com.holmgr.Unbound.UIFixture" if fixture else "com.holmgr.Unbound.Development"
                app = products / config / ("Unbound.app" if fixture else "Unbound Dev.app")
                info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
                self.assertEqual(info["CFBundleIdentifier"], identifier)
                self.assertEqual(info["CFBundleDisplayName"], name)
                self.assertEqual([doc["LSHandlerRank"] for doc in info["CFBundleDocumentTypes"]],
                                 ["None", "None"])
                subprocess.run(["codesign", "--verify", "--strict", app], check=True)
                entitlements = plistlib.loads(subprocess.check_output(
                    ["codesign", "-d", "--entitlements", "-", "--xml", app], stderr=subprocess.DEVNULL))
                self.assertIs(entitlements["com.apple.security.app-sandbox"], True)
                self.assertNotIn("com.apple.security.application-groups", entitlements)
                self.assertNotIn("keychain-access-groups", entitlements)


if __name__ == "__main__":
    unittest.main()
