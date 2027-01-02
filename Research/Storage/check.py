"""Build both isolated research apps, without provisioning, installing or launching."""
from pathlib import Path
import os
import plistlib
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
APP = "Unbound Storage Trial"
BUNDLE = "com.holmgr.Unbound.StorageTrial"
os.environ.setdefault("DEVELOPER_DIR", "/Applications/Xcode.app/Contents/Developer")
SWIFT = ["xcrun", "swiftc", "-swift-version", "6", "-warnings-as-errors",
         "-parse-as-library", "-target", f"{os.uname().machine}-apple-macosx14.0"]


def run(*args):
    subprocess.run(args, cwd=ROOT, check=True)


def check_unsigned(executable):
    commands = subprocess.check_output(["xcrun", "otool", "-l", executable])
    if b"LC_CODE_SIGNATURE" in commands or b"LC_MAIN" not in commands:
        raise SystemExit("Expected an unsigned trial executable")


def build(directory, earlier):
    generation = "Earlier" if earlier else "Fresh"
    contents = directory / generation / (APP + ".app") / "Contents"
    executable = contents / "MacOS" / "StorageTrial"
    executable.parent.mkdir(parents=True)
    metadata = dict(CFBundleIdentifier=BUNDLE, CFBundleExecutable=executable.name,
                    CFBundlePackageType="APPL", CFBundleName=APP, CFBundleDisplayName=APP,
                    CFBundleVersion="1" if earlier else "2", CFBundleShortVersionString="1.0",
                    LSMinimumSystemVersion="14.0", NSHighResolutionCapable=True)
    (contents / "Info.plist").write_bytes(plistlib.dumps(metadata))
    sources = sorted((ROOT / "Sources/UnboundCore").rglob("*.swift"))
    if earlier:
        sources.append(HERE / "TrialRecord.swift")
        checks = directory / "ContinuityChecks"
        run(*SWIFT, "-whole-module-optimization", "-Onone", "-package-name", "Unbound",
            *sources, HERE / "ContinuityChecks.swift", "-o", checks)
        run(checks)
    run(*SWIFT, "-whole-module-optimization", "-Onone", "-package-name", "Unbound",
        "-Xlinker", "-no_adhoc_codesign", "-D", "EARLIER_TRIAL" if earlier else "FRESH_TRIAL",
        *sources, HERE / "TrialCleanup.swift", HERE / "TrialProfile.swift", HERE / "Trial.swift", "-o", executable)
    run("plutil", "-lint", contents / "Info.plist")
    check_unsigned(executable)
    return metadata


def main():
    scratch = ROOT / ".build"
    scratch.mkdir(exist_ok=True)
    directory = Path(tempfile.mkdtemp(prefix="StorageTrial-", dir=scratch))
    checks = directory / "ProfileChecks"
    run(*SWIFT, HERE / "TrialProfile.swift", HERE / "ProfileChecks.swift", "-o", checks)
    run(checks)
    cleanup = directory / "CleanupChecks"
    run(*SWIFT, HERE / "TrialCleanup.swift", HERE / "CleanupChecks.swift", "-o", cleanup)
    run(cleanup)
    earlier = build(directory, True)
    fresh = build(directory, False)
    if earlier.pop("CFBundleVersion") == fresh.pop("CFBundleVersion") or earlier != fresh:
        raise SystemExit("Unexpected upgrade identities")
    print("Both unsigned hosts built under", directory.relative_to(ROOT))


if __name__ == "__main__":
    main()
