"""Exercise the standard runner without starting real builds or reader fixtures."""
import contextlib
import io
import os
from pathlib import Path
import runpy
import shutil
import subprocess
import sys
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[2]


class StandardChecks(unittest.TestCase):
    def setUp(self):
        self.runner = runpy.run_path(str(ROOT / "scripts/standard.py"))
        self.inventory = ["UnboundCoreTests.newCase()", "UnboundRenderingTests.newCase()",
                          "UnboundRenderingTests.fileDropTimesOutAfterFifteenSecondsAndCancelsTheProvider()"]
        self.inventory += [f"UnboundSceneTests.Group/{name}()" for name in self.runner["SCENES"]]

    def test_inventory_includes_new_cases_and_excludes_slow_or_unrelated_tests(self):
        inventory = self.inventory + ["UnboundSceneTests.other()", "RenderComparisonTests.other()"]
        self.assertEqual(self.runner["expected"](inventory), [1, 1, len(self.runner["SCENES"])])
        for index in (0, 1, -1):
            partial = self.inventory.copy()
            partial.pop(index)
            with self.assertRaises(SystemExit):
                self.runner["expected"](partial)

    def test_lock_checks_are_selected_and_must_all_be_present(self):
        for name in (
            "privateWindowsCoverTheCorrectWindowsSynchronouslyAndDiscardNativeState",
            "privateReaderClearsUnrememberedTextSearchAndRecentNamesOnLock",
            "privateFindErasesTheAppKitControlAndEditorOnDismissalOrLock",
            "privateFindWithholdsRetainedAccessibilityDetailsBeforeTheIdleAlarm",
            "privateLibraryClearsTheNativeSearchImmediatelyAndRejectsLateEdits",
        ):
            with self.subTest(name=name):
                case = f"UnboundSceneTests.Group/{name}()"
                self.assertRegex(case, self.runner["SELECT"])
                with self.assertRaises(SystemExit):
                    self.runner["expected"]([item for item in self.inventory if item != case])

    def test_complete_contract_rejects_empty_skipped_and_failed_runs(self):
        # Exercise the actual runner with an isolated module containing synthetic contracts.
        from types import SimpleNamespace
        from unittest.mock import patch
        with patch.object(sys, "argv", ["contract.py", "unused"]):
            complete = runpy.run_path(str(ROOT / "Tests/Driver/contract.py"))["complete"]

        class Pair(unittest.TestCase):
            def test_discovery_and_locked_access(self):
                pass

            def test_restart(self):
                print("PRIVATE-SENTINEL")
                print("PRIVATE-SENTINEL", file=sys.stderr)

        class Skipped(Pair):
            def test_restart(self):
                self.skipTest("PRIVATE-SENTINEL")

        class Failed(Pair):
            def test_restart(self):
                super().test_restart()
                self.fail("PRIVATE-SENTINEL")

        class NoDiscovery(unittest.TestCase):
            def test_restart(self):
                pass

        class DiscoveryOnly(unittest.TestCase):
            def test_discovery_and_locked_access(self):
                pass

        output = io.StringIO()
        with contextlib.redirect_stdout(output), contextlib.redirect_stderr(output):
            required = {"test_discovery_and_locked_access", "test_restart"}
            module = SimpleNamespace(DriverContract=Pair, Additional=NoDiscovery)
            self.assertEqual(complete(module, required), 3)
            for suite in (unittest.TestCase, NoDiscovery, DiscoveryOnly, Skipped, Failed):
                with self.subTest(suite=suite):
                    with self.assertRaises(SystemExit) as failure:
                        complete(SimpleNamespace(DriverContract=suite), required)
                    self.assertNotIn("PRIVATE-SENTINEL", str(failure.exception))
        self.assertNotIn("PRIVATE-SENTINEL", output.getvalue())

    def test_incomplete_or_failed_modules_and_interruption_fail_closed(self):
        check = self.runner["check_results"]
        one = "✔ Test run with 1 test in 0 suites passed after 0.1 seconds.\n"
        two = "✔ Test run with 2 tests in 0 suites passed after 0.1 seconds.\n"
        check([1, 2], two + one)
        for report in ("", one, one + one, one + two + one, one + two.replace("passed", "failed")):
            with self.assertRaises(SystemExit):
                check([1, 2], report)
        with self.assertRaises(subprocess.CalledProcessError):
            self.runner["quiet"](["/bin/sh", "-c", "kill -TERM $$"])


