"""Public driver contract. Use only disposable profiles and synthetic input."""
import concurrent.futures
import contextlib
import functools
import json
import os
from pathlib import Path
import re
import shlex
import subprocess
import sys
import tempfile
import unittest

DRIVER = Path(sys.argv.pop(1)).absolute()


@functools.lru_cache(maxsize=1)
def darwin_temp_directory():
    return Path(subprocess.check_output(
        ["/usr/bin/getconf", "DARWIN_USER_TEMP_DIR"], text=True, timeout=15,
    ).rstrip("\n"))


def check_profile_removed(root, observation):
    # Foundation can ignore TMPDIR. Match the actual parent without listing it or reporting paths.
    parent, _, name = observation.rpartition(b":")
    if not re.fullmatch(rb"unbound-[0-9A-F]{8}-(?:[0-9A-F]{4}-){3}[0-9A-F]{12}", name):
        raise AssertionError("missing or invalid scenario profile observation")
    for directory in (Path(root), darwin_temp_directory()):
        try:
            info = directory.stat()
            if parent != f"{info.st_dev}:{info.st_ino}".encode():
                continue
            try:
                (directory / name.decode("ascii")).lstat()
            except FileNotFoundError:
                return
        except OSError:
            raise AssertionError("could not check scenario profile") from None
        raise AssertionError("scenario profile left behind")
    raise AssertionError("unknown scenario profile parent")


def invoke(*args, raw=b"", status=0):
    with tempfile.TemporaryDirectory() as root:
        reader, writer = os.pipe()
        with os.fdopen(reader, "rb", buffering=0) as pipe, os.fdopen(writer, "wb"):
            os.set_blocking(reader, False)
            run = subprocess.run(
                [DRIVER, *args, "--json"], input=raw, pass_fds=(writer,),
                env={**os.environ, "TMPDIR": root, "UNBOUND_DRIVER_PROFILE_FD": str(writer)},
                capture_output=True, timeout=15, check=False,
            )
            observation = pipe.read(128) or b""
        if args[:1] == ("run",) and status in (0, 1):
            check_profile_removed(root, observation)
        elif observation:
            raise AssertionError("unexpected scenario profile")
        assert not list(Path(root).glob("unbound-*")), "scenario profile left behind"
    assert b"secret.invalid" not in run.stdout + run.stderr
    assert b"DO-NOT-LOG" not in run.stdout + run.stderr
    assert run.returncode == status, (run.returncode, run.stdout, run.stderr)
    report = json.loads(run.stdout)
    assert report["version"] == 1
    return report


def custom(steps, version=1, status=0, **extra):
    scenario = {"version": version, "steps": steps, **extra}
    return invoke("run", "-", raw=json.dumps(scenario).encode(), status=status)


