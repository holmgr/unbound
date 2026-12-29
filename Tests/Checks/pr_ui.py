"""Model PR label events and candidate changes without contacting GitHub."""
from pathlib import Path
import json
import os
import sys
import tempfile
from unittest.mock import patch
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "scripts"))
import pr_ui


def pull(*labels, sha="candidate"):
    return {"merge_commit_sha": sha, "labels": [{"name": name} for name in labels]}


class PolicyChecks(unittest.TestCase):
    def test_selects_current_union_on_open_reopen_change_commit_and_removal(self):
        for action in ("opened", "reopened", "synchronize"):
            self.assertTrue(pr_ui.relevant(action, ""))
        self.assertTrue(pr_ui.relevant("labeled", "ui: all"))
        self.assertTrue(pr_ui.relevant("unlabeled", "ui: all"))
        self.assertFalse(pr_ui.relevant("labeled", "bug"))
        self.assertFalse(pr_ui.relevant("unlabeled", "ui: reader,all"))
        self.assertEqual(pr_ui.selection(pull("bug")), "")
        self.assertEqual(pr_ui.selection(pull("ui: library", "ui: links", "bug")), "library,links")
        self.assertEqual(pr_ui.selection(pull("ui: library", "ui: all")), "all")
        self.assertEqual(pr_ui.selection(pull("ui: library")), "library")

    def test_policy_replays_the_event_and_checks_the_native_outcome(self):
        with tempfile.TemporaryDirectory() as work:
            event, output = Path(work, "event"), Path(work, "output")
            pull_request = dict(pull("ui: library", "ui: links"), head={"sha": "head"})
            payload = dict(number=42, pull_request=pull_request, action="synchronize")
            event.write_text(json.dumps(payload))
            with patch.dict(os.environ, GITHUB_SHA="candidate", GITHUB_EVENT_PATH=str(event),
                            GITHUB_OUTPUT=str(output), PLAN_RESULT="success", NATIVE_RESULT="skipped",
                            PLANNED_GROUPS="library,links"):
                with patch.object(sys, "argv", ["pr_ui.py", "plan"]), patch.object(pr_ui, "api") as api:
                    for current in (pull(), pull("ui: library"), dict(pull_request, merge_commit_sha="new")):
                        api.return_value = current
                        with self.assertRaises(SystemExit):
                            pr_ui.main()
                        self.assertFalse(output.exists())
                    api.return_value = pull_request
                    pr_ui.main()
                self.assertEqual(output.read_text(), "groups=library,links\nrequested=true\n")
                with patch.object(sys, "argv", ["pr_ui.py", "check"]), patch.object(pr_ui, "api") as api:
                    api.return_value = pull_request
                    with self.assertRaises(SystemExit):
                        pr_ui.main()
                    os.environ["NATIVE_RESULT"] = "success"
                    pr_ui.main()
                    os.environ["NATIVE_RESULT"] = "skipped"
                    payload.update(action="labeled", label={"name": "bug"})
                    event.write_text(json.dumps(payload))
                    runs = {"workflow_runs": [{"id": 8, "display_title": "UI 42 candidate synchronize"}]}
                    success = {"status": "completed", "conclusion": "success"}
                    jobs = {"jobs": [{"name": "Native library,links", "conclusion": "success"}]}
                    api.side_effect = [runs, success, jobs, pull_request]
                    pr_ui.main()
                    api.side_effect = [runs, dict(success, conclusion="cancelled"), pull_request]
                    with self.assertRaises(SystemExit):
                        pr_ui.main()

    def test_only_current_success_is_accepted(self):
        for result in ("cancelled", "failure", "skipped", "pending", ""):
            with self.assertRaises(SystemExit):
                pr_ui.require_current("candidate", "reader", result, pull("ui: reader"))
        for current in (pull("ui: links"), pull("ui: reader", sha="new"), pull(), pull(sha=None)):
            with self.assertRaises(SystemExit):
                pr_ui.require_current("candidate", "reader", "success", current)
        pr_ui.require_current("candidate", "reader", "success", pull("ui: reader", "bug"))
        pr_ui.require_current("candidate", "", "skipped", pull())

    def test_unrelated_label_cannot_replace_the_latest_request_with_old_success(self):
        def run(number, action, sha="candidate"):
            return {"id": number, "display_title": f"UI 42 {sha} {action}"}
        runs = [run(15, "labeled bug"), run(14, "unlabeled ui: all"), run(13, "opened")]
        self.assertEqual(pr_ui.latest_request(runs, 42, "candidate"), 14)
        with self.assertRaises(SystemExit):
            pr_ui.latest_request(runs, 42, "old")
        with self.assertRaises(SystemExit):
            pr_ui.latest_request(runs, 41, "candidate")
        self.assertFalse(pr_ui.passed([{"name": "Native reader", "conclusion": "success"}], "links"))
        for result in ("skipped", "failure", "cancelled", None, "success"):
            job = {"name": "Native links", "conclusion": result}
            self.assertEqual(pr_ui.passed([job], "links"), result == "success")
            self.assertFalse(pr_ui.passed([job, job], "links"))


if __name__ == "__main__":
    unittest.main()
