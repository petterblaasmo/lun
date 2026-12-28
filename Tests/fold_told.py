#!/usr/bin/env python3
"""The first ⌘S ever says what brings the tabs back (#1793), in a hidden
probe.

Build first (`./build.sh`), then `python3 Tests/fold_told.py` from a
worktree. It uses the split suite's harness: started hidden, no window made
or shown, everything removed afterwards. The harness's world is someone who
has been told; this one isn't, until it is.

Checked here, with the tabs beside the page and across the top: the first
⌘S puts them away and says so, for 4 s; the next takes the line down; no
later one says it, in this launch or the next; and a window that opens
folded says nothing. The words with the key moved or cleared are
FoldToldTests'.
"""
import sys
import time

import keyboard
import split_view as sv

sv.use("fold-told")

LINES = {True: "Sidebar hidden. ⌘S brings it back", False: "Tabs hidden. ⌘S brings them back"}


def said(): return sv.sp("state")["announced"]


def layout(t, s, sidebar):
    name = "beside" if sidebar else "across the top"
    fold = {"do": "keyeq", "code": s, "chars": "s"}
    sv.setup(sidebar=sidebar, **{"fold.told": False}); sv.launch()
    sv.page("page")
    start = time.time()
    a = sv.cmd(fold)
    t.ok(f"{name}: ⌘S puts the tabs away", a["folded"] == [False, True], a)
    t.ok(f"{name}: …and says what brings them back", a["announced"] == LINES[sidebar], a)
    while said() and time.time() - start < 8: time.sleep(0.02)
    up = time.time() - start
    t.ok(f"{name}: …for about 4 s", 3.9 <= up <= 4.6, up)
    print("      up", round(up, 2), "s")
    sv.cmd(fold); a = sv.cmd(fold)
    t.ok(f"{name}: put away again, nothing is said", a["folded"] == [False, True] and a["announced"] == "", a)
    sv.quit(); sv.launch()
    a = sv.cmd(fold)
    t.ok(f"{name}: the next launch opens folded and says nothing", a["folded"] == [True, False] and a["announced"] == "", a)
    a = sv.cmd(fold)
    t.ok(f"{name}: …nor does ⌘S there", a["folded"] == [False, True] and a["announced"] == "", a)

    # Pressed again while the line is up; and folded before this was told.
    sv.setup(sidebar=sidebar, **{"fold.told": False}); sv.launch()
    sv.page("page")
    sv.cmd(fold); a = sv.cmd(fold)
    t.ok(f"{name}: pressed again, the tabs are back and the line is gone", a["folded"] == [True, False] and a["announced"] == "", a)
    sv.setup(sidebar=sidebar, **{"fold.told": False}); sv.launch()
    sv.page("page")
    sv.cmd({"do": "ui", "folded": True}); time.sleep(0.6)
    sv.quit(); sv.launch()
    b = sv.cmd(fold); a = sv.cmd(fold)
    t.ok(f"{name}: someone whose window opened folded isn't told", b["folded"] == [True, False] and a["folded"] == [False, True] and a["announced"] == "", (b, a))
    sv.quit()


def main():
    t = sv.T()
    s = keyboard.code("s")
    if s is None: raise RuntimeError("No key types s on the active keyboard layout")
    try:
        for sidebar in (True, False): layout(t, s, sidebar)
    finally:
        t.done(); sv.finish()
    return 1 if t.failed else 0


if __name__ == "__main__":
    sys.exit(main())
