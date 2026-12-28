#!/usr/bin/env python3
"""The column follows the Mac's text size (MacTextSize.swift), in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/text_size.py [SHOTS_DIR]`
(needs Pillow and numpy). split_view.py's harness, in a world of its own:
started hidden, nothing shown, everything removed afterwards. What the Mac's
text size is, the bench tells Lun (`ui`, "textSize"): the Mac's own setting
is neither read nor touched.

At the default a tab's row is 32 points with a 13 point title; at any size
past it, 40 and 14; and back at the default the column is, to the byte, the
picture it was. At the larger size a tab is picked, a row carried down the
column (column_carry.py's hand) and one closed. The tab in front stays in
sight as the rows change height, in a column that fitted and in one that
scrolled already, and with the column staged off every screen the rows glide
there. With a folder, pictures of the column at both sizes, a row typed in,
and the glide's frames are kept in it. `column_carry.py --text-size XL`
carries every kind of row to every place at the larger size.
"""
import os
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import column_carry as cc  # noqa: E402

sv = cc.sv
sv.use("text-size")
cc.OUT = Path(sv.SUPPORT) / "frames"
t = sv.T()
SHOTS = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else None


def ui(**f): return sv.cmd({"do": "ui", **f})
def col(): return sv.cmd({"do": "columnscroll"})
def state(): return sv.sp("state")


def size(word):
    """The Mac's text size, as Lun is told it."""
    ui(textSize=word)
    time.sleep(0.8)


def settle(want, within=4):
    """The column again until `want` holds of it: it is measured a frame or
    two after a change."""
    until = time.time() + within
    while True:
        c = col()
        if want(c) or time.time() > until: return c
        time.sleep(0.2)


def tall(c):
    """The height the row in front was drawn at."""
    return round(c["live"][1] - c["live"][0]) if "live" in c else None


def seen(c):
    """The tab in front's row, whole in the scroll's room."""
    if not c.get("scrolls") or "live" not in c or "room" not in c: return False
    return c["live"][0] >= c["room"][0] - 1 and c["live"][1] <= c["room"][1] + 1


def front(id, other):
    """`id` in front, by way of `other`: a picture of the column takes the
    note of where the row in front is with it."""
    sv.sp("select", id=other); time.sleep(0.2)
    sv.sp("select", id=id); time.sleep(0.4)


def picture(name, height=560):
    path = cc.OUT / f"{name}.png"
    sv.cmd({"do": "column", "path": str(path), "height": height})
    return path.read_bytes()


def keep(name, height=560):
    """The column as it is, light and dark, in the folder given."""
    if not SHOTS: return
    for look in ("light", "dark"):
        ui(look=look); time.sleep(0.4)
        sv.cmd({"do": "column", "path": str(SHOTS / f"{name}-{look}.png"), "height": height})
    ui(look="light"); time.sleep(0.4)


def rows_and_titles(tabs):
    """the rows and titles at each size, and back"""
    front(tabs[2], tabs[3])
    c = settle(lambda c: tall(c) == 32)
    t.ok("the default: 32 point rows, 13 point titles", (c["row"], c["title"], tall(c)) == (32, 13, 32), c)
    for word in ("DEFAULT", "M", "S", "XXXS", "UICTContentSizeCategoryL"):
        size(word)
        c = col()
        t.ok(f"{word}: nothing changes", (c["row"], c["title"], tall(c)) == (32, 13, 32), c)
    # After those: a picture takes the note of where the row in front is, and
    # only a row that changes height is sure to give it back.
    first = picture("first")
    keep("default")
    front(tabs[2], tabs[3])
    for word in ("L", "AX5", "UICTContentSizeCategoryXL", "XL"):
        size(word)
        c = settle(lambda c: tall(c) == 40)
        t.ok(f"{word}: 40 point rows, 14 point titles", (c["row"], c["title"], tall(c)) == (40, 14, 40), c)
    new = c.get("newTab") or [0, 0]
    t.ok("…the New Tab row with them", round(new[1] - new[0]) == 40, new)
    tops = []
    for a, b in ((tabs[2], tabs[4]), (tabs[3], tabs[4])):
        front(a, b)
        tops.append(settle(lambda c: tall(c) == 40)["live"][0])
    t.ok("…42 points from one to the next", round(tops[1] - tops[0]) == 42, tops)
    front(tabs[2], tabs[3])
    t.ok("a picture of it is another", picture("larger") != first)
    keep("larger")
    front(tabs[2], tabs[3])
    size("")
    c = settle(lambda c: tall(c) == 32)
    t.ok("the default again: 32 and 13", (c["row"], c["title"], tall(c)) == (32, 13, 32), c)
    t.ok("…and the picture it was, to the byte", picture("again") == first)
    t.ok("nothing was kept in the settings", "sidebar.roomy" not in defaults(), defaults())
    if SHOTS:
        # The page's own address typed in its row, as large as the title was.
        size("XL")
        ui(edittab=f"{sv.BASE}/page-2"); time.sleep(0.4)
        sv.cmd({"do": "column", "path": str(SHOTS / "larger-typed-in.png"), "height": 560})
        ui(finishedit=True); time.sleep(0.8)


def defaults():
    return subprocess.run(["defaults", "read", sv.SUITE], capture_output=True, text=True).stdout


