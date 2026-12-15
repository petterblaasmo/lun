#!/usr/bin/env python3
"""The app the probes open is an app of its own to macOS, in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/dev_copy_apart.py`.
A copy of Lun built here used to have Lun's own identifier and its claim on
http and https, so macOS took each copy it had seen opened for the browser:
a link clicked in another app could go to a hidden test run instead of the
Lun in Applications. No window is shown.

Checked: build/Lun.app has the dev identifier and claims no scheme, kind of
file or Handoff; opened hidden, in a world of its own, it runs as a test run
in that world; and what Launch Services then knows of it is that
identifier, with nothing bound to http, https or mailto.
"""

import plistlib
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import copy_apart  # noqa: E402

OWN, DEV = copy_apart.OWN, copy_apart.DEV
APP = Path(__file__).resolve().parents[1] / "build" / "Lun.app"
LSREGISTER = ("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework"
              "/Support/lsregister")


def known(app):
    """What Launch Services has of the app at `app`: its identifier, and
    the schemes bound to it."""
    dump = subprocess.run([LSREGISTER, "-dump"], capture_output=True, text=True, errors="replace").stdout
    ident, schemes, mine = None, [], False
    for line in dump.splitlines():
        if line.startswith("path:"):
            mine = line.split(":", 1)[1].strip().rsplit(" (", 1)[0] == str(app)
        elif mine and line.startswith("identifier:"):
            ident = line.split(":", 1)[1].strip().split(" ")[0]
        elif mine and line.startswith("bindings:"):
            schemes += [b.strip() for b in line.split(":", 1)[1].split(",") if b.strip().endswith(":")]
    return ident, schemes


def main():
    passed = failed = 0

    def ok(name, cond, extra=""):
        nonlocal passed, failed
        if cond:
            passed += 1
            print("  ok  ", name)
        else:
            failed += 1
            print("  FAIL", name, extra)

    info = plistlib.loads((APP / "Contents" / "Info.plist").read_bytes())
    ident = info.get("CFBundleIdentifier")
    ok("the build has the dev identifier, not Lun's own", ident == DEV, ident)
    for key in ("CFBundleURLTypes", "CFBundleDocumentTypes", "UTExportedTypeDeclarations", "NSUserActivityTypes"):
        ok(f"it has no {key}", key not in info)
    ok("it is named for its feature", info.get("LSHasLocalizedDisplayName") is True)
    if ident == OWN:
        # Not opened: that is the harm this probe is here to rule out.
        print("  (not opened: a copy of the real Lun takes its links)")
        print(f"{passed} passed, {failed} failed")
        return 1

    import split_view as sv
    sv.use("dev-copy-apart")
    sv.setup()
    sv.launch()
    try:
        ok("opened hidden in a world of its own, it answers there", "tabs" in sv.sp("state"))
        time.sleep(1)
        seen, schemes = known(APP)
        ok("Launch Services knows it by the dev identifier", seen == DEV, seen)
        claimed = [s for s in schemes if s in ("http:", "https:", "mailto:")]
        ok("with nothing bound to http, https or mailto", not claimed, claimed)
    finally:
        sv.finish()
    print(f"{passed} passed, {failed} failed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
