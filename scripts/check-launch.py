"""Launch only the isolated UITest build. Never forward the app's output."""
from pathlib import Path
import plistlib
import signal
import subprocess
import time

CONTENTS = Path(".build/DerivedData/Build/Products/UITest/Unbound.app/Contents")
interrupted = False


def interrupt(signum, frame):
    # Don't raise between spawning the child and acquiring its process handle.
    global interrupted
    interrupted = True


def check_launch(contents=CONTENTS):
    info = plistlib.loads((contents / "Info.plist").read_bytes())
    if info.get("CFBundleIdentifier") != "com.holmgr.Unbound.UIFixture":
        raise SystemExit("Wrong bundle identifier for launch check")
    signals = (signal.SIGINT, signal.SIGTERM, signal.SIGHUP)
    previous = {sig: signal.signal(sig, interrupt) for sig in signals}
    try:
        monitor(contents)
    finally:
        for sig, handler in previous.items():
            signal.signal(sig, handler)


def monitor(contents):
    app = subprocess.Popen(
        [contents / "MacOS/Unbound", "-ApplePersistenceIgnoreState", "YES",
         "-NSApplicationCrashOnExceptions", "YES"],
        stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        deadline = time.monotonic() + 15
        while not interrupted and app.poll() is None and time.monotonic() < deadline:
            time.sleep(0.1)
        if app.poll() is not None:
            raise SystemExit(f"UITest app exited during launch with status {app.returncode}")
    finally:
        if app.poll() is None:
            app.terminate()
            try:
                app.wait(timeout=2)
            except subprocess.TimeoutExpired:
                app.kill()
                app.wait()
    if interrupted:
        raise SystemExit("Launch check interrupted")
    print("UITest app survived launch for 15 seconds.")


if __name__ == "__main__":
    check_launch()
