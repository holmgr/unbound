"""Inspect a built Mac app without printing data found within it."""
import plistlib
from pathlib import Path
import subprocess
import sys


class Rejection(ValueError):
    """Only fixed, data-independent reason codes may leave the checker."""


def require(condition, reason):
    if not condition:
        raise Rejection(reason)


def inspect(app):
    contents = app / "Contents"
    info = plistlib.loads((contents / "Info.plist").read_bytes())
    require(info.get("CFBundleIdentifier") == "com.holmgr.Unbound", "unexpected profile")
    require(info.get("LSMinimumSystemVersion") == "14.0", "deployment floor")
    require(info.get("CFBundleIconName") == "Unbound", "missing layered icon")
    require("NSAppTransportSecurity" not in info, "unexpected trust settings")
    require(info.get("CFBundleDocumentTypes") == [{
        "CFBundleTypeName": "PDF Document", "CFBundleTypeRole": "Viewer",
        "LSHandlerRank": "Alternate", "LSItemContentTypes": ["com.adobe.pdf"],
    }, {
        "CFBundleTypeName": "Web Internet Location", "CFBundleTypeRole": "Viewer",
        "LSHandlerRank": "Alternate", "LSItemContentTypes": ["com.apple.web-internet-location"],
    }] and "CFBundleURLTypes" not in info, "document types")
    resources = contents / "Resources"
    require(all((resources / name).is_file() for name in ("Unbound.icns", "Assets.car")), "icons")
    forbidden = (
        b"unbounddriver", b"unbound-driver", b"unboundfixtures", b"loopbacktransport",
        b"scriptedauth", b"xctest", b"testcertificate", b"private-lock.json",
        b"fixturecredential", b"fixtureroute", b"localpublisher", b"https_fixture",
        b"bookmarks.json", b"bookmarkrestart", b"offline-version.json", b"offlineversionrestart",
        b"passage-history.json", b"passage-resume.json", b"passagerestart",
        b"cold-restart.json", b"coldrestart", b"networktrial", b"scriptedtransport",
        b"local-restart.json", b"localrestart", b"policy-restart.json", b"policyrestart",
        b"linked-refresh.json", b"linked-schedule.json", b"linked-online.json", b"linkedscenario", b"reader-smoke.json",
        b"linked-storage.json", b"lease-restart.json", b"leaserestart", b"library-setup.json",
        b"file-import.json", b"importrestart",
        b"importedretirementrestart", b"fixtureenrollmentitems", b"storagetrialapp", b"trialprofile",
        b"private-removal.json", b"privateremovalrestart", b"removalfixtureowner",
        b"review.webloc", b"unbound_driver_profile_fd",
        b"unbound_ordinary_folder", b"rendercomparison", b"unboundlab", b"unbound-lab", b"webreadertrial",
    )
    for item in contents.rglob("*"):
        require(not item.is_symlink(), "unexpected link")
        require(not any(term in item.name.lower().encode() for term in forbidden), "test resource")
        if item.is_file() and item.parent == contents / "MacOS":
            require(item.name == "Unbound", "unexpected executable")
            binary = item.read_bytes().lower()
            require(not any(term in binary for term in forbidden), "test code")

    def codesign(*arguments):
        return subprocess.run(
            ["/usr/bin/codesign", *arguments, app], capture_output=True, check=True, timeout=20
        )

    codesign("--verify", "--deep", "--strict")
    flags = [line for line in codesign("-dv").stderr.splitlines() if line.startswith(b"CodeDirectory ")]
    require(len(flags) == 1 and b"runtime" in flags[0], "hardened runtime")
    entitlements = plistlib.loads(codesign("-d", "--entitlements", "-", "--xml").stdout)
    required = {"com.apple.security.app-sandbox", "com.apple.security.files.user-selected.read-only",
                "com.apple.security.files.bookmarks.app-scope", "com.apple.security.network.client"}
    require(all(entitlements.get(key) is True for key in required), "sandbox")
    signing = {"com.apple.application-identifier", "com.apple.developer.team-identifier", "keychain-access-groups"}
    require(set(entitlements) <= required | signing, "unexpected capability")


if __name__ == "__main__":
    try:
        inspect(Path(sys.argv[1]))
    except Rejection as failure:
        sys.exit(f"archive rejected ({failure})")
    except (OSError, ValueError, IndexError, plistlib.InvalidFileException, subprocess.SubprocessError):
        sys.exit("archive rejected")
    print("Release app passed local signature, capability and test-exclusion checks.")