class StandardSchedule(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = root = Path(work.name)
        (root / "scripts").mkdir()
        (root / "Tests/Checks").mkdir(parents=True)
        (root / "Tests/Driver").mkdir()
        for name in (".xcode-version", "scripts/test", "scripts/verify", "scripts/standard.py"):
            shutil.copy(ROOT / name, root / name)
        self.env = dict(os.environ, PATH=work.name + ":" + os.environ["PATH"])
        for name in ("scripts/check-markdown.py", "Tests/Checks/standard.py",
                     "Tests/Checks/test_output.py"):
            (root / name).write_text("from pathlib import Path\nPath(Path(__file__).name + '.done').touch()\n")
        (root / "Tests/Driver/contract.py").write_text("""
import sys
from pathlib import Path
assert Path('testing').exists()
assert sys.argv[1:] == ['.build/debug/unbound-driver', '--complete']
Path('replay').touch()
print('PRIVATE-SENTINEL')
print('Driver contracts passed: 2', file=sys.stderr)
""")
        scenes = runpy.run_path(str(ROOT / "scripts/standard.py"))["SCENES"]
        inventory = "\n".join(f"UnboundSceneTests.Group/{name}()" for name in scenes)
        self.stub("xcodebuild", """
if [ "$1" = -version ]; then echo "Xcode $(cat .xcode-version)"; echo 'Build version 27C47'; exit; fi
touch debug
await_file lint
touch compiled
""")
        self.stub("xcrun", """
touch lint
await_file debug
touch lint-done
""")
        self.stub("swift", f"""
if [ "$1" = build ]; then
    test -f compiled
    touch built
    exit
fi
test "$1" = test && test "$4" = list || exit 3
test -f built
touch listed
cat <<'EOF'
UnboundCoreTests.newCase()
UnboundRenderingTests.newCase()
{inventory}
EOF
""")
        self.stub("scripts/test-swift", f"""
for marker in listed compiled lint-done check-markdown.py.done standard.py.done test_output.py.done
do test -f "$marker"; done
touch testing
for n in 1 1 {len(scenes)}; do echo "✔ Test run with $n tests in 0 suites passed after 0.1 seconds."; done
""")

    def stub(self, name, body):
        script = self.root / name
        script.write_text("""#!/bin/bash
set -e
await_file() {
    for i in {1..200}; do
        if [ -f "$1" ]; then return; fi
        sleep 0.025
    done
    exit 4
}
""" + body)
        script.chmod(0o700)

    def run_suite(self):
        result = subprocess.run(["scripts/test"], cwd=self.root, env=self.env, capture_output=True, timeout=15)
        self.assertNotIn(b"PRIVATE-SENTINEL", result.stdout + result.stderr)
        return result

    def test_overlap_with_ordered_build_and_verified_output(self):
        result = self.run_suite()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue((self.root / "testing").exists())
        self.assertTrue((self.root / "replay").exists())

    def test_failed_preparation_blocks_both_suites(self):
        (self.root / "Tests/Checks/test_output.py").write_text("raise SystemExit(17)\n")
        self.assertNotEqual(self.run_suite().returncode, 0)
        for name in ("testing", "replay"):
            self.assertFalse((self.root / name).exists())

    def assert_child_stopped(self):
        pid = int((self.root / "child").read_text())
        deadline = time.monotonic() + 2
        while time.monotonic() < deadline:
            try:
                os.kill(pid, 0)
            except ProcessLookupError:
                return
            time.sleep(0.02)
        self.fail("Synthetic worker survived the standard runner")

    def test_driver_without_positive_completion_fails_the_suite(self):
        for report in ("", "Driver contracts passed: 0", "Ran 1 test in 0.1s", "OK (skipped=1)"):
            with self.subTest(report=report):
                (self.root / "Tests/Driver/contract.py").write_text(
                    f"import sys\nprint('PRIVATE-SENTINEL')\nprint({report!r}, file=sys.stderr)\n")
                self.assertNotEqual(self.run_suite().returncode, 0)

    def test_driver_failure_fails_the_suite(self):
        with (self.root / "Tests/Driver/contract.py").open("a") as script:
            script.write("sys.exit(17)\n")
        self.assertNotEqual(self.run_suite().returncode, 0)
        self.assertTrue((self.root / "replay").exists())

    def test_lint_failure_stops_debug_build_before_swift_tests(self):
        self.stub("xcrun", "await_file debug\nexit 17\n")
        self.stub("xcodebuild", """
if [ "$1" = -version ]; then echo "Xcode $(cat .xcode-version)"; echo 'Build version 27C47'; exit; fi
sleep 30 &
echo $! > child
touch debug
wait
""")
        self.assertNotEqual(self.run_suite().returncode, 0)
        self.assertFalse((self.root / "testing").exists())
        self.assert_child_stopped()

    def test_failed_wrapper_cannot_leave_a_writer_holding_its_pipe(self):
        self.stub("scripts/test-swift", """
(sleep 3; touch escaped) &
echo $! > child
touch testing
exit 17
""")
        self.assertNotEqual(self.run_suite().returncode, 0)
        self.assertFalse((self.root / "replay").exists())
        self.assertFalse((self.root / "escaped").exists())
        self.assert_child_stopped()

    def test_interrupt_stops_owned_process_group(self):
        self.stub("xcrun", """
touch lint
sleep 30 &
echo $! > child
wait
""")
        with subprocess.Popen(["scripts/test"], cwd=self.root, env=self.env, stdout=subprocess.DEVNULL,
                              stderr=subprocess.DEVNULL) as runner:
            try:
                child = self.root / "child"
                deadline = time.monotonic() + 10
                while not (child.exists() and child.read_text().strip()):
                    self.assertLess(time.monotonic(), deadline)
                    time.sleep(0.02)
                runner.terminate()
                self.assertNotEqual(runner.wait(timeout=5), 0)
                self.assert_child_stopped()
            finally:
                if runner.poll() is None:
                    runner.kill()


if __name__ == "__main__":
    unittest.main()
