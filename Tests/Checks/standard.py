"""Standard selection must account for every required Swift test module."""
from pathlib import Path
import runpy
import subprocess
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
