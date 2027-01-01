"""Offline P3 experiment. Never accepts a document, destination or profile argument."""
import base64
from contextlib import contextmanager
import hashlib
import os
from pathlib import Path
import resource
import secrets
import select
import signal
import stat
import subprocess
import sys
import tempfile
import time

HERE = Path(__file__).resolve().parent
# Narrower fixture access than a normal process. No Powerbox or App Sandbox claim.
SYSTEM = """(version 1)
(deny default (with no-log))
(import "system.sb")
(deny network* (with no-log))
(allow process-exec file-read* file-map-executable (literal (param "TOOL")))"""
POLICY = SYSTEM + '\n(allow file-read* file-write* (literal (param "STAGE")))'


def require(ok, category):
    if not ok:
        raise SystemExit("FAIL " + category)


def manual(marker):
    """One-page PDF with an independent xref table and a visible synthetic passage."""
    stream = b"BT /F 12 Tf 12 100 Td (" + marker + b") Tj ET\n"
    objects = [
        b"<< /Type /Catalog /Pages 2 0 R >>",
        b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 400 200] /Contents 4 0 R "
        b"/Resources << /Font << /F 5 0 R >> >> >>",
        b"<< /Length %d >>\nstream\n" % len(stream) + stream + b"endstream",
        b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
    ]
    pdf = b"%PDF-1.4\n%\xff\xfe\xfd\xfc\n%" + marker + b"\n"
    xref = b"xref\n0 6\n0000000000 65535 f \n"
    for number, body in enumerate(objects, 1):
        xref += b"%010d 00000 n \n" % len(pdf)
        pdf += b"%d 0 obj\n" % number + body + b"\nendobj\n"
    return pdf + xref + b"trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n" % len(pdf)


def create(path, data):
    with os.fdopen(os.open(path, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600), "wb") as file:
        file.write(data)
    return path.stat()


def encoded(data):
    return base64.b64encode(data) + b"\n"


def expected_edition(revision, pdf):
    return encoded(hashlib.sha256(bytes([revision]) + pdf).digest())


def seal(tool, root, pdf, key):
    # A separate fixture generator, without access to the body, stage or destination.
    result = subprocess.run(["/usr/bin/sandbox-exec", "-D", f"TOOL={tool}", "-p", SYSTEM, tool, "seal"],
                            input=encoded(key) + encoded(pdf), cwd=root, env={"HOME": str(root), "TMPDIR": str(root)},
                            capture_output=True, timeout=5)
    require(result.returncode == 0 and len(result.stdout) == len(pdf) + 28, "seal fixture")
    return result.stdout


def unchanged(path, original, expected):
    current = path.lstat()
    require(os.path.samestat(original, current) and original.st_mtime_ns == current.st_mtime_ns
            and stat.S_IMODE(current.st_mode) == 0o600 and path.read_bytes() == expected, "changed input")


def receive(child):
    # A pipe read can split the payload from its newline. Force short reads in every trial.
    deadline = time.monotonic() + 5
    data = b""
    while not data.endswith(b"\n"):
        remaining = max(0, deadline - time.monotonic())
        require(select.select([child.stdout], [], [], remaining)[0], "worker timeout")
        part = os.read(child.stdout.fileno(), 4)
        require(part and len(data) + len(part) <= 64, "incomplete or oversized event")
        data += part
    return data[:-1]


@contextmanager
def worker(tool, case, root, target):
    body = root / ("approved" if case.startswith("private") else "body")
    params = dict(TOOL=tool, BODY=body, STAGE=root / "stage", FILE=target)
    args = ["/usr/bin/sandbox-exec"]
    for key, value in params.items():
        args.extend(["-D", f"{key}={value}"])
    policy = POLICY
    if case == "compareDenied":
        policy = SYSTEM
    elif case == "compare":
        policy = SYSTEM + '\n(allow file-read* (literal (param "FILE")))'
    else:
        if case != "privateNoRead":
            policy += '\n(allow file-read* (literal (param "BODY")))'
        if case not in ("source", "denied"):
            policy += '\n(allow file-read* file-write* (literal (param "FILE")))'
        if case != "privateOffline":
            policy += '\n(allow mach-lookup (global-name "com.apple.FileCoordination"))'
    args.extend(["-p", policy, tool, case])
    with subprocess.Popen(args, cwd=root, env={"HOME": str(root), "TMPDIR": str(root)},
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          stderr=subprocess.DEVNULL, bufsize=0) as child:
        try:
            yield child
            require(child.stdout.read(1) == b"", "unexpected diagnostic")
        finally:
            if child.poll() is None:
                child.kill()


