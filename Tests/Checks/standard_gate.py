"""Exercise the required gate without GitHub API calls or real waits."""
import json
import os
from pathlib import Path
import runpy
import subprocess
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
GATE = runpy.run_path(str(ROOT / "scripts/standard-gate.py"))


def local_check(**overrides):
    return {
        "name": GATE["LOCAL_CHECK"],
        "id": 1,
        "app": {"id": GATE["LOCAL_APP"]},
        "head_sha": "head",
        "external_id": "merge",
        "status": "completed",
        "conclusion": "success",
        **overrides,
    }


def hosted_job(**overrides):
    return {
        "name": GATE["HOSTED_JOB"],
        "run_attempt": 1,
        "status": "completed",
        "conclusion": "success",
        **overrides,
    }


class StandardGateChecks(unittest.TestCase):
    def run_gate(self, checks=(), hosted=(), allow_local=True):
        now = 0

        def read(endpoint, collection):
            if collection == "check_runs":
                self.assertTrue(allow_local)
                return checks
            self.assertFalse(allow_local)
            return hosted

        def advance(seconds):
            nonlocal now
            now += seconds

        return GATE["wait_for_result"](
            read, "checks" if allow_local else None, "jobs", "head", "merge", lambda: now, advance
        )

    def test_event_routes_only_unbound_main_prs_to_the_local_app(self):
        for repo, base, expected in (
            ("holmgr/unbound", "main", "check_runs"),
            ("fork/unbound", "main", "jobs"),
            ("holmgr/unbound", "topic", "jobs"),
        ):
            pull = {"number": 42, "base": {"ref": base},
                    "head": {"repo": {"full_name": repo}, "sha": "head"}}
            with self.subTest(repo=repo, base=base), tempfile.TemporaryDirectory() as root:
                event = Path(root) / "event.json"
                event.write_text(json.dumps({"pull_request": pull}))
                env = {"GITHUB_EVENT_PATH": str(event), "GITHUB_REPOSITORY": "holmgr/unbound",
                       "GITHUB_SHA": "merge", "GITHUB_RUN_ID": "7"}

                def read(endpoint, collection):
                    self.assertEqual(collection, expected)
                    return [local_check()] if collection == "check_runs" else [hosted_job()]

                with patch.dict(os.environ, env), patch.dict(GATE["main"].__globals__, entries=read):
                    with patch("builtins.print"):
                        self.assertEqual(GATE["main"](), 0)

    def test_transient_api_failure_is_retried(self):
        failure = subprocess.CalledProcessError(1, ["gh"])
        with patch.object(subprocess, "check_output", side_effect=[failure, b'[{"jobs": [{}]}]']) as call:
            with patch.object(GATE["time"], "sleep"):
                self.assertEqual(GATE["entries"]("jobs", "jobs"), [{}])
        self.assertEqual(call.call_count, 2)

    def test_exact_local_pass_can_finish_without_hosted_job(self):
        def read(endpoint, collection):
            self.assertEqual(collection, "check_runs")
            return [local_check()]

        self.assertEqual(GATE["wait_for_result"](
            read, "checks", "jobs", "head", "merge", lambda: 0, self.fail
        ), (True, "Unbound Local CI"))

    def test_untrusted_or_stale_pass_does_not_count(self):
        for changed in (
            {"app": {"id": 42}}, {"app": None}, {"head_sha": "old-head"},
            {"external_id": "old-merge"}, {"name": "unrelated"},
            {"status": "in_progress"},
        ):
            with self.subTest(changed=changed):
                self.assertFalse(self.run_gate([local_check(**changed)])[0])

    def test_latest_valid_failure_blocks_an_older_local_pass(self):
        checks = [local_check(), local_check(id=2, conclusion="failure")]
        self.assertEqual(self.run_gate(checks), (False, "Unbound Local CI"))

    def test_hosted_pass_cannot_replace_a_missing_local_report(self):
        self.assertFalse(self.run_gate(hosted=[hosted_job()])[0])

    def test_gate_waits_for_local_success(self):
        answers = iter([[], [local_check()]])
        now = 0

        def read(endpoint, collection):
            if collection == "check_runs":
                return next(answers)
            self.fail("same-repository gate queried hosted jobs")

        def advance(seconds):
            nonlocal now
            now += seconds

        self.assertEqual(GATE["wait_for_result"](
            read, "checks", "jobs", "head", "merge", lambda: now, advance
        ), (True, "Unbound Local CI"))
        self.assertEqual(now, GATE["INTERVAL"])

    def test_partial_rerun_uses_the_latest_hosted_job_of_the_same_run(self):
        older_pass = hosted_job()
        newer_pending = hosted_job(run_attempt=2, status="in_progress", conclusion=None)
        self.assertTrue(self.run_gate(hosted=[older_pass], allow_local=False)[0])
        self.assertFalse(self.run_gate(hosted=[older_pass, newer_pending], allow_local=False)[0])

    def test_forks_can_only_use_hosted_results(self):
        checks = [local_check()]
        self.assertEqual(self.run_gate(checks, [hosted_job()], False), (True, GATE["HOSTED_JOB"]))
        self.assertEqual(self.run_gate(checks, [hosted_job(conclusion="cancelled")], False), (False, GATE["HOSTED_JOB"]))


if __name__ == "__main__":
    unittest.main()
