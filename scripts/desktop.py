"""Serialize access to the ordinary fixture across worktrees in this macOS login."""
import fcntl
import os
from pathlib import Path
import subprocess
import sys


def main():
    mode, command, *args = sys.argv[1:]
    if mode not in ("ui", "launch"):
        return 2
    # Darwin's per-user directory is independent of the checkout and custom TMPDIRs.
    directory = subprocess.check_output(["getconf", "DARWIN_USER_TEMP_DIR"], text=True).strip()
    if not directory:
        sys.exit("UI blocked (missing user temporary directory)")
    lock = os.open(Path(directory) / "com.holmgr.Unbound.UIFixture.lock",
                   os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        print("UI busy (another ordinary fixture owns the desktop)", file=sys.stderr)
        return 75
    if mode == "ui":
        # The app lane checks process survival without sending input or capturing.
        check = Path(__file__).with_name("display.swift")
        if subprocess.run(["swift", check], timeout=30).returncode:
            print("UI blocked (need an awake, unlocked console and active display)", file=sys.stderr)
            return 75
    # Keep the kernel lease through exec, including termination of the owner.
    os.set_inheritable(lock, True)
    os.execvp(command, [command, *args])


if __name__ == "__main__":
    sys.exit(main())
