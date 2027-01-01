"""Reject incomplete or wrongly ranked performance evidence."""
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
import runpy
import subprocess
from unittest.mock import patch
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "scripts"))
from measurements import corpus_counts, footprint, timings, traversal


def samples():
    return [f"LAB:timing:{source}-{scheme}:{n}:{n * 1000}".encode()
            for source in ("local", "cache") for scheme in ("light", "dark") for n in range(20, 0, -1)]


class SurveyChecks(unittest.TestCase):
    good = (b"ok pages 4 graphics 1 noText 0 complexLayout 1 tooDense 0 restricted 0 "
            b"title 1 heading 1 body 4 listItem 0 code 0 source 123 mapped 110 hyphens 1 "
            b"internalLinks 2 externalLinks 0 outline 1 openUS 5 firstUS 6 p95US 7 totalUS 27\n")

    def setUp(self):
        self.command = Path(__file__).resolve().parents[2] / "scripts" / "render-lab"
        self.lab = runpy.run_path(str(self.command))
        temporary = tempfile.TemporaryDirectory(prefix="survey-marker-")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.folder = self.root / "survey-marker"
        self.folder.mkdir()

    def test_strictly_requires_one_complete_allowlisted_record(self):
        parse = self.lab["survey_record"]
        self.assertEqual(parse(self.good), self.good.decode().strip())
        for bad in [b"", b"ok\n", self.good + self.good, self.good + b"\n", b"marker\n" + self.good,
                    self.good.replace(b"title 1 ", b"title 1 title 2 "), self.good.replace(b" 4 ", b" 0 "),
                    self.good.replace(b"body 4", b"body marker"), self.good.replace(b"code 0 ", b""),
                    self.good.replace(b"openUS 5", b"openUS -1"), self.good.replace(b"outline 1", b"outline 2"),
                    self.good.replace(b"totalUS 27", b"totalUS 999999999999999999999"),
                    b"invalid\nmarker\n", b"password marker\n", b"crash\n", b"\xff"]:
            with self.assertRaises(ValueError):
                parse(bad)

    def test_per_file_isolation_timeout_and_output_redaction(self):
        # A separate executable exercises actual process failure, a hung parser,
        # noisy diagnostics, and documents containing recognizable markers.
        child = self.root / "worker"
        child.write_text(f"""#!{sys.executable}
import os, stat, sys, time
if sys.argv[1:] != ["survey"] or not stat.S_ISFIFO(os.fstat(0).st_mode):
    sys.exit(2)
data = sys.stdin.buffer.read()
sys.stderr.buffer.write(b"survey-marker" + data)
if data == b"hang":
    time.sleep(20)
if data == b"stop":
    sys.exit(7)
if data.startswith(b"%PDF"):
    sys.stdout.buffer.write({self.good!r})
else:
    sys.stdout.buffer.write(data)
""")
        child.chmod(0o700)
        for index, value in enumerate([b"password\n", b"invalid\n", b"hang", b"stop",
                                       b"survey-marker", b"tooLarge\n", self.marked_pdf()], start=1):
            (self.folder / f"R{index:02}.pdf").write_bytes(value)
        (self.folder / "X01.pdf").write_bytes(b"invalid\n")
        out = StringIO()
        with redirect_stdout(out):
            self.lab["survey"](lambda: child, self.folder, reserved=False, timeout=1)
        self.assertEqual(out.getvalue().splitlines(),
                         ["password", "invalid", "timeout", "crash", "crash", "tooLarge",
                          self.good.decode().strip()])
        with redirect_stdout(reserved := StringIO()):
            self.lab["survey"](lambda: child, self.folder, reserved=True)
        self.assertEqual(reserved.getvalue(), "invalid\n")

    def test_rejects_nonregular_or_unapproved_inputs_without_exposing_names(self):
        outside = self.root / "survey-marker.pdf"
        outside.write_bytes(self.marked_pdf())
        alias = self.root / "link"
        alias.symlink_to(self.folder, target_is_directory=True)
        for name in ["R00.pdf", "R100.pdf", "r03.pdf", "survey-marker.pdf", "X01.pdf"]:
            (self.folder / name).write_bytes(b"ignored")
        (self.folder / "R01.pdf").symlink_to(outside)
        (self.folder / "R02.pdf").mkdir()
        for folder in [self.folder, alias, self.command.parent, outside]:
            result = subprocess.run([self.command, "survey", folder], timeout=10, capture_output=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(result.stdout, b"")
            self.assertNotIn(b"survey-marker", result.stderr)
            self.assertNotIn(b"Traceback", result.stderr)

    @staticmethod
    def marked_pdf():
        stream = b"BT /F1 14 Tf 40 400 Td (body-survey-marker) Tj ET\n"
        objects = [b"<< /Type /Catalog /Pages 2 0 R >>",
                   b"<< /Type /Pages /Count 1 /Kids [3 0 R] >>",
                   b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R "
                   b"/Resources << /Font << /F1 5 0 R >> >> >>",
                   b"<< /Length %d >>\nstream\n" % len(stream) + stream + b"endstream",
                   b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
                   b"<< /Title (title-survey-marker) >>"]
        data = b"%PDF-1.4\n"
        xref = b"xref\n0 7\n0000000000 65535 f \n"
        for index, obj in enumerate(objects, start=1):
            xref += b"%010d 00000 n \n" % len(data)
            data += b"%d 0 obj\n" % index + obj + b"\nendobj\n"
        return data + xref + b"trailer\n<< /Size 7 /Root 1 0 R /Info 6 0 R >>\nstartxref\n%d\n%%%%EOF\n" % len(data)

    def test_signed_sandbox_reports_only_counts_from_a_real_pdf(self):
        (self.folder / "R01.pdf").write_bytes(b"survey-marker")
        (self.folder / "R02.pdf").write_bytes(self.marked_pdf())
        (self.folder / "X01.pdf").write_bytes(b"invalid")
        (self.folder / "survey-marker.pdf").write_bytes(b"ignored")
        with (self.folder / "R99.pdf").open("wb") as too_large:
            too_large.truncate(192 * 1024 * 1024 + 1)
        result = subprocess.run([self.command, "survey", self.folder], timeout=420, capture_output=True)
        self.assertEqual(result.returncode, 0)
        self.assertEqual(result.stderr, b"")
        self.assertNotIn(b"survey-marker", result.stdout)
        invalid, ok, oversized = result.stdout.splitlines(keepends=True)
        self.assertEqual(oversized, b"tooLarge\n")
        self.assertEqual(invalid, b"invalid\n")
        self.assertTrue(self.lab["survey_record"](ok).startswith("ok pages 1 "))
        self.assertIn(b"source 18 mapped 18", ok)
        reserved = subprocess.run([self.command, "survey", self.folder, "--reserved"],
                                  timeout=420, capture_output=True)
        self.assertEqual((reserved.returncode, reserved.stdout, reserved.stderr), (0, b"invalid\n", b""))


class CorpusChecks(unittest.TestCase):
    def test_only_complete_anonymous_quality_counts_can_be_kept(self):
        rows = [f"Corpus H0{i} pages 1 passages 4 warnings 0 errors 0/19".encode() for i in range(1, 6)]
        self.assertEqual(corpus_counts([b"noise", *reversed(rows)]), rows)
        for broken in [rows[:-1], rows + rows[:1], rows[1:] + [rows[0] + b" unexpected text"]]:
            with self.assertRaises(ValueError):
                corpus_counts(broken)


    def test_command_keeps_only_counts_in_a_new_file_per_run(self):
        rows = [f"Corpus H0{i} pages 1 passages 4 warnings 0 errors manual".encode() for i in range(1, 6)]
        payload = b"private-placeholder\n" + b"\r\n".join(rows) + b"\n"
        command = Path(__file__).resolve().parents[2] / "scripts" / "measurements.py"
        with tempfile.TemporaryDirectory() as work:
            for _ in range(2):
                result = subprocess.run([sys.executable, command, "core"], cwd=work, input=payload,
                                        capture_output=True, timeout=5)
                self.assertEqual(result.returncode, 0)
                self.assertEqual(result.stdout, payload)
            files = list((Path(work) / ".build" / "Quality").glob("*-core-*.txt"))
            self.assertEqual(len(files), 2)
            for record in files:
                self.assertEqual(record.read_bytes().splitlines(), rows)


class LatencyChecks(unittest.TestCase):
    def test_requires_exactly_twenty_samples_for_each_case(self):
        for batch in [samples()[1:], samples() + samples()[0:1], [b"LAB:timing:local-light:20:0"] + samples()[1:]]:
            with self.assertRaises(ValueError):
                timings(batch)

    def test_uses_nineteenth_ordered_sample(self):
        result = timings(samples())
        self.assertEqual(len(result), 4)
        self.assertEqual(result["cache-dark"].p95, 19000)
        self.assertEqual(result["cache-dark"].peak, 20000)
        self.assertEqual(result["cache-dark"].first, 1000)
        self.assertTrue(result["cache-dark"].within_budget)

    def test_applies_independent_thresholds(self):
        batch = [b":".join(row.split(b":")[:4] + [b"1500000"]) for row in samples()]
        result = timings(batch)
        self.assertFalse(result["cache-light"].within_budget)
        self.assertTrue(result["local-light"].within_budget)


class FootprintChecks(unittest.TestCase):
    @staticmethod
    def rows(peak=480_000_000, growth=0):
        return [f"LAB:memory:{n}:240000000:{30_000_000+n*growth}:{peak}".encode() for n in range(1, 21)]

    def test_requires_realistic_high_water_mark_and_every_cycle(self):
        for batch in [self.rows()[1:], self.rows() + self.rows()[:1], self.rows(peak=100)]:
            with self.assertRaises(ValueError):
                footprint(batch)

    def test_flags_sustained_growth_and_exact_budget_boundary(self):
        self.assertTrue(footprint(self.rows()).within_budget)
        self.assertFalse(footprint(self.rows(peak=1_000_000_000)).within_budget)
        self.assertFalse(footprint(self.rows(growth=500_000)).within_budget)
        self.assertEqual(footprint(self.rows(growth=1_000_000)).groups, (33, 38, 43, 48))


class TraversalChecks(unittest.TestCase):
    def test_requires_full_300_page_runs_and_takes_the_nineteenth_sample_per_operation(self):
        rows = [f"LAB:travel:{scheme}:{n*15}:{n}:{100-n}:{n*6}".encode()
                for scheme in ("light", "dark") for n in range(1, 21)]
        for batch in [rows[:-1], rows + rows[:1], rows[:-1] + [b"LAB:travel:dark:299:1:2:3"],
                      [b"LAB:travel:light:15:0:1:2"] + rows[1:]]:
            with self.assertRaises(ValueError):
                traversal(batch)
        self.assertEqual(traversal(rows), {"light": (19, 98, 114), "dark": (19, 98, 114)})


class ViewportChecks(unittest.TestCase):
    def test_requires_both_expansions_and_rejects_even_one_jump(self):
        lab = runpy.run_path(str(Path(__file__).resolve().parents[2] / "scripts" / "render-lab"))
        rows = [f"LAB:viewport:{scheme}:{page}:0:500"
                for scheme in ("light", "dark") for page in range(7, 300, 15)]
        with tempfile.TemporaryDirectory() as work:
            worker = Path(work) / "trial"

            def run(records, status=0):
                output = "\n".join(["LAB:sandboxed", *records, "LAB:expanded"])
                worker.write_text(f"#!/bin/sh\ncat <<'END'\n{output}\nEND\nexit {status}\n")
                worker.chmod(0o700)
                with redirect_stdout(StringIO()) as summary:
                    lab["viewport"](worker)
                return summary.getvalue()

            self.assertIn("0.500", run(rows))
            for bad in [rows[:-1], rows + rows[:1], rows[1:] + rows[:1],
                        [rows[0].removesuffix(":500")] + rows[1:]]:
                with self.assertRaises(SystemExit):
                    run(bad)
            with self.assertRaisesRegex(SystemExit, "failed scroll"):
                run(rows + ["LAB:failure:scroll"])
            for shift in ["3000:0", "0:3000"]:
                with self.assertRaisesRegex(SystemExit, "moved"):
                    run([f"LAB:viewport:light:7:{shift}"] + rows[1:])
            with self.assertRaises(SystemExit):
                run(rows, status=1)


class RetentionChecks(unittest.TestCase):
    def test_isolated_controls_require_complete_pairs_and_cleanup(self):
        lab = runpy.run_path(str(Path(__file__).resolve().parents[2] / "scripts" / "render-lab"))
        rows = [f"LAB:retained:{cycle}:{delay}:123000000:1000000:200:0:0:0:0".encode()
                for cycle in range(1, 21) for delay in ([120, 2000] if cycle % 5 == 0 else [120])]
        modes = []

        def run(records):
            modes.clear()

            def worker(args, **kwargs):
                modes.append(args[1])
                output = b"\n".join([b"LAB:sandboxed", *records, b"LAB:atlas"])
                return subprocess.CompletedProcess(args, 0, output)

            with patch.object(subprocess, "run", side_effect=worker), redirect_stdout(StringIO()) as report:
                lab["retention"]("synthetic")
            return report.getvalue()

        self.assertIn("123.000", run(rows))
        self.assertEqual(modes, ["atlas-setup", "atlas-control-text", "atlas-control-original",
                                 "atlas-control-both", "atlas-cleanup"])
        for bad in [rows[:-1], rows + rows[:1], rows[::-1], FootprintChecks.rows(),
                    [rows[0] + b":unexpected", *rows[1:]], rows + FootprintChecks.rows()]:
            with self.assertRaises((ValueError, SystemExit)):
                run(bad)
            self.assertEqual(modes[-1], "atlas-cleanup")
        with self.assertRaises(ValueError):
            footprint(rows)
        with self.assertRaises(ValueError):
            footprint(FootprintChecks.rows() + rows)


class DisplayTrialChecks(unittest.TestCase):
    def run_lab(self, *, growing=None, stopped=None):
        self.modes = []
        lab = runpy.run_path(str(Path(__file__).resolve().parents[2] / "scripts" / "render-lab"))

        def synthetic(args, *, input, timeout, capture_output):
            mode = args[1].removeprefix("atlas-")
            self.modes.append(mode)
            self.assertTrue(input.endswith(b"\n") and capture_output and timeout > 0)
            rows = FootprintChecks.rows(growth=16_384 if mode == growing else 0)
            output = b"\n".join([b"LAB:sandboxed", *rows, b"LAB:atlas"])
            return subprocess.CompletedProcess(args, int(mode == stopped), output)

        with patch.object(subprocess, "run", side_effect=synthetic), redirect_stdout(StringIO()):
            lab["memory"]("synthetic")

    def test_requires_both_engines_and_sources_then_cleans_up(self):
        self.run_lab()
        expected = ["setup", "text-local", "text-cache", "web-local", "web-cache", "cleanup"]
        self.assertEqual(self.modes, expected)
        for mode in expected[1:5]:
            with self.assertRaisesRegex(SystemExit, "Sustained growth"):
                self.run_lab(growing=mode)
            self.assertEqual(self.modes, expected)

    def test_aborted_trial_fails_even_with_a_complete_report(self):
        with self.assertRaisesRegex(SystemExit, "incomplete"):
            self.run_lab(stopped="text-cache")
        self.assertEqual(self.modes, ["setup", "text-local", "text-cache", "cleanup"])


if __name__ == "__main__":
    unittest.main()
