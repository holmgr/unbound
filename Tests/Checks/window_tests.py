"""Run the verification entry point against isolated Xcode products."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


class WindowTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        shutil.copytree(ROOT / "scripts", self.root / "scripts")
        shutil.copy(ROOT / ".xcode-version", self.root)
        for name, body in [("getconf", 'echo "$LOCK_DIR"'), ("swift", "exit 0")]:
            path = self.root / name
            path.write_text("#!/bin/sh\n" + body)
            path.chmod(0o700)
        xcode = self.root / "xcodebuild"
        xcode.write_text("""#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
args = sys.argv[1:]
def option(key):
    return args[args.index(key)+1]
if args == ['-version']:
    print('Xcode 27.3\\nBuild version 27C47')
    sys.exit(0)
with Path('events').open('a') as log:
    print(' '.join(args), file=log)
case = os.environ['CASE']
tests = ['WelcomeTests/testWelcome', 'ReaderTests/testA', 'ReaderTests/testB', 'LinkEntryTests/testAddressPanelAccessibility',
         'LibraryTests/testLibraryAndContinueReadingAccessibility',
         'WelcomeTests/testWelcomeAccessibility', 'WelcomeTests/testWelcomeAccessibilityWhileHoveringOpen']
if 'build-for-testing' in args:
    products = Path(option('-derivedDataPath')) / 'Build/Products'
    products.mkdir(parents=True, exist_ok=True)
    (products/'Unbound_Ordinary_local.xctestrun').touch()
    if case == 'ambiguous':
        (products/'Unbound_Ordinary_other.xctestrun').touch()
elif '-enumerate-tests' in args:
    Path(option('-test-enumeration-output-path')).write_text(
        'Plan Ordinary\\n' + '\\n'.join('\\tUnboundUITests/'+t+'()' for t in tests))
elif 'test-without-building' in args or 'test' in args:
    if 'test-without-building' in args:
        assert Path(option('-xctestrun')).is_file()
    only = [a.split('/', 1)[1] for a in args if a.startswith('-only-testing:UnboundUITests/')]
    skip = [a.split('/', 1)[1] for a in args if a.startswith('-skip-testing:UnboundUITests/')]
    selected = [t for t in tests if t not in skip and
                (not only or t in only or t.split('/')[0] in only)]
    if case == 'failure' and 'ReaderTests/testA' in selected:
        sys.exit(65)
    if case == 'missing':
        selected = selected[:-1]
    result = 'Skipped' if case == 'skip' else 'Passed'
    Path(option('-resultBundlePath')).write_text(json.dumps({'testNodes': [
        {'nodeType':'Test Case', 'nodeIdentifier':t+'()', 'result':result} for t in selected]}))
elif 'xcresulttool' in args:
    print(Path(option('--path')).read_text())
else:
    sys.exit(3)
""")
        xcode.chmod(0o700)
        (self.root / "xcrun").symlink_to(xcode)

    def verify(self, *selection, case="normal"):
        env = dict(os.environ, PATH=str(self.root) + ":" + os.environ["PATH"],
                   LOCK_DIR=str(self.root), CASE=case)
        return subprocess.run([self.root / "scripts/verify", "ui", *selection],
                              capture_output=True, timeout=10, env=env)

    def test_build_once_for_ordinary_then_audits(self):
        result = self.verify()
        self.assertEqual(result.returncode, 0, result.stderr)
        events = (self.root / "events").read_text().splitlines()
        builds = [e for e in events if "build-for-testing" in e]
        self.assertEqual(len(builds), 1)
        self.assertIn(" -configuration UITest ", builds[0])
        stages = [e for e in events if 'test-without-building' in e and '-enumerate-tests' not in e]
        self.assertEqual(len(stages), 2)
        self.assertIn("-skip-testing:", stages[0])
        self.assertIn("-only-testing:", stages[1])
        library = "UnboundUITests/LibraryTests/testLibraryAndContinueReadingAccessibility"
        self.assertIn("-skip-testing:" + library, stages[0])
        self.assertIn("-only-testing:" + library, stages[1])
        self.assertEqual(len({s.split('-xctestrun ')[1].split()[0] for s in stages}), 1)

    def test_failed_ordinary_stage_still_runs_audits_and_fails(self):
        self.assertNotEqual(self.verify(case="failure").returncode, 0)
        self.assertIn("-only-testing:UnboundUITests/WelcomeTests/", (self.root / "events").read_text())

    def test_incomplete_or_ambiguous_evidence_is_never_green(self):
        for case in ("missing", "ambiguous", "skip"):
            self.assertNotEqual(self.verify(case=case).returncode, 0)
            shutil.rmtree(self.root / ".build")
        self.assertNotEqual(self.verify("UnknownTests").returncode, 0)
        self.assertNotEqual(self.verify("-skip-testing:OtherTests").returncode, 0)

    def test_single_method_needs_only_one_xcodebuild_action(self):
        self.assertEqual(self.verify("ReaderTests/testA").returncode, 0)
        events = (self.root / "events").read_text().splitlines()
        actions = [e for e in events if 'xcresulttool' not in e]
        self.assertEqual(len(actions), 1)
        self.assertIn(" -configuration UITest ", actions[0])
        self.assertNotEqual(self.verify("ReaderTests/testMissing").returncode, 0)

    def test_focused_selection(self):
        for selection in ("ReaderTests", "ReaderTests/testB", "WelcomeTests"):
            self.assertEqual(self.verify(selection).returncode, 0)


if __name__ == "__main__":
    unittest.main()
