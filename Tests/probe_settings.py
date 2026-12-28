"""A probe's settings, gone for good.

`defaults delete` empties a world's settings and leaves the file: 42 bytes in
~/Library/Preferences that say nothing, 2,400 of them on 28 Dec 2026. So the
file goes after it, by its whole name.

It can come back. macOS's settings service writes a file again only so often,
some ten seconds after the time before, and what Lun set as it quit has it
write the emptied settings after the file is gone. So they are looked at once
more, half a minute after the probe, by a process of its own: nobody waits for
it. With __CFPREFERENCES_AVOID_DAEMON=1 there is no service to write anything.
"""

import atexit
import os
import plistlib
import subprocess
import sys
import time
from pathlib import Path

OWN = "com.lunbrowser.lun"
# The Lun somebody uses, and Lun Dev's own: never a probe's to remove.
SOMEBODYS = {OWN, f"{OWN}.dev"}
FOLDER = Path.home() / "Library" / "Preferences"
LATER = 30
forgotten = set()


def file(domain) -> Path:
    """The one file `domain` is kept in. Stops at a name that isn't a test's."""
    if domain in SOMEBODYS or not domain.startswith(OWN + ".") or "/" in domain:
        raise ValueError(f"{domain!r} isn't a probe's settings")
    return FOLDER / f"{domain}.plist"


def forget(*domains) -> None:
    """Each domain's settings and its file gone. The Lun that had them open
    has quit: it would write them again."""
    for domain in domains:
        path = file(domain)
        subprocess.run(["defaults", "delete", domain], capture_output=True)
        path.unlink(missing_ok=True)
        if not forgotten: atexit.register(look_again)
        forgotten.add(domain)


def tidy(domain) -> None:
    """The file gone if it says nothing. One with settings in it is another
    run's of the same world, begun since."""
    path = file(domain)
    try:
        if plistlib.loads(path.read_bytes()) == {}: path.unlink()
    except (OSError, ValueError, plistlib.InvalidFileException):
        pass


def look_again() -> None:
    if os.environ.get("__CFPREFERENCES_AVOID_DAEMON"): return
    # Nothing of this run's held on to: neither its place in a line
    # (lockf) nor whoever reads what it prints.
    subprocess.Popen([sys.executable, "-I", __file__, *sorted(forgotten)], start_new_session=True, close_fds=True,
                     stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


if __name__ == "__main__":
    time.sleep(LATER)
    for name in sys.argv[1:]: tidy(name)