class DriverContract(unittest.TestCase):
    def test_discovery_and_locked_access(self):
        listing = invoke("list")
        fixtures = Path(__file__).resolve().parents[2] / "Sources/UnboundDriver/Scenarios"
        self.assertCountEqual(listing["scenarios"], [path.stem for path in fixtures.glob("*.json")])
        self.assertIn("private-lock", listing["scenarios"])
        self.assertIn("read", listing["commands"])
        schema = invoke("schema")["schema"]
        self.assertEqual(schema["properties"]["version"]["const"], 1)
        for scenario in listing["scenarios"]:
            result = invoke("run", scenario)
            self.assertEqual(result["outcome"], "passed")
            self.assertTrue(result["trace"])
            if scenario == "private-lock":
                self.assertIn("locked", [event.get("error") for event in result["trace"]])

    def test_private_idle_replay_uses_the_same_window_deadline(self):
        names = invoke("list")["commands"]
        for name in ["advance", "activity", "deactivate", "activate"]:
            self.assertIn(name, names)
        steps = [
            {"command": "unlock"},
            {"command": "openManual"},
            {"command": "advance", "milliseconds": 299999},
            {"command": "activity"},
            {"command": "advance", "milliseconds": 299999},
            {"command": "read"},
            {"wait": "locked", "timeoutMS": 1},
            {"command": "activity", "expect": {"error": "locked"}},
            {"command": "inspect", "expect": {"error": "locked"}},
            {"command": "unlock"},
            {"command": "read", "expect": {"error": "empty"}},
            {"command": "deactivate"},
            {"command": "unlock", "expect": {"error": "cancelled"}},
            {"command": "activate"},
            {"command": "unlock"},
        ]
        result = custom(steps, scope="protected")
        self.assertEqual(result["elapsedMS"], 599999)
        self.assertEqual(result["state"], "empty")
        self.assertEqual(result["trace"][6], {"wait": "locked", "state": "locked"})
        self.assertEqual(result, custom(steps, scope="protected"))
        self.assertNotIn("tides", json.dumps(result).lower())
        failed = custom(steps[:2] + [
            {"command": "advance", "milliseconds": 300000},
            {"command": "copy"},
        ], scope="protected", status=1)
        self.assertEqual(failed["trace"][-1]["error"], "locked")
        self.assertIn("300000", failed["replay"])
        self.assertEqual(custom([{"command": "openManual"}, {"command": "deactivate"},
                                 {"command": "advance", "milliseconds": 86400000}])["state"], "ready")
        for value in (0, -1, 86400001, True, None, "1000", 1.5):
            self.assertEqual(custom([{"command": "advance", "milliseconds": value}],
                                    status=2)["error"], "invalidInput")
        for row in ({"command": "advance"}, {"command": "read", "milliseconds": 1}):
            self.assertEqual(custom([row], status=2)["error"], "invalidInput")

    def test_replay_and_event_timeout(self):
        result = custom([{"wait": "empty", "timeoutMS": 5}])
        self.assertEqual(result["outcome"], "passed")
        steps = [{"command": "read", "expect": {"error": "empty"}},
                 {"wait": "locked", "timeoutMS": 12}]
        failed = custom(steps, status=1)
        self.assertEqual((failed["error"], failed["step"]), ("timeout", 2))
        self.assertEqual(failed["elapsedMS"], 12)
        self.assertEqual(failed, custom(steps, status=1))
        self.assertIn("swift run unbound-driver run -", failed["replay"])
        tokens = shlex.split(failed["replay"])
        self.assertEqual(tokens[:2], ["printf", "%s"])
        self.assertEqual(tokens[3:7], ["|", "swift", "run", "unbound-driver"])
        self.assertEqual(tokens[-1], "--json")
        self.assertEqual(tokens[-3:-1], ["--seed", "1"])
        self.assertEqual(invoke(*tokens[7:-1], raw=tokens[2].encode(), status=1), failed)
        mismatch = custom([{"command": "read"}], status=1)
        self.assertEqual(mismatch["error"], "assertion")
        self.assertEqual(mismatch["trace"][0]["error"], "empty")

    def test_rejects_bad_inputs_without_echoing_details(self):
        self.assertEqual(invoke(status=2)["error"], "invalidInput")
        for raw in [b"DO-NOT-LOG", b"", b"[1]", b" " * 65537]:
            error = invoke("run", "-", raw=raw, status=2)
            self.assertEqual(error["error"], "invalidInput")
        self.assertEqual(custom([], version=99, status=2)["error"], "unsupportedVersion")
        self.assertEqual(custom([{"command": "https://secret.invalid"}], status=2)["error"],
                         "unknownCommand")
        for steps in [[], [{"command": "close", "path": "DO-NOT-LOG"}],
                      [{"wait": "empty"}], [{"wait": "locked", "timeoutMS": 9999999}],
                      [{"wait": "locked", "command": "read", "timeoutMS": 1}],
                      [{"command": "read", "expect": {"unexpected": True}}]]:
            self.assertEqual(custom(steps, status=2)["error"], "invalidInput")
        self.assertEqual(invoke("run", "DO-NOT-LOG", status=2)["error"], "unknownScenario")
        self.assertEqual(invoke("run", "/etc/passwd", status=2)["error"], "unknownScenario")
        self.assertEqual(invoke("run", "-", "--seed", "-1", status=2)["error"], "invalidInput")

    def test_private_grants_expire(self):
        result = custom([
            {"command": "cancelUnlock", "expect": {"error": "cancelled"}},
            {"command": "inspect", "expect": {"error": "locked"}},
            {"command": "unlock"},
            {"wait": "empty", "timeoutMS": 1},
            {"command": "lock"},
            {"command": "copy", "expect": {"error": "locked"}},
        ], scope="protected")
        self.assertEqual(result["state"], "locked")

    def test_reader_from_real_pdf_and_invalid_replacement(self):
        self.assertIn("reader-smoke", invoke("list")["scenarios"])
        result = custom([
            {"command": "openManual"},
            {"wait": "ready", "timeoutMS": 1},
            {"command": "openInvalid", "expect": {"error": "invalidPDF"}},
            {"command": "read"}
        ])
        self.assertEqual(result["state"], "ready")
        locked = custom([{"command": "openManual", "expect": {"error": "locked"}}],
                        scope="protected")
        self.assertEqual(locked["state"], "locked")

    def test_chapter_navigation_is_local_to_the_opening_and_never_traces_titles(self):
        result = custom([
            {"command": "visitChapter", "expect": {"error": "locked"}},
            {"command": "unlock"},
            {"command": "visitChapter", "expect": {"error": "empty"}},
            {"command": "openManual"},
            {"command": "findPassage", "expect": {"atPassage": True}},
            {"command": "original"},
            {"command": "visitChapter", "expect": {"mode": "original", "atPassage": False}},
            {"command": "lock"},
            {"command": "visitChapter", "expect": {"error": "locked"}},
        ], scope="protected")
        self.assertNotIn("A second observation", json.dumps(result))
        self.assertEqual(result["state"], "locked")

    def test_search_reports_only_the_match_state_and_obeys_lock(self):
        result = custom([
            {"command": "unlock"},
            {"command": "openManual"},
            {"command": "findAbsent", "expect": {"atPassage": False}},
            {"command": "findPassage", "expect": {"atPassage": True}},
            {"command": "lock"},
            {"command": "findPassage", "expect": {"error": "locked"}},
            {"command": "findAbsent", "expect": {"error": "locked"}},
        ], scope="protected")
        self.assertEqual(result["state"], "locked")
        self.assertNotIn("Compare the two readings", json.dumps(result))
        rejected = custom([{"command": "findPassage", "query": "DO-NOT-LOG"}], status=2)
        self.assertEqual(rejected["error"], "invalidInput")

    def test_progressive_delivery_preserves_the_anchor_and_does_not_trace_text(self):
        result = custom([
            {"command": "unlock"},
            {"command": "openManual"},
            {"command": "prepareReader", "expect": {"atPassage": False}},
            {"command": "findPassage", "expect": {"atPassage": True}},
            {"command": "prepareReader", "expect": {"atPassage": True}},
            {"command": "lock"},
            {"command": "prepareReader", "expect": {"error": "locked"}},
        ], scope="protected")
        attempts = [row for row in result["trace"] if row.get("command") == "prepareReader"]
        self.assertEqual(attempts, [{"command": "prepareReader", "state": "ready"}] * 2 + [
            {"command": "prepareReader", "state": "locked", "error": "locked"}])
        self.assertNotIn("gauge", json.dumps(result))

    def test_reading_assertions_are_evaluated(self):
        result = custom([
            {"command": "openManual"},
            {"command": "selectPassage", "expect": {"atPassage": True}},
            {"command": "dark", "expect": {"appearance": "dark"}},
            {"command": "larger", "expect": {"pointSize": 21}},
            {"command": "original", "expect": {"mode": "original", "atPassage": True}},
            {"command": "reader", "expect": {"mode": "reader", "atPassage": True}},
        ])
        self.assertEqual(result["state"], "ready")
        failed = custom([{"command": "openManual", "expect": {"atPassage": True}}], status=1)
        self.assertEqual(failed["error"], "assertion")
        for expect in [{"mode": None}, {"pointSize": -3}, {"atPassage": 1}, {"error": "secret.invalid"}]:
            custom([{"command": "inspect", "expect": expect}], status=2)

    def test_cold_restart_isolated_per_scenario_and_stable_across_replay(self):
        def run(seed):
            report = invoke("run", "cold-restart", "--seed", str(seed))
            self.assertEqual(report["state"], "ready")
            events = [entry for entry in report["trace"] if "command" in entry]
            self.assertEqual([entry["command"] for entry in events],
                             ["recoverCommit", "recoverStage", "recoverRename"])
            self.assertTrue(all(entry["offlineReady"] for entry in events))
            return events
        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
            left, right = pool.map(run, [15, 35])
        self.assertEqual(left, right)
        custom([{"command": "recoverCommit", "expect": {"error": "locked"}}],
               scope="protected")
        custom([{"command": "unlock"},
                {"command": "recoverStage", "expect": {"error": "restricted"}}],
               scope="protected")
        rejected = custom([{"command": "recoverCommit", "path": "DO-NOT-LOG"}], status=2)
        self.assertEqual(rejected["error"], "invalidInput")
        failed = custom([{"command": "recoverCommit", "expect": {"offlineReady": False}}], status=1)
        self.assertEqual(failed["error"], "assertion")
        self.assertEqual(failed["step"], 1)

    def test_offline_version_restart_preserves_a_pending_online_update(self):
        listing = invoke("list")
        self.assertIn("offline-version", listing["scenarios"])
        self.assertIn("recoverOfflineVersion", listing["commands"])
        journey = invoke("run", "offline-version")
        self.assertEqual(journey, invoke("run", "offline-version"))
        self.assertEqual(journey["trace"][0], {
            "command": "recoverOfflineVersion", "state": "ready", "offlineReady": True})
        custom([{"command": "recoverOfflineVersion", "expect": {"error": "locked"}}], scope="protected")
        custom([{"command": "unlock"},
                {"command": "recoverOfflineVersion", "expect": {"error": "restricted"}}],
               scope="protected")
        custom([{"command": "recoverOfflineVersion", "path": "DO-NOT-LOG"}], status=2)

    def test_private_removal_resumes_after_each_committed_interruption(self):
        listing = invoke("list")
        self.assertIn("private-removal", listing["scenarios"])
        commands = ["recoverPrivateRename", "recoverPrivateKeyDeletion", "recoverPrivateCleanup"]
        for command in commands:
            self.assertIn(command, listing["commands"])
            custom([{"command": command, "expect": {"error": "locked"}}], scope="protected")
            custom([{"command": "unlock"}, {"command": command, "expect": {"error": "restricted"}}],
                   scope="protected")
            custom([{"command": command, "path": "DO-NOT-LOG"}], status=2)
        journey = invoke("run", "private-removal")
        self.assertEqual(journey, invoke("run", "private-removal"))
        self.assertEqual(journey["trace"], [{"command": name, "state": "empty"} for name in commands])

    def test_isolated_file_import(self):
        listing = invoke("list")
        self.assertIn("file-import", listing["scenarios"])
        commands = ["importInterrupted", "importCommitted", "importOffline"]
        journey = invoke("run", "file-import")
        self.assertEqual(journey, invoke("run", "file-import"))
        self.assertEqual(journey["trace"], [{"command": name, "state": "empty"} for name in commands])
        for command in commands:
            self.assertIn(command, listing["commands"])
            custom([{"command": command, "path": "DO-NOT-LOG"}], status=2)
            custom([{"command": command, "expect": {"error": "locked"}}], scope="protected")
            custom([{"command": "unlock"}, {"command": command, "expect": {"error": "restricted"}}],
                   scope="protected")

    def test_imported_setup_survives_two_cold_restarts(self):
        listing = invoke("list")
        self.assertIn("library-setup", listing["scenarios"])
        self.assertIn("recoverLibrarySetup", listing["commands"])
        journey = invoke("run", "library-setup")
        self.assertEqual(journey, invoke("run", "library-setup"))
        commands = ["recoverLibrarySetup", "recoverImportedCommit", "recoverImportedReceipt"]
        self.assertEqual(journey["trace"], [{"command": name, "state": "empty"} for name in commands])
        for command in commands[1:]:
            self.assertIn(command, listing["commands"])
            custom([{"command": command, "path": "DO-NOT-LOG"}], status=2)
            custom([{"command": command, "expect": {"error": "locked"}}], scope="protected")
            custom([{"command": "unlock"}, {"command": command, "expect": {"error": "restricted"}}],
                   scope="protected")
        custom([{"command": "recoverLibrarySetup", "path": "DO-NOT-LOG"}], status=2)
        custom([{"command": "recoverLibrarySetup", "expect": {"error": "locked"}}], scope="protected")
        custom([{"command": "unlock"},
                {"command": "recoverLibrarySetup", "expect": {"error": "restricted"}}],
               scope="protected")

    def test_lease_restart_reserves_a_live_download_until_exit(self):
        listing = invoke("list")
        self.assertIn("lease-restart", listing["scenarios"])
        self.assertIn("recoverLease", listing["commands"])
        journey = invoke("run", "lease-restart")
        self.assertEqual(journey, invoke("run", "lease-restart"))
        self.assertEqual(journey["state"], "empty")
        self.assertEqual(journey["trace"][0], {"command": "recoverLease", "state": "empty"})
        self.assertNotIn(".pdf", json.dumps(journey).lower())
        self.assertNotIn("example.com", json.dumps(journey))
        self.assertNotIn("tides", json.dumps(journey).lower())
        custom([{"command": "recoverLease", "expect": {"error": "locked"}}], scope="protected")
        custom([{"command": "unlock"},
                {"command": "recoverLease", "expect": {"error": "restricted"}}],
               scope="protected")
        custom([{"command": "recoverLease", "path": "DO-NOT-LOG"}], status=2)
        failed = custom([{"command": "recoverLease", "expect": {"offlineReady": True}}], status=1)
        self.assertEqual((failed["error"], failed["step"]), ("assertion", 1))

    def test_linked_storage_retains_the_pinned_revision_and_redacts_usage_after_lock(self):
        listing = invoke("list")
        self.assertIn("linked-storage", listing["scenarios"])
        for command in ["limitToUsage", "standardLimit", "checkOverLimit"]:
            self.assertIn(command, listing["commands"])
        journey = invoke("run", "linked-storage")
        self.assertEqual(journey, invoke("run", "linked-storage"))
        actions = {entry["command"]: entry for entry in journey["trace"] if "command" in entry}
        self.assertTrue(actions["limitToUsage"]["atLimit"])
        self.assertFalse(actions["standardLimit"]["atLimit"])
        overflow = actions["checkOverLimit"]
        self.assertEqual((overflow["check"], overflow["downloads"]), ("downloadLimit", 1))
        self.assertEqual(overflow["edition"], "original")
        self.assertTrue(overflow["pinned"] and overflow["offlineReady"])
        self.assertEqual(actions["checkUpdate"]["downloads"], 2)
        self.assertEqual(actions["viewUpdate"]["edition"], "inserted")
        self.assertNotIn("example.com", json.dumps(journey))
        self.assertNotIn("tides", json.dumps(journey).lower())
        private = custom([
            {"command": "unlock"}, {"command": "linkManual"}, {"command": "limitToUsage"},
            {"command": "checkOverLimit", "expect": {"downloads": 1, "check": "downloadLimit"}},
            {"command": "lock"}, {"command": "standardLimit", "expect": {"error": "locked"}},
            {"command": "unlock"}, {"command": "reopenLink", "expect": {"atLimit": True}},
            {"command": "standardLimit"}, {"command": "checkUpdate", "expect": {"downloads": 2}},
        ], scope="protected")
        for entry in private["trace"][4:7]:
            self.assertNotIn("downloads", entry)
            self.assertNotIn("atLimit", entry)
        for key, value in [("downloads", -1), ("downloads", True), ("downloads", 257), ("atLimit", 1)]:
            custom([{"command": "read", "expect": {key: value}}], status=2)
        custom([{"command": "limitToUsage", "bytes": 1}], status=2)
        custom([{"command": "limitToUsage", "expect": {"error": "empty"}}])
        failed = custom([{"command": "linkManual", "expect": {"atLimit": True}}], status=1)
        self.assertEqual((failed["error"], failed["step"]), ("assertion", 1))

    def test_passage_resume_after_process_death_and_publisher_changes(self):
        listing = invoke("list")
        self.assertIn("passage-resume", listing["scenarios"])
        self.assertIn("recoverPassage", listing["commands"])
        self.assertIn("recoverPassage", json.dumps(invoke("schema")["schema"]))
        journey = invoke("run", "passage-resume")
        self.assertEqual(journey, invoke("run", "passage-resume"))
        self.assertEqual(journey["trace"][0], {"command": "recoverPassage", "state": "ready"})
        reopens = [row for row in journey["trace"] if row.get("command") == "reopenLink"]
        self.assertEqual([(row["edition"], row["update"]) for row in reopens],
                         [("original", "deferred"), ("inserted", "none"), ("original", "available")])
        self.assertTrue(all(row["offlineReady"] for row in reopens))
        for unsafe in (".pdf", "tides", "compare the", "page", "offset", "example.com"):
            self.assertNotIn(unsafe, json.dumps(journey).lower())
        custom([{"command": "recoverPassage", "expect": {"error": "locked"}}], scope="protected")
        custom([{"command": "unlock"},
                {"command": "recoverPassage", "expect": {"error": "restricted"}}],
               scope="protected")
        custom([{"command": "recoverPassage", "path": "DO-NOT-LOG"}], status=2)
        failed = custom([{"command": "recoverPassage", "expect": {"atPassage": False}}], status=1)
        self.assertEqual((failed["error"], failed["step"]), ("assertion", 1))
        self.assertEqual(failed["trace"], [journey["trace"][0]])
        tokens = shlex.split(failed["replay"])
        self.assertEqual(invoke(*tokens[7:-1], raw=tokens[2].encode(), status=1), failed)

    def test_rejects_removed_bookmark_commands_and_field(self):
        listing = invoke("list")
        schema = json.dumps(invoke("schema")["schema"])
        self.assertNotIn("bookmarks", listing["scenarios"])
        self.assertEqual(invoke("run", "bookmarks", status=2)["error"], "unknownScenario")
        for name in ("recoverBookmarks", "addBookmark", "visitBookmark", "removeBookmark"):
            self.assertNotIn(name, listing["commands"])
            self.assertNotIn(name, schema)
            self.assertEqual(custom([{"command": name}], status=2)["error"], "unknownCommand")
        self.assertNotIn("hasBookmark", schema)
        invalid = custom([{"command": "linkManual", "expect": {"hasBookmark": False}}], status=2)
        self.assertEqual(invalid["error"], "invalidInput")
        self.assertNotIn("hasBookmark", custom([{"command": "linkManual"}])["trace"][0])

    def test_private_progress_survives_lock_and_rejects_online_only_saves(self):
        report = custom([
            {"command": "unlock"}, {"command": "linkManual"}, {"command": "selectPassage"},
            {"command": "saveProgress"}, {"command": "lock"},
            {"command": "saveProgress", "expect": {"error": "locked"}},
            {"command": "reopenLink", "expect": {"error": "locked"}},
            {"command": "cancelUnlock", "expect": {"error": "cancelled"}},
            {"command": "unlock"},
            {"command": "reopenLink", "expect": {"edition": "original", "atPassage": True}},
            {"command": "checkOnline", "expect": {"update": "online"}},
            {"command": "openOnline", "expect": {"edition": "temporary", "offlineReady": False}},
            {"command": "saveProgress", "expect": {"error": "restricted"}},
            {"command": "reopenLink", "expect": {"edition": "original", "atPassage": True,
                                                "offlineReady": True, "update": "online"}},
        ], scope="protected")
        self.assertEqual(report["trace"][4:9], [
            {"command": "lock", "state": "locked"},
            {"command": "saveProgress", "state": "locked", "error": "locked"},
            {"command": "reopenLink", "state": "locked", "error": "locked"},
            {"command": "cancelUnlock", "state": "locked", "error": "cancelled"},
            {"command": "unlock", "state": "empty"},
        ])
        self.assertTrue(all("hasBookmark" not in row for row in report["trace"]))

    def test_local_restart_restores_the_original_revision_and_rejects_paths(self):
        report = invoke("run", "local-restart")
        self.assertEqual(report, invoke("run", "local-restart"))
        self.assertEqual(report["state"], "ready")
        self.assertEqual(report["trace"][0], {"command": "recoverLocal", "state": "ready"})
        self.assertNotIn(".pdf", json.dumps(report).lower())
        self.assertNotIn("tides", json.dumps(report).lower())
        custom([{"command": "recoverLocal", "expect": {"error": "locked"}}],
               scope="protected")
        custom([{"command": "unlock"},
                {"command": "recoverLocal", "expect": {"error": "restricted"}}],
               scope="protected")
        denied = custom([{"command": "recoverLocal", "path": "DO-NOT-LOG"}], status=2)
        self.assertEqual(denied["error"], "invalidInput")
        failed = custom([{"command": "recoverLocal", "expect": {"atPassage": False}}], status=1)
        self.assertEqual(failed["error"], "assertion")
        self.assertEqual(failed["step"], 1)

    def test_policy_recovery_before_commit_after_commit_and_after_unlink(self):
        report = invoke("run", "policy-restart")
        self.assertEqual(report, invoke("run", "policy-restart"))
        self.assertEqual(report["state"], "empty")
        self.assertEqual(report["trace"], [
            {"command": "recoverCheck", "state": "empty"},
            {"command": "recoverJournal", "state": "empty"},
            {"command": "recoverWithdrawal", "state": "empty"},
            {"command": "recoverPurge", "state": "empty"},
        ])
        custom([{"command": "unlock"},
                {"command": "recoverJournal", "expect": {"error": "restricted"}}],
               scope="protected")
        custom([{"command": "recoverPurge", "expect": {"error": "locked"}}],
               scope="protected")
        custom([{"command": "unlock"},
                {"command": "recoverCheck", "expect": {"error": "restricted"}}],
               scope="protected")
        custom([{"command": "recoverCheck", "expect": {"error": "locked"}}],
               scope="protected")
        custom([{"command": "unlock"},
                {"command": "recoverWithdrawal", "expect": {"error": "restricted"}}],
               scope="protected")

    def test_refresh_replay_reports_the_displayed_revision_and_redacts_a_locked_session(self):
        journey = invoke("run", "linked-refresh")
        self.assertEqual(journey, invoke("run", "linked-refresh"))
        self.assertEqual(journey["outcome"], "passed")
        events = {step["command"]: step for step in journey["trace"] if "command" in step}
        self.assertEqual(events["checkOutage"]["check"], "offline")
        self.assertEqual(events["cancelCheck"]["check"], "interrupted")
        self.assertEqual(events["checkUpdate"]["edition"], "original")
        self.assertEqual(events["later"]["update"], "deferred")
        self.assertEqual(events["viewUpdate"]["edition"], "inserted")
        self.assertEqual(events["rollback"]["edition"], "original")
        self.assertTrue(events["rollback"]["pinned"])
        self.assertNotIn("example.com", json.dumps(journey))
        self.assertNotIn("tides", json.dumps(journey).lower())
        failed = custom([{"command": "linkManual", "expect": {"edition": "inserted"}}], status=1)
        self.assertEqual(failed["error"], "assertion")
        self.assertEqual(failed["step"], 1)
        locked = custom([
            {"command": "unlock"}, {"command": "linkManual"},
            {"command": "selectPassage"}, {"command": "saveProgress"},
            {"command": "lock"}, {"command": "checkUpdate", "expect": {"error": "locked"}},
            {"command": "unlock"}, {"command": "reopenLink", "expect": {"atPassage": True}},
        ], scope="protected")
        self.assertEqual(locked["trace"][5], {"command": "checkUpdate", "error": "locked",
                                               "state": "locked"})
        self.assertEqual(locked["state"], "ready")
        for field in ("edition", "check", "update", "pinned"):
            custom([{"command": "read", "expect": {field: "DO-NOT-LOG"}}], status=2)

    def test_entering_the_same_link_reopens_its_existing_offline_copy(self):
        journey = custom([
            {"command": "linkManual"}, {"command": "pin"}, {"command": "manualUpdates"},
            {"command": "selectPassage"}, {"command": "saveProgress"}, {"command": "checkUpdate"},
            {"command": "later"},
            {"command": "linkManual", "expect": {"edition": "original", "pinned": True,
                                              "automaticUpdates": False, "update": "deferred",
                                              "atPassage": True}},
        ])
        self.assertEqual(journey["state"], "ready")
        self.assertEqual(journey["trace"][-1]["command"], "linkManual")

    def test_online_withdrawal_only_offers_later_for_a_changed_edition(self):
        for scope in ("ordinary", "protected"):
            start = [{"command": "unlock"}] if scope == "protected" else []
            start += [{"command": "linkManual", "expect": {"edition": "original"}}]
            with self.subTest(scope=scope, edition="changed"):
                custom(start + [
                    {"command": "checkOnline", "expect": {"update": "online", "offlineReady": True}},
                    {"command": "later", "expect": {"update": "onlineDeferred"}},
                ], scope=scope)
            for rollback in (False, True):
                with self.subTest(scope=scope, rollback=rollback):
                    # checkOnline sends precisely the bytes just accepted, this time with no-store.
                    steps = start + [
                        {"command": "checkUpdate", "expect": {"update": "available"}},
                        {"command": "viewUpdate", "expect": {"edition": "inserted"}},
                        {"command": "checkOnline", "expect": {"update": "none", "offlineReady": False}},
                        {"command": "saveProgress", "expect": {"error": "restricted"}},
                    ]
                    if rollback:
                        steps.append({"command": "rollback", "expect": {
                            "edition": "original", "offlineReady": True, "update": "none",
                        }})
                    custom(steps + [{"command": "later", "expect": {"error": "empty"}}], scope=scope)

    def test_online_update_replay_is_temporary_and_requires_live_access(self):
        listing = invoke("list")
        self.assertIn("linked-online", listing["scenarios"])
        for name in ("checkOnline", "openOnline"):
            self.assertIn(name, listing["commands"])
            custom([{"command": name, "url": "DO-NOT-LOG"}], status=2)
        journey = invoke("run", "linked-online")
        self.assertEqual(journey, invoke("run", "linked-online"))
        self.assertEqual(journey["outcome"], "passed")
        events = {step["command"]: step for step in journey["trace"] if "command" in step}
        self.assertEqual(events["checkOnline"]["update"], "online")
        self.assertEqual(events["later"]["update"], "onlineDeferred")
        self.assertEqual(events["openOnline"]["edition"], "temporary")
        self.assertNotIn("offlineReady", events["openOnline"])
        self.assertFalse(events["openOnline"]["pinned"])
        self.assertEqual(events["saveProgress"]["error"], "restricted")
        self.assertEqual(events["reopenLink"]["edition"], "original")
        self.assertTrue(events["reopenLink"]["pinned"])
        self.assertNotIn("example.com", json.dumps(journey))
        self.assertNotIn("tides", json.dumps(journey).lower())
        locked = custom([
            {"command": "unlock"}, {"command": "linkManual"}, {"command": "checkOnline"},
            {"command": "lock"}, {"command": "checkOnline", "expect": {"error": "locked"}},
            {"command": "openOnline", "expect": {"error": "locked"}},
        ], scope="protected")
        self.assertEqual(locked["trace"][-2:], [
            {"command": name, "error": "locked", "state": "locked"}
            for name in ("checkOnline", "openOnline")
        ])

    def test_schedule_replay_checks_consent_cooldown_and_scope(self):
        names = ["manualUpdates", "automaticUpdates", "runSchedule"]
        listing = invoke("list")
        self.assertIn("linked-schedule", listing["scenarios"])
        for name in names:
            self.assertIn(name, listing["commands"])
        journey = invoke("run", "linked-schedule")
        self.assertEqual(journey, invoke("run", "linked-schedule"))
        self.assertEqual(journey["elapsedMS"], 86700000)
        checks = [step for step in journey["trace"] if step.get("command") == "runSchedule"]
        self.assertEqual([step["update"] for step in checks], ["none", "none", "available"])
        self.assertEqual([step["check"] for step in checks], ["verified", "offline", "verified"])
        self.assertEqual([step["automaticUpdates"] for step in checks], [False, True, True])
        self.assertTrue(all(not step["checkDue"] for step in checks))
        self.assertEqual(checks[-1]["edition"], "original")
        for field in ("automaticUpdates", "checkDue"):
            custom([{"command": "read", "expect": {field: "DO-NOT-LOG"}}], status=2)
            result = custom([{"command": "linkManual", "expect": {field: field == "checkDue"}}],
                            status=1)
            self.assertEqual(result["error"], "assertion")
        locked = custom([{"command": "unlock"}, {"command": "linkManual"}, {"command": "lock"}]
                        + [{"command": name, "expect": {"error": "locked"}} for name in names],
                        scope="protected")
        self.assertEqual(len(locked["trace"]), 3 + len(names))
        for name, event in zip(names, locked["trace"][3:]):
            self.assertEqual(event, {"command": name, "state": "locked", "error": "locked"})

    def test_isolated_parallel_runs(self):
        def run(seed):
            report = invoke("run", "private-lock", "--seed", str(seed))
            self.assertEqual(report["seed"], seed)
            return report["trace"]
        with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
            traces = list(pool.map(run, range(1, 7)))
        self.assertTrue(all(trace == traces[0] for trace in traces))


