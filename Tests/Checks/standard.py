"""Standard selection must account for every required Swift test module."""
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile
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

    def test_discovery_cannot_silently_skip_and_does_not_forward_output(self):
        with tempfile.TemporaryDirectory() as work:
            fake = Path(work) / "driver.py"
            for result, status, passed in [("OK", 0, True), ("OK (skipped=1)", 0, False),
                                            ("", 0, False), ("OK", 1, False)]:
                report = f"Ran 1 test in 0.1s\n\n{result}" if result else ""
                fake.write_text(f"import sys\nprint('PRIVATE-SENTINEL')\nprint({report!r}, file=sys.stderr)\n"
                                f"sys.exit({status})\n")
                if passed:
                    self.runner["discovery"]([sys.executable, fake])
                else:
                    with self.assertRaises(SystemExit) as failure:
                        self.runner["discovery"]([sys.executable, fake])
                    self.assertNotIn("PRIVATE-SENTINEL", str(failure.exception))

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


if __name__ == "__main__":
    unittest.main()
