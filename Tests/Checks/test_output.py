"""Exercise the actual test wrapper with synthetic failure output and status."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


class DiagnosticChecks(unittest.TestCase):
    def simulate(self, content, status):
        with tempfile.TemporaryDirectory() as work:
            swift = Path(work, "swift")
            swift.write_text('#!/bin/bash\n'
                             '[[ "$*" == "test --filter example" ]] || exit 78\n'
                             'printf "%s" "$DIAGNOSTIC"\n'
                             'echo "$PRIVATE_MARKER" >&2\n'
                             'exit "$STATUS"\n')
            swift.chmod(0o700)
            result = subprocess.run(
                ["scripts/test-swift", "--filter", "example"], cwd=ROOT,
                env={**os.environ, "PATH": work + os.pathsep + os.environ["PATH"],
                     "DIAGNOSTIC": content, "PRIVATE_MARKER": "PRIVATE-SENTINEL", "STATUS": str(status)},
                capture_output=True, timeout=5)
        self.assertNotIn(b"PRIVATE-SENTINEL", result.stdout + result.stderr)
        return result

    def test_failed_expectation_keeps_location_and_exit_status_only(self):
        result = self.simulate(
            "✘ Test canRead(PRIVATE-SENTINEL) recorded an issue at LocalReviewTests.swift:180:21: "
            "Expectation failed: PRIVATE-SENTINEL\n↳ reading → PRIVATE-SENTINEL\n"
            "✔ Test run with 3 tests in 0 suites passed after 1.0 seconds. PRIVATE-SENTINEL\n"
            "✘ Test run with 2 tests in 0 suites failed after 0.095 seconds with 12 issues.\n", 17)
        self.assertEqual(result.returncode, 17)
        self.assertIn(b"LocalReviewTests.swift:180:21", result.stdout)
        self.assertIn(b"failed after 0.095 seconds with 12 issues", result.stdout)

    def test_compiler_and_sanitizer_keep_actionable_signals(self):
        result = self.simulate(
            "/PRIVATE-SENTINEL/UnboundCore/Local/LocalFiles.swift:15:4: error: PRIVATE-SENTINEL\n"
            "WARNING: ThreadSanitizer: data race in PRIVATE-SENTINEL\n"
            "==12==ERROR: AddressSanitizer: PRIVATE-SENTINEL\n", 1)
        self.assertEqual(result.returncode, 1)
        for signal in (b"LocalFiles.swift:15:4", b"ThreadSanitizer", b"AddressSanitizer"):
            self.assertIn(signal, result.stdout)

    def test_preserves_anonymous_results_and_counts(self):
        results = ("Corpus H05 pages 4 passages 15 warnings 7 errors manual\n"
                   "✔ Test run with 1 test in 1 suite passed after 0.012 seconds.\n")
        result = self.simulate("PRIVATE-SENTINEL\n" + results, 0)
        self.assertEqual(result.returncode, 0)
        self.assertEqual(result.stdout, results.encode())

    def test_missing_or_zero_test_counts_cannot_pass_a_filter(self):
        for output in ("warning: No matching test cases were run\n",
                       "✔ Test run with 0 tests in 0 suites passed after 0.001 seconds.\n"):
            self.assertNotEqual(self.simulate(output, 0).returncode, 0)

    def test_malformed_corpus_counts_still_fail(self):
        result = self.simulate("Corpus H05 pages 1 PRIVATE-SENTINEL\n", 0)
        self.assertNotEqual(result.returncode, 0)


if __name__ == "__main__":
    unittest.main()