def in_sight(tabs):
    """the tab in front stays in sight as the rows change height"""
    sv.cmd({"do": "resize", "width": 1000, "height": 700, "steps": 1}); time.sleep(0.6)
    front(tabs[-1], tabs[2])
    c = col()
    # As tall as the rows need at the default, and a little over.
    m = c["measured"]
    height = round(c["height"] + max(m["needed"], m["drawn"]) + 12 - m["room"])
    sv.cmd({"do": "resize", "width": 1000, "height": height, "steps": 1})
    c = settle(lambda c: not c["scrolls"])
    t.ok("a window the rows just fit in: nothing scrolls", not c["scrolls"], c)
    size("XL")
    c = settle(seen)
    t.ok("larger, they don't, and the last tab is still in sight", seen(c), c)
    size("")
    c = settle(lambda c: not c["scrolls"])
    t.ok("the default again: nothing scrolls", not c["scrolls"], c)
    sv.cmd({"do": "resize", "width": 1000, "height": height - 120, "steps": 1})
    front(tabs[-1], tabs[2])
    c = settle(seen)
    t.ok("a shorter window: scrolled to the last tab", seen(c), c)
    for word, row in (("XL", 40), ("", 32)):
        size(word)
        c = settle(lambda c: seen(c) and tall(c) == row)
        t.ok(f"{word or 'the default'}: still in sight", seen(c) and tall(c) == row, c)
    sv.cmd({"do": "resize", "width": 1000, "height": 820, "steps": 1}); time.sleep(0.6)


def glides(tabs):
    """the rows glide to their other height"""
    front(tabs[2], tabs[3])
    where = SHOTS if SHOTS else cc.OUT
    shot = sv.cmd({"do": "layershot", "path": str(where / "glide"), "frames": 40, "stage": True, "scale": 1,
                   "appearance": "light", "reduceMotion": False, "action": "textSize", "size": "XL", "at": 3})
    frames = [Path(f["file"]).read_bytes() for f in shot["frames"] if "file" in f]
    between = [f for f in frames if f not in (frames[0], frames[-1])]
    t.ok("frames between the two heights, not one jump", len(frames) == 40 and len(set(between)) >= 3, len(set(between)))
    c = settle(lambda c: tall(c) == 40)
    t.ok("…ending 40 points tall", tall(c) == 40, c)


def picked_carried_closed(tabs):
    """a tab picked, a row carried and one closed, at the larger size"""
    size("XL")
    loose = tabs[2:8]
    sv.sp("select", id=loose[1]); time.sleep(0.4)
    c = settle(lambda c: tall(c) == 40)
    t.ok("picked: in front, its row 40 points tall", state()["activeID"] == loose[1] and tall(c) == 40, c)

    # The first loose row carried to where the third stands.
    kind = cc.Kind(groups=True)
    kind.paint = {id: n for n, id in enumerate(loose)}
    kind.paint_all = sorted(kind.paint.values())
    cc.KIND = kind
    scale, order, rest = cc.at_rest(kind, "rest")
    t.ok("every row's mark is seen, in order", order == kind.paint_all, order)
    if order != kind.paint_all: return
    lead = [rest[n][0] for n in order]
    t.ok("…42 points apart", all(abs(b - a - 42) <= 1 for a, b in zip(lead, lead[1:])), lead)
    frames = cc.carry(kind, scale, list(zip(order, lead)), 0, 2, "carry")
    got = cc.read(frames, 0, {n: rest[n][1] for n in order}, lead, order)
    t.ok("carried two places down: lands where the gap was shown", got["gap"] == got["landed"] == 2, got)
    t.ok("…under the hand all the way", got["rest"] <= 0.5 and got["moving"] <= 3 * cc.STEP + 0.5, got)
    t.ok("…and nothing else moves when it is let go", got["settle"] <= 0.5, got)
    now = [x["id"] for x in state()["tabs"] if x["id"] in loose]
    t.ok("…the tabs in that order", now[:4] == [loose[1], loose[2], loose[0], loose[3]], now)

    def lines(): return round(col()["measured"]["needed"])
    before = lines()
    sv.sp("close", id=loose[3]); time.sleep(0.8)
    t.ok("one closed: a row and its gap less", before - lines() == 42, (before, lines()))


def note():
    """Settings says whose setting it is"""
    for words in ("text size", "larger text", "accessibility", "roomier tabs", "font"):
        found = sv.cmd({"do": "settings", "find": words})["found"]
        hit = [i for i in found if i["id"] == "note.textSize"]
        t.ok(f"“{words}” finds it, a note and no row", bool(hit) and hit[0]["note"] and hit[0]["findOnly"], [i["id"] for i in found])


def main():
    try:
        if SHOTS: os.makedirs(SHOTS, exist_ok=True)
        # Tab groups on: a group's heading and two tabs over ten loose ones.
        sv.setup(**{"sidebar": True, "tabs.groups": True}); sv.launch()
        os.makedirs(cc.OUT, exist_ok=True)
        ui(look="light")
        sv.cmd({"do": "resize", "width": 1000, "height": 820, "steps": 1})
        tabs = [sv.page(f"page-{n}") for n in range(12)]
        for x in state()["tabs"]:
            if x["blank"]: sv.sp("close", id=x["id"])
        sv.cmd({"do": "group", "id": tabs[0], "new": True, "name": "Reading"})
        sv.cmd({"do": "group", "id": tabs[1], "name": "Reading"})
        time.sleep(0.8)
        for case in (rows_and_titles, in_sight, glides, picked_carried_closed):
            print(case.__doc__)
            case(tabs)
            size("")
        print(note.__doc__)
        note()
    finally:
        t.done(); sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
