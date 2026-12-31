"""Run the desktop-free subset. Full corpus accounting belongs to verify core."""
from concurrent.futures import ThreadPoolExecutor, as_completed
import os
import re
import signal
import subprocess
import sys
import time

SCENES = (
    "ordinarySceneContinueReadingShowsActualRecordsAndReopensTheSelectedPassage",
    "ordinarySceneOfflineRecoveryOffersPreviousVersionBesidePublisherAction",
    "ordinarySceneLibraryReturnsToTheSameManualAfterReadingChangesItsRank",
    "ordinarySceneFindNavigatesTheWholeManualInANarrowWindow",
    "privateWindowsCoverTheCorrectWindowsSynchronouslyAndDiscardNativeState",
    "privateReaderClearsUnrememberedTextSearchAndRecentNamesOnLock",
    "privateFindErasesTheAppKitControlAndEditorOnDismissalOrLock",
    "privateFindWithholdsRetainedAccessibilityDetailsBeforeTheIdleAlarm",
    "privateLibraryClearsTheNativeSearchImmediatelyAndRejectsLateEdits",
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


stopping = False


def interrupt(signum, frame):
    # Never raise between creating a process group and obtaining its handle.
    global stopping
    stopping = True


def run(command, **streams):
    if stopping:
        sys.exit("Standard checks interrupted")
    with subprocess.Popen(command, start_new_session=True, **streams) as child:
        succeeded = False
        try:
            while not stopping:
                try:
                    out, err = child.communicate(timeout=0.1)
                    succeeded = child.returncode == 0
                    return subprocess.CompletedProcess(command, child.returncode, out, err)
                except subprocess.TimeoutExpired:
                    # A failed wrapper's descendants may still hold its pipe open.
                    if child.poll():
                        raise subprocess.CalledProcessError(child.returncode, command) from None
            sys.exit("Standard checks interrupted")
        finally:
            # Include shell pipelines and the driver's own child processes.
            if not succeeded:
                try:
                    os.killpg(child.pid, signal.SIGTERM)
                    time.sleep(0.2)
                    os.killpg(child.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass


def prepare(debug):
    global stopping
    with ThreadPoolExecutor(max_workers=3) as pool:
        products = pool.submit(build, debug)
        jobs = [products, pool.submit(controls), pool.submit(lint)]
        try:
            for job in as_completed(jobs):
                job.result()
            if stopping:
                sys.exit("Standard checks interrupted")
        except BaseException:
            stopping = True
            raise
        return products.result()


def quiet(command):
    result = run(command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
    result.check_returncode()
    return result.stdout


def driver_contracts():
    result = run(["python3", "Tests/Driver/contract.py", ".build/debug/unbound-driver", "--complete"],
                 stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    passed = re.fullmatch(rb"Driver contracts passed: ([1-9][0-9]*)\n", result.stderr)
    if result.returncode or not passed:
        sys.exit("Driver contract failed or incomplete (details withheld)")
    print(f"Driver contracts passed: {int(passed[1])}")


def controls():
    for script in ("scripts/check-markdown.py", "Tests/Checks/standard.py",
                   "Tests/Checks/test_output.py"):
        run(["python3", script]).check_returncode()


def lint():
    run(["xcrun", "swift-format", "lint", "--strict", "-r", "App", "UITests", "Sources", "Tests",
         "Package.swift"]).check_returncode()


def build(debug):
    run(debug).check_returncode()
    # Both commands can write to the same SwiftPM products. Keep them ordered.
    run(["swift", "build", "-Xswiftc", "-warnings-as-errors", "--product", "unbound-driver"],
        stdout=subprocess.DEVNULL).check_returncode()
    inventory = quiet(["swift", "test", "-Xswiftc", "-warnings-as-errors", "list"])
    return expected(inventory.splitlines())


def swift_tests(counts):
    result = run(["scripts/test-swift", "--skip-build", "--filter", SELECT, "--skip", SLOW],
                 stdout=subprocess.PIPE, text=True)
    print(result.stdout, end="", flush=True)
    if result.returncode:
        sys.exit(result.returncode)
    check_results(counts, result.stdout)


def main(debug):
    for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        signal.signal(sig, interrupt)
    counts = prepare(debug)
    swift_tests(counts)
    driver_contracts()
    if stopping:
        sys.exit("Standard checks interrupted")


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except subprocess.CalledProcessError as error:
        sys.exit(f"{error.cmd[0]} failed with status {error.returncode} (details withheld)")
