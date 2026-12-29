"""Offline P3 experiment. Never accepts a document, destination or profile argument."""
import base64
from contextlib import contextmanager
import os
from pathlib import Path
import resource
import secrets
import select
import stat
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
# Narrower fixture access than a normal process. No Powerbox or App Sandbox claim.
POLICY = """(version 1)
(deny default (with no-log))
(import "system.sb")
(deny network* (with no-log))
(allow process-exec file-read* file-map-executable (literal (param "TOOL")))
(allow file-read* file-write* (literal (param "BODY")) (literal (param "STAGE")))
(allow file-read* file-write* (literal (param "FILE")))"""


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
    pdf = b"%PDF-1.4\n%\xff\xfe\xfd\xfc\n"
    xref = b"xref\n0 6\n0000000000 65535 f \n"
    for number, body in enumerate(objects, 1):
        xref += b"%010d 00000 n \n" % len(pdf)
        pdf += b"%d 0 obj\n" % number + body + b"\nendobj\n"
    return pdf + xref + b"trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n" % len(pdf)


def create(path, data):
    with path.open("xb") as file:
        file.write(data)
    return path.stat()


def receive(child):
    require(select.select([child.stdout], [], [], 5)[0], "worker timeout")
    return os.read(child.stdout.fileno(), 64).strip()


@contextmanager
def worker(tool, case, root, target, source, a, b):
    params = dict(TOOL=tool, BODY=source, STAGE=root / "stage",
                  FILE=source if case in ("source", "denied") else target)
    args = ["/usr/bin/sandbox-exec"]
    for key, value in params.items():
        args.extend(["-D", f"{key}={value}"])
    args.extend(["-p", POLICY, tool, case])
    with subprocess.Popen(args, cwd=root, env={"HOME": str(root), "TMPDIR": str(root)},
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          stderr=subprocess.DEVNULL, bufsize=0) as child:
        try:
            child.stdin.write(base64.b64encode(a) + b"\n" + base64.b64encode(b) + b"\n")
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
        competitor = folder / "copy.PDF" if case == "case" else target
        if case in ("existing", "case"):
            before = create(competitor, b)
            if case == "case" and not target.exists():
                expected = b"verified"  # Distinct names on a case-sensitive volume.
        if case == "symlink":
            target.symlink_to(source)
        with worker(tool, case, root, target, source, a, b) as child:
            require(receive(child) == b"publish", case)
            require(not (root / "stage").exists(), "named staging")
            original = source.stat()
            if case == "late":
                before = create(target, b)
            if case == "alias":
                os.link(source, target)
            child.stdin.write(b"go\n")
            require(receive(child) == expected and child.wait(timeout=5) == 0, case)
        require(os.path.samestat(original, source.stat()) and source.read_bytes() == displayed
                and stat.S_IMODE(source.stat().st_mode) == 0o600, "changed input")
        require(not (folder / "sibling").exists() and not (root / "stage").exists(), "extra file")
        if expected == b"verified":
            require(target.read_bytes() == displayed and not target.samefile(source), "wrong revision")
        elif case == "denied" or case == "source":
            require(not target.exists(), "unexpected publication")
        elif case == "symlink":
            require(target.is_symlink() and target.samefile(source), "followed link")
        elif case == "alias":
            require(target.samefile(source), "replaced hard link")
        if case in ("existing", "case", "late"):
            require(os.path.samestat(before, competitor.stat()) and competitor.read_bytes() == b,
                    "changed competing file")


def run():
    require(len(sys.argv) == 1, "no arguments accepted")
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    with tempfile.TemporaryDirectory() as build:
        tool = Path(build).resolve() / "Probe"
        command = ["xcrun", "swiftc", "-swift-version", "6", "-target", "arm64-apple-macosx14.0",
                   "-warnings-as-errors", "-parse-as-library", HERE / "Probe.swift", "-o", tool]
        require(subprocess.run(command, capture_output=True, timeout=120).returncode == 0, "build")
        trial(tool, "prior", b"verified")
        trial(tool, "current", b"verified")
        for case in ("existing", "case", "late", "alias", "source"):
            trial(tool, case, b"collision")
        trial(tool, "symlink", b"link")
        trial(tool, "denied", b"denied")
        print("PASS 9 ordinary publication trials")


if __name__ == "__main__":
    try:
        run()
    except (OSError, ValueError, subprocess.SubprocessError):
        sys.exit("FAIL isolated runner")
