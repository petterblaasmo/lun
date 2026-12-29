#!/usr/bin/env python3
"""An installed.json that doesn't read is set aside, never written over
(#1389), in a hidden probe, without the network.

Build first (`./build.sh`), then
`/usr/bin/python3 Tests/extension_list_set_aside.py`.

The list of installed extensions is read at launch. One that didn't decode
was read as empty, and the next change wrote that over it: every installed
extension gone, with nothing on disk to say which they were. Checked, with
local extensions and a list whose end is cut off:

- the next launch starts without them, and the damaged list is in
  installed.unreadable-<stamp>.json, byte for byte, before and after another
  extension is added, which is in a new installed.json and still there at
  the launch after;
- a list that can't be set aside (its folder takes no changes at launch)
  isn't written over when the folder takes them again and an extension is
  added: it is set aside then, as it was, before the new list is written.
"""
import json
import os
import shutil
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("extension-list-set-aside")
FOLDER = Path(sv.SUPPORT, "Extensions")
LIST = FOLDER / "installed.json"
work = Path(tempfile.mkdtemp(prefix="lun-list-set-aside-"))


def names():
    return sorted(e["name"] for e in sv.cmd({"do": "extensions"})["extensions"])


def add(name):
    folder = work / name
    folder.mkdir(exist_ok=True)
    (folder / "manifest.json").write_text(json.dumps({"manifest_version": 3, "name": name, "version": "1.0"}))
    sv.cmd({"do": "ext-folder", "path": str(folder), "yes": True})
    for _ in range(40):
        if name in names(): break
        time.sleep(0.25)
    time.sleep(0.5)


def started():
    for _ in range(40):
        if sv.cmd({"do": "extensions"})["started"]: break
        time.sleep(0.25)


def listed():
    """What installed.json names, or None when it doesn't read."""
    try: return sorted(e["name"] for e in json.loads(LIST.read_bytes()))
    except (OSError, ValueError): return None


def aside():
    return [p.read_bytes() for p in sorted(FOLDER.glob("installed.unreadable-*.json"))]


def damage():
    """One and Two installed, then their list cut off, as a write that
    stopped short leaves it."""
    sv.setup()
    sv.launch()
    add("One"); add("Two")
    before = listed()
    sv.quit()
    whole = LIST.read_bytes()
    # Only the end is gone: the fields come in any order, and both names
    # have to be in what is left.
    bad = whole[:-2]
    LIST.write_bytes(bad)
    return before, bad


def main():
    t = sv.T()
    try:
        print("a damaged list")
        before, bad = damage()
        t.ok("two extensions were listed", before == ["One", "Two"], before)
        t.ok("the damaged list doesn't read, and names them", listed() is None and b"One" in bad and b"Two" in bad, bad)
        sv.launch(); started()
        t.ok("Lun starts without them", names() == [], names())
        t.ok("the damaged list is set aside at launch", aside() == [bad], [len(b) for b in aside()])
        add("Three")
        t.ok("a change is saved as a new list", listed() == ["Three"], listed())
        t.ok("the damaged list is still on disk, as it was", aside() == [bad], [p.name for p in FOLDER.iterdir()])
        sv.quit()
        sv.launch(); started()
        t.ok("the new list reads at the launch after", names() == ["Three"], names())
        t.ok("nothing more is set aside", aside() == [bad], len(aside()))
        sv.quit()

        print("one that can't be set aside")
        _, bad = damage()
        os.chmod(FOLDER, 0o555)
        sv.launch(); started()
        t.ok("Lun starts, and the list is where it was", names() == [] and LIST.read_bytes() == bad and aside() == [], names())
        os.chmod(FOLDER, 0o755)
        add("Three")
        t.ok("the extension added runs", names() == ["Three"], names())
        t.ok("the damaged list isn't written over: it is set aside as it was",
             aside() == [bad], [p.name for p in FOLDER.iterdir()])
        t.ok("and the new one saved in its place", listed() == ["Three"], listed())
        sv.quit()
        sv.launch(); started()
        t.ok("nothing more is set aside at the launch after", names() == ["Three"] and aside() == [bad], (names(), len(aside())))
    finally:
        if FOLDER.exists(): os.chmod(FOLDER, 0o755)
        sv.finish()
        shutil.rmtree(work, ignore_errors=True)
    return t


if __name__ == "__main__":
    t = main()
    t.done()
    sys.exit(1 if t.failed else 0)
