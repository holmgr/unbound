"""Verify local PR selection and reporting without contacting GitHub."""
from pathlib import Path
import runpy
import signal
import sys
import unittest
from unittest.mock import MagicMock, call, patch

ROOT = Path(__file__).resolve().parents[2]


class LocalPRChecks(unittest.TestCase):
    def setUp(self):
        module = runpy.run_path(str(ROOT / "scripts/check-pr-locally"))
        self.runner = module["main"].__globals__

    def test_revision_requires_a_ready_same_repository_pull_request(self):
        pr = {
            "state": "open",
            "mergeable": True,
            "merge_commit_sha": "merge",
            "base": {"ref": "main", "sha": "base"},
            "head": {"repo": {"full_name": "holmgr/unbound"}, "sha": "head"},
        }
        with patch.dict(self.runner, api=lambda endpoint: pr):
            self.assertEqual(self.runner["revision"](1), ("merge", "base", "head"))
            for change in (
                {"state": "closed"},
                {"mergeable": None},
                {"head": {"repo": {"full_name": "fork/unbound"}}},
                {"head": {"repo": None}},
                {"base": {"ref": "other"}},
            ):
                with self.subTest(change=change), patch.dict(pr, change):
                    with self.assertRaises(RuntimeError):
                        self.runner["revision"](1)

    def test_checkout_refuses_a_merge_with_different_parents(self):
        results = iter(["", "", "merge other-base head"])
        with patch.dict(self.runner, git=lambda *args: next(results)):
            with patch.object(self.runner["subprocess"], "check_output",
                              return_value=self.runner["EXPECTED_XCODE"]):
                with patch.dict(self.runner, run_suite=MagicMock()):
                    test = self.runner["run_suite"]
                    with self.assertRaisesRegex(RuntimeError, "changed before checkout"):
                        self.runner["verify"](1, ("merge", "base", "head"))
                    test.assert_not_called()

    def test_interrupt_stops_the_suite_before_releasing_the_checkout(self):
        suite = MagicMock()
        suite.__enter__.return_value = suite
        suite.wait.side_effect = [KeyboardInterrupt, 130]
        with patch.object(self.runner["subprocess"], "Popen", return_value=suite):
            with self.assertRaises(KeyboardInterrupt):
                self.runner["run_suite"](Path("checkout"), {})
        suite.send_signal.assert_called_once_with(signal.SIGINT)
        self.assertEqual(suite.wait.call_args_list, [call(), call(timeout=15)])

    def test_changed_merge_discards_result_before_reporting(self):
        revisions = iter([("merge", "base", "head"), ("new", "base", "new-head")])
        with patch.object(sys, "argv", ["check-pr-locally", "1", "--app-id", "1", "--app-key", "key"]):
            with patch.dict(self.runner, revision=lambda number: next(revisions),
                            verify=lambda number, expected: 0):
                with patch.dict(self.runner, report=None), self.assertRaisesRegex(RuntimeError, "discarded"):
                    self.runner["main"]()

    def test_report_is_scoped_and_posts_the_actual_test_result(self):
        for result, conclusion in [(0, "success"), (1, "failure")]:
            with self.subTest(conclusion=conclusion):
                calls = []
                replies = [{"id": 7}, {"token": "test-token"}, {"id": 8}]

                def api(endpoint, token=None, body=None):
                    calls.append((endpoint, token, body))
                    return replies.pop(0)

                with patch.dict(self.runner, api=api):
                    with patch.object(self.runner["subprocess"], "check_output", return_value=b"signature"):
                        self.runner["report"](1, "merge", "head", result, 4, Path("key"))

                self.assertEqual(calls[1][0], "app/installations/7/access_tokens")
                self.assertEqual(calls[1][2], {
                    "repositories": ["unbound"], "permissions": {"checks": "write"},
                })
                endpoint, token, check = calls[2]
                self.assertEqual((endpoint, token), ("repos/holmgr/unbound/check-runs", "test-token"))
                self.assertEqual(check["name"], "Standard suite (local pilot)")
                self.assertEqual(check["head_sha"], "head")
                self.assertEqual(check["external_id"], "merge")
                self.assertIn("merge", check["output"]["summary"])
                self.assertEqual(check["conclusion"], conclusion)


if __name__ == "__main__":
    unittest.main()
