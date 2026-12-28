#!/usr/bin/env python3
"""A disk with no room left, for real, in a hidden probe (SavingLine.swift).

Build first (`./build.sh`), then
`/usr/bin/lockf -t 3000 /tmp/lun-probe.lock /usr/bin/python3 Tests/disk_full.py [PICTURES]`.
The world's folder is a small APFS disk image of its own, not shown in the
Finder: filled up, a tab opened after that isn't saved, yesterday's session
file stays whole with nothing half-written beside it, and the line comes at
the foot of the window once a second try has failed; with room again the
tabs are saved and the line goes, with nobody doing anything. While it is
full Quit says what it would lose, and a space deleted stays, since the copy
it would be brought back from can't be written. With a folder
named, the window is pictured there in both looks: room-*.png before, and
disk-full-*.png with the line up.
"""
import errno
import json
import os
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("disk-full")
PICTURES = sys.argv[1] if len(sys.argv) > 1 else None
SCRATCH = tempfile.mkdtemp(prefix="lun-disk-full-")
IMAGE = f"{SCRATCH}/disk.dmg"
FILLER = f"{sv.SUPPORT}/filler"


def attach():
    os.makedirs(sv.SUPPORT, exist_ok=True)
    subprocess.run(["hdiutil", "create", "-quiet", "-size", "24m", "-fs", "APFS", "-volname", "Lun disk full", IMAGE], check=True)
    subprocess.run(["hdiutil", "attach", "-quiet", "-nobrowse", "-mountpoint", sv.SUPPORT, IMAGE], check=True)


def detach():
    for _ in range(10):
        if not os.path.ismount(sv.SUPPORT): break
        if subprocess.run(["hdiutil", "detach", "-quiet", sv.SUPPORT]).returncode == 0: break
        time.sleep(1)
    else:
        subprocess.run(["hdiutil", "detach", "-quiet", "-force", sv.SUPPORT])
    subprocess.run(["rm", "-rf", SCRATCH])


def fill():
    """To the last block: bigger pieces first, then small ones."""
    with open(FILLER, "ab", buffering=0) as f:
        for piece in (1 << 20, 1 << 16, 1 << 12, 1 << 12):
            try:
                while True: f.write(b"\0" * piece)
            except OSError as e:
                if e.errno != errno.ENOSPC: raise


def full():
    """Full and kept so: what Lun frees is filled again at once."""
    stop = threading.Event()

    def keep():
        while not stop.is_set():
            try: fill()
            except OSError: pass
            time.sleep(0.05)
    fill()
    filling = threading.Thread(target=keep, daemon=True)
    filling.start()
    time.sleep(1)

    def free():
        stop.set()
        filling.join()
        os.remove(FILLER)
    return free


def loses(): return sv.cmd({"do": "probe", "quit": True})["quitLoses"]
def spaces(**request): return [s["name"] for s in sv.cmd({"do": "space", "window": 1, **request})["spaces"]]


def urls():
    try: return [t["url"] for t in sv.session()["tabs"]]
    except (OSError, ValueError) as e: return repr(e)


def line(): return sv.cmd({"do": "probe"})["cantSave"]
def leftovers(): return [n for n in os.listdir(sv.SUPPORT) if n.endswith(".writing")]


def until(what, seconds):
    end = time.time() + seconds
    while time.time() < end:
        if what(): return True
        time.sleep(0.25)
    return False


def picture(name):
    if not PICTURES: return
    os.makedirs(PICTURES, exist_ok=True)
    for look in ("light", "dark"):
        sv.cmd({"do": "ui", "look": look}); time.sleep(1.2)
        sv.cmd({"do": "picture", "path": f"{PICTURES}/{name}-{look}.png"})


t = sv.T()
try:
    sv.setup(spaces=True, sidebar=True)
    attach()
    sv.launch()
    sv.page("before")
    sv.sp("save")
    t.ok("saved while there is room", f"{sv.BASE}/before" in urls(), urls())
    picture("room")

    fill()
    kept = open(f"{sv.SUPPORT}/session.json", "rb").read()
    sv.page("after")
    sv.sp("save")
    t.ok("one save that fails says nothing", line() == "", line())
    t.ok("the line comes once the next try has failed", until(line, 25))
    t.ok("and says why", line() == "Lun can't save: the disk is full", line())
    t.ok("the old session is there, whole", open(f"{sv.SUPPORT}/session.json", "rb").read() == kept)
    t.ok("nothing half-written beside it", leftovers() == [], leftovers())
    t.ok("Quit says what it would lose", "disk is full" in loses() and "tabs" in loses(), loses())
    picture("disk-full")

    os.remove(FILLER)
    t.ok("with room, saved with nobody doing anything", until(lambda: f"{sv.BASE}/after" in urls(), 60), urls())
    t.ok("and the line has gone", until(lambda: line() == "", 5), line())
    t.ok("nothing half-written beside it now either", leftovers() == [], leftovers())
    t.ok("Quit has nothing to say", loses() == "", loses())

    spaces(action="new", name="Work"); time.sleep(0.6)
    sv.page("kept")
    free = full()
    spaces(action="delete"); time.sleep(1)
    t.ok("a space whose copy can't be written isn't deleted", "Work" in spaces(), spaces())
    free()
    t.ok("saved again with room", until(lambda: loses() == "", 60), loses())
    spaces(action="delete"); time.sleep(1)
    t.ok("with room it is", "Work" not in spaces(), spaces())
    t.ok("and is kept", len(os.listdir(f"{sv.SUPPORT}/Backups/deleted")) == 1)
finally:
    sv.quit()
    time.sleep(0.5)
    detach()
    sv.wipe()
t.done()
sys.exit(1 if t.failed else 0)
