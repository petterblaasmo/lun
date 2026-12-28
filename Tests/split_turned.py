#!/usr/bin/env python3
"""Two pages one above the other, from first to last, in a hidden probe: let
go at a page's foot, the divider dragged up and down, the keys, a third page
over the first, Rotate, a relaunch, pinned, closed and reopened. About half a
minute.

Build first (`./build.sh debug`), then `python3 Tests/split_turned.py`. The
split suite's harness: started hidden, nothing shown, everything removed
afterwards. How the pages slide there is in Tests/split_slide.py.
"""
import json
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("split-turned")
t = sv.T()
UP, DOWN = (126, "\uf700"), (125, "\uf701")


def state(): return sv.sp("state")
def pair(st=None): return ((st or state())["splits"] or [{}])[0]
def ids(): return {x["url"].rsplit("/", 1)[-1]: x["id"] for x in state()["tabs"]}
def press(key): sv.cmd({"do": "press", "code": key[0], "chars": key[1], "mods": ["cmd", "ctrl"], "letgo": True}); time.sleep(0.4)
def carry(tab, over, x, y, **f): return sv.sp("carry", id=tab, **{"with": over}, at=[x, y], **f)
def menu(x, y, **f): return sv.cmd({"do": "columnmenu", "x": x, "y": y, **f})


def near(a, b): return len(a) == len(b) and all(abs(x - y) < 0.02 for x, y in zip(a, b))


def stands(*tabs):
    """Those pages from top to bottom, 7 apart, each as wide as the next."""
    f = sv.frames(state())
    if not all(tab in f for tab in tabs): return False
    f = [f[tab] for tab in tabs]
    return all(a["x"] == b["x"] and a["width"] == b["width"] and abs(b["y"] - a["y"] - a["height"] - 7) < 0.6 for a, b in zip(f, f[1:]))


def drag(upper, by, **f):
    """The divider under page `upper` taken `by` points down, and let go."""
    page = sv.frames(state())[upper]
    x, y = page["x"] + page["width"] / 2, page["y"] + page["height"] + 3.5
    points = [[x, y], [x, y]] if f else [[x, y], [x + 30, y + by / 2], [x + 60, y + by], [x + 60, y + by]]
    sv.sp("mouse", points=points, to="view", **f); time.sleep(0.6)


def stacked():
    """`stacked` of every pin in pins.json that is of a split."""
    found = []

    def walk(value):
        if isinstance(value, dict):
            if "pair" in value: found.append(value.get("stacked"))
            for v in value.values(): walk(v)
        elif isinstance(value, list):
            for v in value: walk(v)
    walk(json.load(open(f"{sv.SUPPORT}/pins.json")))
    return found


def titles(lines, above=""):
    """Every line of a menu, one in a submenu as "Split View › Rotate Split"."""
    return [t for line in lines for t in [above + line["title"], *titles(line.get("lines", []), above + line["title"] + " › ")]]


def offering(title):
    return next((y for y in range(30, 600, 3) if title in titles(menu(60, y, deep=True)["lines"])), None)


