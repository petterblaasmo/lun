#!/usr/bin/env python3
"""Move Folder to Space (#1471), in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/folder_to_space.py`.

A pinned folder's menu › Move Folder to Space (Bench "tospace" with
"folder" runs what the menu item runs) takes the folder, the folder inside
it and their pins into the other space, where it is the same folder, folded
as it was, after that space's own folder. The space it left keeps its other
pin and tab, with the tab in front. The space it went to has the folders and
the pins in its files, so they are still there after ⌘Q and a relaunch.

Nothing here makes, shows or brings forward a window.
"""
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("folder-to-space")


def pf(**f): return sv.cmd({"do": "pinfolder", **f})


def space(**f): return sv.cmd({"do": "space", **f})


def shape(st):
    """Each folder's name, parent and folded state; each pin's folder."""
    folders = [(f["name"], f["parent"], f["collapsed"]) for f in st.get("folders") or []]
    return folders, sorted((o[1], o[2]) for o in st.get("order") or [])


def main():
    t = sv.T()
    try:
        sv.setup(spaces=True, sidebar=True)
        sv.launch()
        space(action="new", name="Two")
        # Two's own folder, which the one moved there lands after.
        space(action="go", index=2); time.sleep(0.6)
        pf(action="on")
        pf(action="new", name="Theirs")
        space(action="go", index=1); time.sleep(0.6)
        pf(action="on")
        a, b, c, keep = (sv.page(n) for n in ("alpha", "beta", "gamma", "kept"))
        stay = sv.page("stays")
        for id in (a, b, c, keep): pf(action="pin", id=id)
        pf(action="new", name="Work", id=a)
        pf(action="new", name="Inner", **{"in": "Work"})
        pf(action="move", id=b, folder="Work")
        pf(action="move", id=c, folder="Inner")
        pf(action="fold", name="Work")
        # The page on screen inside the folder: it goes with it.
        sv.sp("select", id=b); time.sleep(0.3)
        r = sv.cmd({"do": "tospace", "folder": "Work", "index": 2}); time.sleep(0.8)
        here = pf(action="state")
        st = sv.sp("state")
        t.ok("both folders left this space", here.get("folders") == [], here.get("folders"))
        t.ok("their pins went with them, the other pin stayed",
             not {a, b, c} & set(r["tabs"]) and keep in r["tabs"], r)
        t.ok("a page that stayed is in front", st["activeID"] not in (a, b, c), st["activeID"])
        space(action="go", index=2); time.sleep(0.8)
        there = pf(action="state")
        want = ([("Theirs", None, False), ("Work", None, True), ("Inner", "Work", False)],
                [("alpha", "Work"), ("beta", "Work"), ("gamma", "Inner")])
        print("  there:", shape(there))
        t.ok("there: the same folders, folded as they were, after Theirs, the pins in them",
             shape(there) == want, shape(there))
        t.ok("there: pins.json keeps each pin's folder",
             sorted(map(tuple, there.get("saved") or [])) == [("alpha", "Work"), ("beta", "Work"), ("gamma", "Inner")],
             there.get("saved"))
        sv.quit(); time.sleep(1); sv.launch(); time.sleep(1)
        space(action="go", index=2); time.sleep(0.8)
        again = pf(action="state")
        t.ok("after a relaunch, still there", shape(again) == want, shape(again))
        space(action="go", index=1); time.sleep(0.8)
        back = pf(action="state")
        t.ok("…and not back in the first space", back.get("folders") == []
             and [o[1] for o in back.get("order") or []] == ["kept"], back.get("order"))
    finally:
        t.done()
        sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
