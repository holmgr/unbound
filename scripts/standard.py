"""Run the desktop-free subset. Full corpus accounting belongs to verify core."""
import re
import subprocess
import sys

SCENES = (
    "ordinarySceneBookmarksDistinguishRemovalOnTheSamePage",
    "ordinarySceneOfflineRecoveryOffersPreviousVersionBesidePublisherAction",
    "ordinarySceneLibraryReturnsToTheSameManualAfterReadingChangesItsRank",
    "ordinarySceneFindNavigatesTheWholeManualInANarrowWindow",
)
MODULES = ("UnboundCoreTests", "UnboundRenderingTests")
SELECT = (r"^(" + "|".join(MODULES) + r")\.|^UnboundSceneTests\.([^/]+/)?("
          + "|".join(SCENES) + r")\(")
SLOW = "fileDropTimesOutAfterFifteenSecondsAndCancelsTheProvider"


def expected(inventory):
    selected = [case for case in inventory if re.search(SELECT, case) and SLOW not in case]
    counts = [sum(case.startswith(module + ".") for case in selected) for module in MODULES]
    scenes = [case for case in selected if case.startswith("UnboundSceneTests.")]
    if (not all(counts) or len(set(selected)) != len(selected)
            or any(sum(name + "(" in case for case in scenes) != 1 for name in SCENES)):
        sys.exit("Incomplete standard Swift inventory")
    return [*counts, len(scenes)]


def check_results(counts, output):
    # SwiftPM reports one summary per test product, in unspecified order.
    completed = re.findall(r"^✔ Test run with (\d+) tests? in \d+ suites? passed after ", output, re.M)
    if "✘" in output or sorted(map(int, completed)) != sorted(counts):
        sys.exit("Incomplete standard Swift results")


def quiet(command):
    return subprocess.run(command, check=True, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True).stdout


def discovery(command):
    result = subprocess.run(command, capture_output=True)
    if result.returncode or not re.search(rb"(?m)^Ran 1 test in [0-9.]+s\n\nOK\n?$", result.stderr):
        sys.exit("Driver discovery failed or did not complete (details withheld)")


def main():
    inventory = quiet(["swift", "test", "-Xswiftc", "-warnings-as-errors", "list"])
    counts = expected(inventory.splitlines())
    result = subprocess.run(["scripts/test-swift", "--skip-build", "--filter", SELECT, "--skip", SLOW],
                            stdout=subprocess.PIPE, text=True)
    print(result.stdout, end="", flush=True)
    if result.returncode:
        sys.exit(result.returncode)
    check_results(counts, result.stdout)
    discovery(["python3", "Tests/Driver/contract.py", ".build/debug/unbound-driver",
               "DriverContract.test_discovery_and_locked_access"])
    print("Driver discovery and scenario replay passed.")


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        sys.exit(f"{error.cmd[0]} failed with status {error.returncode} (details withheld)")