def trial(tool, case, expected):
    with tempfile.TemporaryDirectory() as name:
        root = Path(name).resolve()
        folder = root / "selected"
        folder.mkdir()
        target, source = folder / "Copy.pdf", root / "body"
        a, b = [manual(secrets.token_hex(16).encode()) for _ in range(2)]
        displayed = b if case == "current" else a
        stored = b if case == "wrong" else displayed
        original = create(source, stored)
        competitor = folder / "copy.PDF" if case == "case" else target
        if case in ("existing", "case"):
            before = create(competitor, b)
            if case == "case" and not target.exists():
                expected = b"matches"  # Distinct names on a case-sensitive volume.
        if case == "symlink":
            target.symlink_to(source)
        with worker(tool, case, root, target) as child:
            child.stdin.write(expected_edition(int(case == "current"), displayed))
            if case != "wrong":
                require(receive(child) == b"publish", case)
                require(not (root / "stage").exists(), "named staging")
                if case == "late":
                    before = create(target, b)
                if case == "alias":
                    os.link(source, target)
                child.stdin.write(b"go\n")
            require(receive(child) == expected and child.wait(timeout=5) == 0, case)
        unchanged(source, original, stored)
        require(not (folder / "sibling").exists() and not (root / "stage").exists(), "extra file")
        if expected == b"matches":
            require(target.read_bytes() == displayed and not target.samefile(source), "wrong revision")
        elif case in ("denied", "source", "wrong"):
            require(not target.exists(), "unexpected publication")
        elif case == "symlink":
            require(target.is_symlink() and target.samefile(source), "followed link")
        elif case == "alias":
            require(target.samefile(source), "replaced hard link")
        if case in ("existing", "case", "late"):
            require(os.path.samestat(before, competitor.stat()) and competitor.read_bytes() == b,
                    "changed competing file")


# Boundaries in order, independently of the worker. SIGKILL never runs a Swift defer.
BEFORE = ("selection", "review", "openBody", "opened", "created", "firstWrite", "firstWritten",
          "secondWrite", "secondWritten", "verifyStage", "stageVerified", "publish")
AFTER = ("cloned", "published", "verifyCopy", "copyVerified", "complete")


def inspect(root, markers, copies):
    files = set(root.rglob("*"))
    allowed = {root / "selected", root / "body"} | set(copies)
    require(files == allowed and not any(p.is_symlink() for p in files), "unexpected path")
    data = (root / "body").read_bytes()
    require(data and all(token not in data for token in (*markers, b"%PDF-")), "plaintext")
    for path, data_expected in copies.items():
        require(path.read_bytes() == data_expected, "partial or wrong output")
    return data


