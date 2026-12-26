"""Check the documentation verifier against an isolated document tree."""
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

CHECK = Path(__file__).resolve().parents[2] / "scripts/check-markdown.py"


class MarkdownChecks(unittest.TestCase):
    def check(self, source, status):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            (root / "docs").mkdir()
            (root / "docs/Guide.md").write_text(source)
            (root / "Testing Guide.md").write_text(
                "# Reader · Setup\n## Start\n## Start\n~~~sh\n# Hidden\n~~~\n"
            )
            result = subprocess.run([sys.executable, CHECK], cwd=root,
                                    text=True, capture_output=True, timeout=5)
        self.assertEqual(result.returncode, status, result.stderr)
        return result.stderr

    def test_missing_file_reports_source_line(self):
        message = self.check("First line\n[missing](other.md)", 1)
        self.assertIn("docs/Guide.md:2", message)
        self.assertIn("missing target", message)

    def test_missing_heading_is_not_satisfied_by_code(self):
        message = self.check("[wrong](../Testing%20Guide.md#hidden)", 1)
        self.assertIn("docs/Guide.md:1", message)
        self.assertIn("missing anchor", message)

    def test_local_and_cross_file_anchors_and_examples(self):
        self.check("# Opening\n[here](#opening) [directory](../docs/)\n"
                   "[setup](../Testing%20Guide.md#reader--setup)\n"
                   "[second](../Testing%20Guide.md#start-1)\n"
                   "[external](https://example.invalid/#absent)\n"
                   "`[example](missing.md)`\n```\n[example](missing.md)\n```\n", 0)

    def test_reference_definition_and_image(self):
        message = self.check("[see][guide]\n[guide]: ../missing.md\n![figure](missing.png)", 1)
        self.assertIn("docs/Guide.md:2", message)
        self.assertIn("docs/Guide.md:3", message)


if __name__ == "__main__":
    unittest.main()
