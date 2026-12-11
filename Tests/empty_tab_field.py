#!/usr/bin/env python3
"""An empty tab's field keeps off the column in a narrow window (#1396), is in
the middle of the page beside it, and stands where ⌘T's field does (#1286).

Build first (`./build.sh`), then `python3 Tests/empty_tab_field.py`. Uses the
split suite's harness: hidden, nothing shown, everything removed afterwards.
EMPTY_TAB_FIELD_PICTURES=<folder> also keeps pictures of the window, light
and dark.

The card's edges are the text field's, out by the room the card has around
it, which is measured where nothing is in the way: a wide window with the
column folded away. Started with LUN_SETTLE=1, the retired switches as a
person's Lun has them: the field in the middle of the window is one of those
fixed on, and a test world leaves it off.
"""
import os
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("empty-tab-field")
PICTURES = os.environ.get("EMPTY_TAB_FIELD_PICTURES")
WIDTH = 640  # Omnibox.width
GAP = 8  # Between the page's card and the window's edge (Chrome's farGap)
WINDOWS = (640, 752, 900, 1000, 1500)
t = sv.T()


def launch():
    """sv.launch, with LUN_SETTLE=1."""
    if os.path.exists(sv.SOCK): os.remove(sv.SOCK)
    before = sv.running()
    subprocess.run(["open", "-n", "-g", "-j", "--env", f"SEARCH_PROBE={sv.W}", "--env", "LUN_SETTLE=1", sv.APP])
    for _ in range(150):
        if os.path.exists(sv.SOCK): break
        time.sleep(0.1)
    time.sleep(2)
    sv.started.update((sv.running() - before) & sv.holding())


def ui(**f): return sv.cmd({"do": "ui", **f})
def resize(width): sv.cmd({"do": "resize", "width": width, "height": 600, "steps": 1}); time.sleep(0.5)
def column(): return sv.cmd({"do": "probe"})["columnWidth"]


def field():
    """The text field's left and right edges, once it has the keys."""
    for _ in range(20):
        try:
            r = sv.cmd({"do": "caret"})["field"]
            return r[0], r[2]
        except RuntimeError:
            time.sleep(0.2)
    raise RuntimeError("no field is being typed in")


def picture(name):
    if not PICTURES:
        return
    os.makedirs(PICTURES, exist_ok=True)
    for look in ("light", "dark"):
        ui(look=look); time.sleep(0.6)
        sv.cmd({"do": "picture", "path": f"{PICTURES}/{name}-{look}.png", "page": False})
    ui(look="system"); time.sleep(0.3)


def edges(room):
    left, right = field()
    return left - room[0], right + room[1]


def walk(room, kind):
    """The card's edges at every window width, the column on either side
    and folded away."""
    found = {}
    for side in ("left", "right"):
        ui(side=side); time.sleep(0.5)
        for window in WINDOWS:
            resize(window)
            found[side, window] = edges(room)
            if kind == "empty": picture(f"{side}-{window}")
    ui(side="left", folded=True); time.sleep(0.8)
    for window in WINDOWS:
        resize(window)
        found["folded", window] = edges(room)
        if kind == "empty" and window == 752: picture("folded-752")
    ui(folded=False); time.sleep(0.8)
    return found


try:
    sv.setup(sidebar=True, **{"newtab.floating": True}); launch()
    wide = column()
    ui(folded=True); time.sleep(0.8)
    resize(1500)
    left, right = field()
    room = (left - (1500 - WIDTH) / 2, (1500 + WIDTH) / 2 - right)
    t.ok(f"the text sits inside the card ({room[0]:.0f} and {room[1]:.0f} in)", 0 < room[1] < room[0] < 80, (left, right))
    ui(folded=False); time.sleep(0.8)

    empty = walk(room, "empty")
    sv.page("one"); time.sleep(1.5)
    tabs = len(sv.sp("state")["tabs"])
    sv.cmd({"do": "press", "code": 17, "chars": "t", "mods": ["cmd"]}); time.sleep(0.8)
    t.ok("⌘T's field is over the page, not a tab of its own", len(sv.sp("state")["tabs"]) == tabs)
    over = walk(room, "over")

    for (side, window), (left, right) in empty.items():
        where = f"{window} wide, column " + (side if side == "folded" else f"on the {side}")
        at = f"{left:.0f} to {right:.0f}"
        if side == "left":
            t.ok(f"{where}: off the column ({at}, column to {wide:.0f})", left >= wide + 13.5, left - wide)
        if side == "right":
            t.ok(f"{where}: off the column ({at}, column from {window - wide:.0f})", right <= window - wide - 13.5, window - wide - right)
        # The page's card: the window but for the column and the gap past it.
        start, end = {"left": (wide, window - GAP), "right": (GAP, window - wide), "folded": (0, window)}[side]
        card, middle = min(WIDTH, end - start - 28), (start + end) / 2
        t.ok(f"{where}: in the middle of the page ({at})",
             abs(left - (middle - card / 2)) < 1 and abs(right - (middle + card / 2)) < 1, (left, right, middle))
        there = over[side, window]
        t.ok(f"{where}: where ⌘T's field stands", abs(left - there[0]) < 1 and abs(right - there[1]) < 1, (left, right, there))
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