# Require these behaviors even if discovery silently loses part of the suite.
# Other methods and additional test classes are discovered and run automatically.
REQUIRED = {
    "test_imported_setup_survives_two_cold_restarts",
    "test_discovery_and_locked_access",
    "test_rejects_bad_inputs_without_echoing_details",
    "test_cold_restart_isolated_per_scenario_and_stable_across_replay",
    "test_local_restart_restores_the_original_revision_and_rejects_paths",
    "test_private_removal_resumes_after_each_committed_interruption",
    "test_passage_resume_after_process_death_and_publisher_changes",
    "test_rejects_removed_bookmark_commands_and_field",
    "test_private_progress_survives_lock_and_rejects_online_only_saves",
    "test_linked_storage_retains_the_pinned_revision_and_redacts_usage_after_lock",
    "test_policy_recovery_before_commit_after_commit_and_after_unlink",
    "test_isolated_parallel_runs",
}


def complete(module, required=REQUIRED):
    # Suppress test prints on both streams as well as unittest failure payloads.
    with open(os.devnull, "w") as sink, contextlib.redirect_stdout(sink), contextlib.redirect_stderr(sink):
        suite = unittest.defaultTestLoader.loadTestsFromModule(module)
        count = suite.countTestCases()
        remaining = set(required)

        class Results(unittest.TestResult):
            def addSuccess(self, test):
                super().addSuccess(test)
                if type(test) is module.DriverContract:
                    remaining.discard(test.id().rsplit(".", 1)[-1])

        result = Results()
        suite.run(result)
        if (remaining or not count or result.testsRun != count or result.skipped
                or result.expectedFailures or not result.wasSuccessful()):
            sys.exit("Driver contract failed or incomplete (details withheld)")
        return count


if __name__ == "__main__":
    if sys.argv[1:] == ["--complete"]:
        print(f"Driver contracts passed: {complete(sys.modules[__name__])}", file=sys.stderr)
    else:
        unittest.main()