try:
    sv.setup(sidebar=True, splitView=True, **{"pins.list": True}); sv.launch()
    sv.cmd({"do": "resize", "width": 1100, "height": 760, "steps": 1})
    a = sv.page("a"); b = sv.page("b"); c = sv.page("c")
    sv.sp("select", id=a); time.sleep(0.5)

    # Made: a tab carried onto the page.
    r = carry(b, a, 0.5, 0.5)
    t.ok("a page alone takes one at any edge, its middle none", r["edges"] == ["bottom", "left", "right", "top"] and r["edge"] == "", (r["edges"], r["edge"]))
    seen = [carry(b, a, x, y)["edge"] for x, y in ((0.5, 0.03), (0.02, 0.03), (0.98, 0.97), (0.5, 0.97))]
    t.ok("top, bottom, and the corners the sides'", seen == ["top", "left", "right", "bottom"], seen)
    carry(b, a, 0.5, 0.97, drop=True); time.sleep(0.8)
    p = pair()
    t.ok("let go at its foot: under it", p.get("tabs") == [a, b] and p["axis"] == "vertical" and stands(a, b), (p, state()["paneFrames"]))

    # Resized.
    before = sv.frames(state())
    drag(a, 90)
    f = sv.frames(state())
    t.ok("the divider down by 90: the upper page 90 higher", abs(f[a]["height"] - before[a]["height"] - 90) < 1.5 and stands(a, b), f)
    t.ok("…and the split told", pair()["sizes"][0] > 0.55, pair())
    drag(a, -2000)
    t.ok("no page lower than 160", abs(sv.frames(state())[a]["height"] - 160) < 1, sv.frames(state())[a])
    drag(a, 0, clicks=2)
    t.ok("a double click makes them even", near(pair()["sizes"], [0.5, 0.5]), pair())

    # The keys, and a third page.
    press(UP); up = state()["activeID"]
    press(DOWN); down = state()["activeID"]
    t.ok("⌃⌘↑ and ⌃⌘↓ go between them", (up, down) == (a, b), (up, down))
    # The keys are in the lower page: the upper one takes it all the same.
    r = carry(c, a, 0.02, 0.5); side = r["edge"]
    r = carry(c, a, 0.5, 0.05)
    t.ok("a third goes above or below, not to a side", (r["edges"], side, r["edge"]) == (["bottom", "top"], "", "top"), (r["edges"], side, r["edge"]))
    carry(c, a, 0.5, 0.05, drop=True); time.sleep(0.8)
    t.ok("let go over the first: a column of three", pair().get("tabs") == [c, a, b] and stands(c, a, b), pair())
    sv.sp("leave", id=c); time.sleep(0.6)

    # Rotated.
    sv.sp("fraction", split=pair()["id"], fraction=0.6); sv.sp("select", id=a); time.sleep(0.6)
    before = pair()
    sv.sp("rotate"); time.sleep(0.8)
    now, f = pair(), sv.frames(state())
    t.ok("Rotate: side by side, in their order and shares",
         now["axis"] == "horizontal" and now["tabs"] == before["tabs"] and near(now["sizes"], [0.6, 0.4]) and f[a]["y"] == f[b]["y"] and f[b]["x"] > f[a]["x"], (now, f))
    y = offering("Split View › Rotate Split")
    t.ok("the tabs' menu has it", y is not None)
    if y is not None: menu(60, y, pick="Split View › Rotate Split"); time.sleep(0.8)
    t.ok("…and it turns them back", pair()["axis"] == "vertical" and stands(a, b), pair())

    # The lowest window there is has no room for three one above the other:
    # a row of them stays a row.
    sv.sp("rotate"); time.sleep(0.6)
    sv.sp("pair", id=c, **{"with": b}, side="right"); time.sleep(0.6)
    sv.cmd({"do": "resize", "width": 1100, "height": 420, "steps": 1}); time.sleep(0.6)
    sv.sp("rotate"); time.sleep(0.6)
    t.ok("no room for three in a column: not turned", pair()["axis"] == "horizontal" and len(sv.frames(state())) == 3, pair())
    sv.cmd({"do": "resize", "width": 1100, "height": 760, "steps": 1}); time.sleep(0.6)
    sv.sp("leave", id=c); time.sleep(0.4)
    sv.sp("select", id=a); sv.sp("rotate"); time.sleep(0.6)
    sv.sp("fraction", split=pair()["id"], fraction=0.6); time.sleep(0.6)

    # Relaunched.
    sv.sp("save"); sv.quit(); sv.launch(); time.sleep(0.5)
    row = ids(); a, b = row["a"], row["b"]
    sv.sp("select", id=a); time.sleep(0.6)
    t.ok("after a relaunch it lies as it did", pair().get("tabs") == [a, b] and pair()["axis"] == "vertical" and near(pair()["sizes"], [0.6, 0.4]) and stands(a, b), pair())

    # Closed and brought back.
    sv.sp("close", id=b); time.sleep(0.6)
    alone = state()["splits"]
    sv.sp("reopen"); time.sleep(0.8)
    b = ids()["b"]
    t.ok("one closed and reopened comes back under the other", alone == [] and pair().get("tabs") == [a, b] and pair()["axis"] == "vertical", (alone, pair()))

    # Pinned.
    y = offering("Pin Split View")
    if y is not None: menu(60, y, pick="Pin Split View"); time.sleep(0.8)
    t.ok("pinned, both its pins say how it lies", stacked() == [True, True], stacked())
    sv.sp("select", id=a); time.sleep(0.4); sv.sp("rotate"); time.sleep(0.6)
    t.ok("side by side they say nothing", stacked() == [None, None], stacked())
    sv.sp("rotate"); time.sleep(0.6)
    sv.quit(); sv.launch(); time.sleep(0.5)
    row = ids(); a, b = row["a"], row["b"]
    sv.sp("select", id=a); time.sleep(0.8)
    t.ok("after a relaunch the pinned split lies so too", pair().get("tabs") == [a, b] and pair()["axis"] == "vertical" and stands(a, b), pair())
    sv.cmd({"do": "press", "code": 13, "chars": "w", "mods": ["cmd"], "letgo": True}); time.sleep(0.8)
    sv.sp("select", id=a); time.sleep(0.8)
    t.ok("put down with ⌘W and taken up again: the same", pair().get("tabs") == [a, b] and stands(a, b), pair())
finally:
    sv.finish()
t.done()
sys.exit(1 if t.failed else 0)
