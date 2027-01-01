"""Verify the disposable rehearsal PDFs against the reader's Swift fixtures."""
import os
from pathlib import Path
import stat
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
COMMAND = ROOT / "scripts/rehearsal-fixtures"
FIXTURES = ROOT / "Sources/UnboundFixtures"
REVISIONS = {"original.pdf", "inserted.pdf", "duplicated.pdf", "deleted.pdf"}
PERFORMANCE = {"text.pdf", "illustrated.pdf"}


class RehearsalTests(unittest.TestCase):
    def setUp(self):
        self.assertTrue(COMMAND.is_file(), "missing rehearsal fixture command")
        temp = tempfile.TemporaryDirectory(prefix="rehearsal check ")
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.env = dict(os.environ, TMPDIR=temp.name)
        self.env.setdefault("DEVELOPER_DIR", "/Applications/Xcode.app/Contents/Developer")

    def invoke(self, *args):
        return subprocess.run([COMMAND, *args], cwd=self.root, env=self.env,
                              capture_output=True, text=True, timeout=120)

    def generate(self, *args):
        result = self.invoke(*args)
        self.assertEqual(result.returncode, 0, result.stderr)
        directory = Path(result.stdout.rstrip("\n"))
        self.assertEqual(directory.parent, self.root)
        self.assertEqual(stat.S_IMODE(directory.lstat().st_mode), 0o700)
        expected = REVISIONS | PERFORMANCE if args else REVISIONS
        self.assertEqual({p.name for p in directory.iterdir()}, expected)
        for path in directory.iterdir():
            self.assertTrue(stat.S_ISREG(path.lstat().st_mode))
        return directory

    def test_runs_are_independent_and_reproducible(self):
        first = self.generate()
        expected = {name: (first / name).read_bytes() for name in REVISIONS}
        self.assertEqual(len(set(expected.values())), 4)
        original = first / "original.pdf"
        original.write_bytes(b"edited rehearsal copy")
        second = self.generate()
        self.assertNotEqual(first, second)
        self.assertCountEqual(self.root.iterdir(), [first, second])
        self.assertEqual(original.read_bytes(), b"edited rehearsal copy")
        for name, data in expected.items():
            self.assertTrue((second / name).read_bytes() == data, name)

    def test_relative_invocation_reports_only_the_fixture_directory_with_cdpath(self):
        output = subprocess.check_output(["scripts/rehearsal-fixtures"], cwd=ROOT,
                                         env=dict(self.env, CDPATH="."), text=True, timeout=120)
        self.assertEqual(len(output.splitlines()), 1)
        self.assertEqual(Path(output.rstrip("\n")).parent, self.root)

    def test_performance_adds_the_scale_manuals_and_all_pdfs_match_the_reader(self):
        basic = self.generate()
        directory = self.generate("--performance")
        for name in REVISIONS:
            self.assertTrue((basic / name).read_bytes() == (directory / name).read_bytes(), name)
        main = self.root / "main.swift"
        main.write_text("""
import Foundation
import PDFKit

func check(_ name: String, _ expected: Data, pages: Int) {
    let data = try? Data(contentsOf: URL(fileURLWithPath: name))
    guard let data, data == expected, PDFDocument(data: data)?.pageCount == pages else {
        print("Unexpected fixture", name)
        exit(1)
    }
}

check("original.pdf", ReferenceManual.pdf(.original), pages: 4)
check("inserted.pdf", ReferenceManual.pdf(.inserted), pages: 5)
check("duplicated.pdf", ReferenceManual.pdf(.duplicated), pages: 5)
check("deleted.pdf", ReferenceManual.pdf(.deleted), pages: 3)
check("text.pdf", ScaleManual.text(), pages: 300)
check("illustrated.pdf", ScaleManual.illustrated(), pages: 32)
""")
        check = self.root / "check"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "6", "-warnings-as-errors",
                        FIXTURES / "ReferenceManual.swift", FIXTURES / "SyntheticPDF.swift",
                        FIXTURES / "ScaleManual.swift", main, "-o", check],
                       env=self.env, check=True, timeout=120)
        subprocess.run([check], cwd=directory, check=True, timeout=30)

    def test_rejects_paths_and_unknown_arguments_before_creating_output(self):
        for args in [("manual.pdf",), ("--output", "folder"), ("--perf",), ("",),
                     ("--performance", "extra"), ("--performance", "--performance")]:
            with self.subTest(args=args):
                result = self.invoke(*args)
                self.assertEqual(result.returncode, 2)
                self.assertEqual(result.stdout, "")
                self.assertIn("usage", result.stderr)
                self.assertEqual(list(self.root.iterdir()), [])


if __name__ == "__main__":
    unittest.main()
