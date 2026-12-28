#!/usr/bin/env python3
"""Keep as Folder, in a tab group's menu, in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/keep_as_folder.py`.
It uses the split suite's harness: started hidden in a world of its own, no
window shown or brought forward, everything removed afterwards.

Three pages in a coloured group, one of them asleep, and one outside it. Each
open page is marked with a word of its own in its script's memory, which a
reload would lose. Kept as a folder, the three are pinned rows in it in their
order, the page in front still in front, the marks still there and the one
asleep still asleep; one ⌘Z has the group back, colour and all, the marks
with it. Kept again and Lun started again, the folder is there with its pages.
KeepAsFolderTests has groups in groups, pairs and what can't be a pin.

LUN_APP=<path to a Lun.app> runs it against another build.
"""
import os
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("keep-as-folder")
if os.environ.get("LUN_APP"):
    sv.APP = os.environ["LUN_APP"]


def lines():
    return [(kind, depth, title) for kind, depth, title, _ in sv.cmd({"do": "pinfolder"})["lines"]]


def groups():
    return [(g["name"], g["colour"], g["tabs"]) for g in sv.cmd({"do": "group"})["groups"]]


def marks(*ids):
    return [sv.ev(id, "window.marked || 'loaded again'") for id in ids]


def asleep(id):
    return next(x["asleep"] for x in sv.sp("state")["tabs"] if x["id"] == id)


def main():
    t = sv.T()
    try:
        sv.setup(sidebar=True, **{"tabs.groups": True}); sv.launch()
        sv.cmd({"do": "pinfolder", "action": "on"})
        out, a, b, c = (sv.page(n) for n in ("out", "a", "b", "c"))
        sv.cmd({"do": "group", "id": a, "new": True, "name": "Trip"})
        for id in (b, c): sv.cmd({"do": "group", "id": id, "name": "Trip"})
        sv.cmd({"do": "group", "colour": 3, "name": "Trip"})
        sv.sp("select", id=b); time.sleep(0.5)
        for id in (a, b): sv.ev(id, f"window.marked = '{id}'")
        sv.cmd({"do": "sleep", "id": c}); time.sleep(0.5)
        before = sv.sp("state")
        had = groups()
        t.ok("a coloured group of three, one asleep", had == [("Trip", 3, [a, b, c])] and asleep(c), (had, asleep(c)))

        sv.cmd({"do": "group", "keep": True, "name": "Trip"}); time.sleep(1)
        want = [("folder", 0, "Trip"), ("pin", 1, "a"), ("pin", 1, "b"), ("pin", 1, "c")]
        t.ok("kept: a folder of its name, its pages in their order", lines() == want, lines())
        st = sv.sp("state")
        t.ok("the group is gone, the tab outside it stays", groups() == [] and out in sv.order(st), groups())
        t.ok("the same tabs, the one in front still in front", set(sv.order(st)) == set(sv.order(before))
             and st["activeID"] == b, (sv.order(st), st["activeID"]))
        t.ok("no page was loaded again", marks(a, b) == [a, b] and asleep(c), (marks(a, b), asleep(c)))

        t.ok("⌘Z can undo it", sv.cmd({"do": "picked"})["canUndo"])
        sv.cmd({"do": "picked", "action": "undo"}); time.sleep(1)
        t.ok("undone: the group again, its colour too", groups() == had and lines() == [], (groups(), lines()))
        st = sv.sp("state")
        t.ok("the row as it was", sv.order(st) == sv.order(before) and st["activeID"] == b, (sv.order(st), sv.order(before)))
        t.ok("and still no page loaded again", marks(a, b) == [a, b] and asleep(c), (marks(a, b), asleep(c)))

        sv.cmd({"do": "group", "keep": True, "name": "Trip"}); time.sleep(1.5)
        sv.quit(); sv.launch()
        t.ok("a relaunch has the folder and its pages", lines() == want and groups() == [], (lines(), groups()))
    finally:
        t.done(); sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
