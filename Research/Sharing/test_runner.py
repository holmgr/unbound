"""Run with python3 Research/Sharing/test_runner.py. No compiler or host required."""
import contextlib
import io
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import run


class ReplayTests(unittest.TestCase):
    def test_coordinated_replay(self):
        cases = list(run.coordinated(2))
        self.assertEqual(len(cases), 8)
        self.assertEqual(cases[:4], cases[4:])
        self.assertEqual({(name, tuple(stage)) for name, stage, _ in cases}, {
            (name, stage) for name in ("in-place", "fallback") for stage in ((), ("publication",))
        })

    def test_failures_are_redacted_and_do_not_stop_the_batch(self):
        output = io.StringIO()
        marker = b"sentinel"
        results = [subprocess.CompletedProcess([], 0, b"", b"")]
        for status in (10, 11, 12, 13, -6, 99):
            results.append(subprocess.CompletedProcess([], status, marker, marker))
        results.append(subprocess.TimeoutExpired(marker, 10, output=marker))
        results.append(subprocess.CompletedProcess([], 0, marker, b""))
        valid = b"items=1 attachments=1 pdf inPlace same identical 8192 1 callback=success 1234\n"
        results.append(subprocess.CompletedProcess([], 0, valid, b""))
        cases = list(run.coordinated(2))
        with tempfile.TemporaryDirectory() as work, patch.object(subprocess, "run", side_effect=results), \
                contextlib.redirect_stdout(output), contextlib.redirect_stderr(output), \
                self.assertRaises(SystemExit) as failure:
            run.check(Path(work), cases + [cases[0]])
        self.assertEqual(failure.exception.code, 1)
        lines = output.getvalue().splitlines()
        self.assertEqual([line.split()[-1] for line in lines[:-1]], [
            "start-timeout", "reply-timeout", "callback-timeout", "source-integrity",
            "signal", "process", "deadline", "result",
        ])
        self.assertIn("fallback-publication", lines[-2])
        self.assertTrue(lines[-1].startswith("PASS in-place "))
        self.assertNotIn("sentinel", output.getvalue())


if __name__ == "__main__":
    unittest.main()
