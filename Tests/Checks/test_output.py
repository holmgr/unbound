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

    def test_publisher_conflicts_keep_only_known_locations_categories_and_bounded_times(self):
        wait = "Publisher ScheduledPassTests.swift:30 address-in-use waiting no-port 123 us\n"
        failure = "Publisher ReaderLinkTests.swift:41 address-in-use failed port 9999999 us\n"
        early = "Publisher ReaderLinkTests.swift:41 address-in-use waiting no-path 0 us\n"
        invalid = "".join(wait.replace(old, new) for old, new in (
            ("ScheduledPassTests", "UnknownTests"), ("ScheduledPassTests", "/PRIVATE-SENTINEL/Test"),
            ("30", "12345678"), ("waiting", "PRIVATE-SENTINEL"), ("no-port", "127.0.0.1"),
            ("123 us", "123 us PRIVATE-SENTINEL"), ("123 us", "12345678 us"),
            ("123 us", "-1 us"), ("123 us", "1.5 us")))
        summary = "✘ Test run with 2 tests in 0 suites failed after 0.095 seconds with 1 issue.\n"
        result = self.simulate(invalid + wait + failure + early * 20 + summary, 17)
        self.assertEqual(result.returncode, 17)
        self.assertEqual(result.stdout, (wait + failure + early * 10 + summary).encode())

    def test_publisher_snapshot_accepts_only_complete_bounded_counts(self):
        prefix = "Publisher ScheduledPassTests.swift:30 address-in-use waiting port 315 us"
        snapshot = prefix + " listener 2 client 1 created 3 admitted 1 gets 0\n"
        overflow = prefix + " listener 99+ client 99+ created 99+ admitted 99+ gets 99+\n"
        invalid = "".join(snapshot.replace(old, new) for old, new in (
            ("listener 2", "listener 0"), ("client 1", "client 01"),
            ("created 3", "created 0"), ("admitted 1", "admitted -1"),
            ("gets 0", "gets 100"), ("gets 0", "gets 127.0.0.1"),
            ("gets 0", "gets 65000"), (" gets 0", ""), ("gets 0", "gets PRIVATE-SENTINEL"),
            ("gets 0", "gets 0 https://PRIVATE-SENTINEL")))
        summary = "✘ Test run with 2 tests in 0 suites failed after 0.095 seconds with 1 issue.\n"
        result = self.simulate(invalid + overflow + snapshot * 20 + summary, 17)
        self.assertEqual(result.returncode, 17)
        self.assertEqual(result.stdout, (overflow + snapshot * 11 + summary).encode())

    def test_compiler_and_sanitizer_keep_actionable_signals(self):
        result = self.simulate(
            "/PRIVATE-SENTINEL/UnboundCore/Local/LocalFiles.swift:15:4: error: PRIVATE-SENTINEL\n"
            "WARNING: ThreadSanitizer: data race in PRIVATE-SENTINEL\n"
            "==12==ERROR: AddressSanitizer: PRIVATE-SENTINEL\n", 1)
        self.assertEqual(result.returncode, 1)
        for signal in (b"LocalFiles.swift:15:4", b"ThreadSanitizer", b"AddressSanitizer"):
            self.assertIn(signal, result.stdout)

    def test_thread_report_keeps_only_bounded_project_frames_and_fixed_category(self):
        frame = "    #0 PRIVATE-SENTINEL /PRIVATE-SENTINEL/LocalFiles.swift:15:4 (binary+0x100)\n"
        result = self.simulate(
            frame + "WARNING: ThreadSanitizer: data race (pid=1234) PRIVATE-SENTINEL\n"
            "    #1 PRIVATE-SENTINEL /tmp/Unknown.swift:1:2\n"
            "    #2 PRIVATE-SENTINEL LocalReviewTests.swift:283\n" + frame * 20
            + "SUMMARY: ThreadSanitizer: data race PRIVATE-SENTINEL\n" + frame
            + "✔ Test run with 2 tests in 0 suites passed after 1.0 seconds.\n", 66)
        self.assertEqual(result.returncode, 66)
        self.assertIn(b"ThreadSanitizer: data race", result.stdout)
        self.assertIn(b"LocalReviewTests.swift:283", result.stdout)
        self.assertEqual(result.stdout.count(b"LocalFiles.swift:15:4"), 1)
        for marker in (b"Unknown", b"0x100", b"1234", b"binary"):
            self.assertNotIn(marker, result.stdout)

    def test_unknown_thread_categories_stay_private_and_frame_output_is_capped(self):
        result = self.simulate(
            "WARNING: ThreadSanitizer: PRIVATE-SENTINEL\n"
            + "".join(f"    #{n} PRIVATE-SENTINEL LocalFiles.swift:{n}:1\n" for n in range(1, 21))
            + "✔ Test run with 2 tests in 0 suites passed after 1.0 seconds.\n", 66)
        self.assertIn(b"ThreadSanitizer reported an issue", result.stdout)
        self.assertEqual(result.stdout.count(b"ThreadSanitizer frame:"), 12)

    def test_preserves_anonymous_results_and_counts(self):
        results = ("Corpus H05 pages 4 passages 15 warnings 7 errors manual\n"
                   "✔ Test run with 1 test in 1 suite passed after 0.012 seconds.\n")
        result = self.simulate("PRIVATE-SENTINEL\n" + results, 0)
        self.assertEqual(result.returncode, 0)
        self.assertEqual(result.stdout, results.encode())

    def test_reflow_keeps_only_the_two_fixture_widths_and_bounded_numeric_distances(self):
        accepted = ("Reflow 1x width 500 delta 0.000 pt\n"
                    "Reflow 1x width 500 refined 0.000 pt\n"
                    "Reflow 2x width 1010 delta 12.750 pt\n")
        failed = "✘ Test run with 1 test in 0 suites failed after 0.11 seconds with 1 issue.\n"
        rejected = ("Reflow 1x width 500 delta 12.750 pt PRIVATE-SENTINEL\n"
                    "Reflow PRIVATE-SENTINEL width 1010 delta 1.500 pt\n"
                    "Reflow 2x width 1010 delta PRIVATE-SENTINEL pt\n"
                    "Reflow 2x width 123 delta 1.500 pt\n"
                    "Reflow 2x width 500 PRIVATE-SENTINEL 1.500 pt\n"
                    "Reflow 3x width 500 delta 1.500 pt\n"
                    "Reflow 1x width 500 delta 123456789012.000 pt\n"
                    "Reflow 2x width 500 delta 1e4 pt\n")
        result = self.simulate(rejected + accepted + failed, 17)
        self.assertEqual(result.returncode, 17)
        self.assertEqual(result.stdout, (accepted + failed).encode())

    def test_missing_or_zero_test_counts_cannot_pass_a_filter(self):
        for output in ("warning: No matching test cases were run\n",
                       "✔ Test run with 0 tests in 0 suites passed after 0.001 seconds.\n"):
            self.assertNotEqual(self.simulate(output, 0).returncode, 0)

    def test_malformed_corpus_counts_still_fail(self):
        result = self.simulate("Corpus H05 pages 1 PRIVATE-SENTINEL\n", 0)
        self.assertNotEqual(result.returncode, 0)


if __name__ == "__main__":
    unittest.main()