def private_trial(tool, stop=None, action="go", case="private", outcome=None):
    with tempfile.TemporaryDirectory() as name:
        root = Path(name).resolve()
        target, source = root / "selected" / "Copy.pdf", root / "body"
        target.parent.mkdir()
        markers = [secrets.token_hex(16).encode() for _ in range(2)]
        a, b = map(manual, markers)
        displayed = b if case == "privateCurrent" else a
        key = secrets.token_bytes(32)
        sealed = seal(tool, root, b if case == "privateWrong" else displayed, key)
        original = create(source, sealed)
        approved = False
        copies = {}
        observer = None
        with worker(tool, case, root, target) as child:
            for step in BEFORE + AFTER:
                require(receive(child) == step.encode(), "missing boundary " + step)
                published = step in AFTER
                if step == "created":
                    copies[root / "stage"] = b""
                    if case == "privateObserved":
                        observer = (root / "stage").open("rb")
                else:
                    copies.pop(root / "stage", None)
                if published:
                    copies[target] = displayed
                require(inspect(root, markers, copies) == sealed, "body changed")
                if step == stop and action == "kill":
                    child.kill()
                    require(child.wait(timeout=5) == -signal.SIGKILL, "expected termination")
                    break
                if step == stop:
                    if case == "privateRevoked":
                        target.parent.chmod(0o500)
                    if case in ("privateMoved", "privateReplaced", "privateSwapped"):
                        moved = target.with_name("retained")
                        os.link(target, moved)
                        target.unlink()  # Simulated external actor, only in this throwaway directory.
                        copies[moved] = copies.pop(target)
                    if case in ("privateLate", "privateReplaced", "privateSwapped"):
                        copies[target] = displayed if case == "privateSwapped" else b"competing file"
                        create(target, copies[target])
                reply = action if step == stop else ("approve" if step == "review" else "go")
                response = reply.encode() + b"\n"
                if step == "review":
                    approved = reply == "approve"
                if step == "openBody" and reply == "go":
                    require(approved, "premature body access")
                    access = root / "approved"
                    os.link(source, access)
                    copies[access] = sealed
                    response += encoded(key) + expected_edition(int(case == "privateCurrent"), displayed)
                child.stdin.write(response)
                if (step == stop and outcome != b"matches") or step == "complete":
                    expected = b"matches" if not stop else (b"unconfirmed" if published else b"stopped")
                    require(receive(child) == (outcome or expected) and child.wait(timeout=5) == 0,
                            "decision " + case + " " + action)
                    break
        if observer:
            with observer:
                require(observer.read() == displayed[:len(displayed) // 2], "observer missed first write")
        unchanged(source, original, sealed)
        require(inspect(root, markers, copies) == sealed, "recovery changed source")
        if (action == "kill" and stop in ("publish", "published")) or case in (
                "privateMoved", "privateReplaced", "privateSwapped"):
            # The harness represents a freshly authorized owner supplying the expected fixture.
            # A matching file today does not prove which actor created it.
            for mode in ("compareDenied", "compare"):
                with worker(tool, mode, root, target) as reader:
                    authorize_reader(reader, displayed, int(case == "privateCurrent"))
                    same = mode == "compare" and copies.get(target) == displayed
                    if same:
                        require(receive(reader) == b"compared", "fresh read barrier")
                        reader.stdin.write(b"go\n")
                    require(receive(reader) == (b"matches" if same else b"unconfirmed")
                            and reader.wait(timeout=5) == 0, "fresh comparison " + mode)
            require(inspect(root, markers, copies) == sealed, "comparison changed fixture")


def authorize_reader(reader, expected, revision=0):
    reader.stdin.write(f"{revision}\n".encode())
    require(receive(reader) == b"review", "missing recovery review")
    reader.stdin.write(b"approve\n")
    require(receive(reader) == b"recover", "missing recovery authorization")
    reader.stdin.write(b"go\n" + expected_edition(revision, expected))
    require(receive(reader) == b"openCopy", "missing recovery recheck")
    reader.stdin.write(b"go\n")


def recovery_controls(tool):
    with tempfile.TemporaryDirectory() as name:
        root = Path(name).resolve()
        target = root / "selected" / "Copy.pdf"
        target.parent.mkdir()
        pdf = manual(secrets.token_hex(16).encode())
        original = create(target, pdf)
        for step, action in [("review", "go"), ("recover", "provider"), ("recover", "otherWindow"),
                             ("recover", "redirected"), ("recover", "changedRevision"),
                             ("recover", "restricted"), ("recover", "reauthorized"),
                             ("openCopy", "wrongDigest"), ("openCopy", "lock"),
                             ("compared", "lock"), ("compared", "cancel")]:
            with worker(tool, "compare", root, target) as reader:
                reader.stdin.write(b"0\n")
                for event in ("review", "recover", "openCopy", "compared"):
                    require(receive(reader) == event.encode(), "recovery " + event)
                    response = b"approve\n" if event == "review" else b"go\n"
                    if event == step and action != "wrongDigest":
                        response = action.encode() + b"\n"
                    elif event == "recover":
                        response += expected_edition(int(action == "wrongDigest"), pdf)
                    reader.stdin.write(response)
                    if event == step:
                        break
                require(receive(reader) == b"unconfirmed" and reader.wait(timeout=5) == 0,
                        "recovery refusal " + action)
            unchanged(target, original, pdf)
        print("PASS 11 recovery refusals with the destination intact")


def fresh_race(tool):
    with tempfile.TemporaryDirectory() as name:
        root = Path(name).resolve()
        target = root / "selected" / "Copy.pdf"
        target.parent.mkdir()
        expected = manual(secrets.token_hex(16).encode())
        original = create(target, expected)
        with worker(tool, "compare", root, target) as reader:
            authorize_reader(reader, expected)
            require(receive(reader) == b"compared", "fresh read barrier")
            retained = target.with_name("retained")
            os.link(target, retained)
            target.unlink()
            replacement = create(target, expected)
            require(not os.path.samestat(original, replacement), "distinct files")
            reader.stdin.write(b"go\n")
            require(receive(reader) == b"unconfirmed" and reader.wait(timeout=5) == 0, "fresh swap")
        require(os.path.samestat(original, retained.stat()) and os.path.samestat(replacement, target.stat())
                and retained.read_bytes() == target.read_bytes() == expected, "changed comparison files")


def interruptions(tool):
    private_trial(tool)
    private_trial(tool, case="privateCurrent")
    for step in BEFORE + AFTER:
        for action in ("lock", "kill", "cancel"):
            private_trial(tool, step, action)
    private_trial(tool, "review", "go")  # A Save click is not disclosure consent.
    private_trial(tool, "selection", "provider")
    for step in ("firstWrite", "publish"):
        private_trial(tool, step, "provider")
        for action in ("reauthorized", "otherWindow", "changedRevision", "restricted", "redirected"):
            private_trial(tool, step, action)
    print("PASS private editions, consent, grant binding and 17 lock, termination and cancellation points")


def disclosure_controls():
    with tempfile.TemporaryDirectory() as name:
        root = Path(name)
        (root / "selected").mkdir()
        marker = secrets.token_bytes(16)
        create(root / "body", marker)
        try:
            inspect(root, [marker], {})
        except SystemExit as problem:
            require(problem.code == "FAIL plaintext", "scanner control")
        else:
            sys.exit("FAIL missed marker")
        # Model storage that observes a newly created file before it is unlinked.
        # A zero link count cannot prove privacy in a provider-controlled directory.
        stage = root / "selected" / "empty"
        with stage.open("xb") as writer, stage.open("rb") as observer:
            stage.unlink()
            require(not stage.exists() and os.fstat(writer.fileno()).st_nlink == 0, "linked control")
            writer.write(marker)
            writer.flush()
            require(observer.read() == marker, "missing staging exposure control")
        print("PASS marker detector and prior observer exposure controls")


def failures(tool):
    for case, stop, outcome in [
        ("privateNoRead", "openBody", b"denied"), ("privateWrong", "openBody", b"mismatch"),
        ("privateOffline", "stageVerified", b"coordination"),
        ("privateLate", "publish", b"collision"), ("privateRevoked", "publish", b"denied"),
        ("privateMoved", "verifyCopy", b"unconfirmed"), ("privateReplaced", "verifyCopy", b"unconfirmed"),
        ("privateSwapped", "verifyCopy", b"unconfirmed"), ("privateSwapped", "complete", b"unconfirmed"),
        ("privateLimit", "secondWrite", b"short"),
        ("privateFull", "secondWrite", b"full"), ("privateCorrupt", "verifyStage", b"mismatch"),
    ]:
        private_trial(tool, stop, case=case, outcome=outcome)
    print("PASS 12 private source, coordination, collision, access, write and verification failures")


def run():
    require(len(sys.argv) == 1, "no arguments accepted")
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    with tempfile.TemporaryDirectory() as build:
        tool = Path(build).resolve() / "Probe"
        flags = ["xcrun", "swiftc", "-swift-version", "6", "-target", "arm64-apple-macosx14.0",
                 "-warnings-as-errors", "-parse-as-library"]
        checks = tool.with_name("PanelChecks")
        for binary, files in [(checks, ["Panel.swift", "PanelChecks.swift"]), (tool, ["Probe.swift"])]:
            command = [*flags, *(HERE / file for file in files), "-o", binary]
            require(subprocess.run(command, capture_output=True, timeout=120).returncode == 0, "build")
        result = subprocess.run(["/usr/bin/sandbox-exec", "-D", f"TOOL={checks}", "-p", SYSTEM, checks],
                                env={"HOME": build, "TMPDIR": build}, cwd=build, capture_output=True, timeout=5)
        require(result.returncode == 0, "panel URL restrictions")
        print("PASS panel build and URL restrictions (no interaction)")
        trial(tool, "prior", b"matches")
        trial(tool, "current", b"matches")
        trial(tool, "wrong", b"mismatch")
        for case in ("existing", "case", "late", "alias", "source"):
            trial(tool, case, b"collision")
        trial(tool, "symlink", b"link")
        trial(tool, "denied", b"denied")
        print("PASS 10 ordinary source and publication trials")
        disclosure_controls()
        interruptions(tool)
        failures(tool)
        private_trial(tool, "firstWritten", "lock", case="privateObserved")
        private_trial(tool, "cloned", case="privateSwapped", outcome=b"matches")
        print("LIMIT prior stage reader saw plaintext and a pre-open identical replacement matched")
        private_trial(tool, "published", "kill", case="privateCurrent")
        fresh_race(tool)
        recovery_controls(tool)
        print("PASS 17 fresh comparisons including an identical replacement after reading")


if __name__ == "__main__":
    try:
        run()
    except (OSError, ValueError, subprocess.SubprocessError):
        sys.exit("FAIL isolated runner")
