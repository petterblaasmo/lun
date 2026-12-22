#!/usr/bin/env python3
"""The bookmarks in the column scroll with the tabs, in a hidden probe (#1706).

Build first (`./build.sh`), then `python3 Tests/side_bookmarks_scroll.py`
(needs Pillow). split_view.py's harness: started hidden in a world of its own,
no window shown or brought forward, everything removed afterwards. Two long
spaces under 25 bookmarks and folders, more than the window holds:

- bookmarks and tabs are one scroll, with all the room under the lights;
- the wheel takes it up to the first bookmark and down to the last tab, and
  a tab gone to is scrolled into sight;
- a swipe sets off from where the list stood, wheeled or not, and brings
  the other space in exactly where it lands, its bookmarks scrolled too;
- with few enough of both, nothing scrolls.

`--app PATH` runs another build, such as a copy of main's. `--pictures DIR
NAME LOOK` only pictures the column there, LOOK being light, dark, or frames
for one scroll through it and the column with little in it; each has a world
of its own, so they can run side by side.
"""
import argparse
import json
import os
import subprocess
import sys
import time
import uuid
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

try:
    from PIL import Image, ImageChops
except ImportError:
    sys.exit("side_bookmarks_scroll needs Pillow (python3 -m pip install pillow)")

t = sv.T()
TWO = "5E4C0000-0000-4000-8000-0000000000C1"

# A folder ends in "/".
MARKS = ["Reading list/", "Work/", "Recipes/", "Travel/", "Weather", "Train times", "Calendar", "Mail", "City library",
         "Woodworking/", "Garden planner", "Bird atlas", "Museum tickets", "Design/", "Type specimens", "Colour notes",
         "Local news", "Film club", "Running routes", "Bakery hours", "House/", "Paint colours", "Bike repair",
         "Language course", "Night sky tonight"]
TABS = ["Autumn trip plan", "Ferry timetable", "Cabins by the fjord", "Packing list", "Trail map", "Tide tables",
        "Sourdough, step by step", "Rye starter questions", "Oven temperatures", "Bookshelf plans", "Oak or ash?",
        "Dovetail joints", "Workshop opening hours", "Concert programme", "Choir rehearsal notes", "Sheet music archive",
        "Moon phases", "Kitchen garden in October", "Seed catalogue", "Notes for Sunday"]


def col(**f): return sv.cmd({"do": "columnscroll", **f})
def space(**f): return sv.cmd({"do": "space", **f})


def start(marks, one, two, look="light"):
    """Two spaces, each its (tabs, tab in front), under the bookmarks."""
    sv.setup(**{"sidebar": True, "spaces": True, "start.fresh": False, "bookmarks.bar": True, "bookmarks.side": True})
    subprocess.run(["defaults", "write", sv.SUITE, "look", "-string", look])
    OUT.mkdir(parents=True, exist_ok=True)
    def node(name):
        if name.endswith("/"): return {"id": str(uuid.uuid4()).upper(), "title": name[:-1], "children": []}
        return {"id": str(uuid.uuid4()).upper(), "title": name, "url": f"https://{name.split()[0].lower()}.example/"}
    json.dump([node(m) for m in marks], open(f"{sv.SUPPORT}/bookmarks.json", "w"))
    json.dump([{"id": x, "name": n, "colour": 0, "sharesSignIns": True}
               for x, n in [(sv.FIRST_SPACE.upper(), "One"), (TWO, "Two")]], open(f"{sv.SUPPORT}/spaces.json", "w"))
    for file, (n, front) in [("session.json", one), (f"session-{TWO}.json", two)]:
        tabs = [{"url": f"{sv.BASE}/{i}", "title": TABS[i % len(TABS)]} for i in range(n)]
        json.dump({"tabs": tabs, "active": front}, open(f"{sv.SUPPORT}/{file}", "w"))
    sv.launch()
    sv.cmd({"do": "resize", "width": 1100, "height": 760, "steps": 1})
    time.sleep(1.5)


def shot(name):
    """The column's corner as drawn now, under the lights' row, which is
    the window's own."""
    r = sv.cmd({"do": "film", "action": "still", "path": f"{OUT}/{name}", "frames": 2, "every": 0.05})
    image = Image.open(r["frames"][-1]["file"]).convert("L")
    scale = image.size[0] / 380
    return image.crop((0, int(90 * scale), image.size[0], image.size[1])), scale


def apart(a, b):
    return ImageChops.difference(a, b).point(lambda v: 255 if v > 24 else 0).getbbox()


def inside(c):
    return "live" in c and c["live"][0] >= c["room"][0] - 1 and c["live"][1] <= c["room"][1] + 1


def checks():
    start(MARKS, (20, 0), (20, 16))
    c = col()
    t.ok("more than fits: the column scrolls", c["scrolls"], c)
    if not c["scrolls"]: return
    t.ok("one scroll for both, with the room under the lights", c["visible"] > 500 and c["content"] > 45 * 28, c)
    c = col(wheel=-3000)
    t.ok("the wheel takes it to the first bookmark", abs(c["offset"]) < 2, c)
    c = col(wheel=3000)
    t.ok("…and to the last tab", c["offset"] + c["visible"] >= c["content"] - 2, c)
    tabs = [x["id"] for x in sv.sp("state")["tabs"]]
    for n in (19, 0, 9):
        sv.sp("select", id=tabs[n]); time.sleep(0.8)
        c = col()
        t.ok(f"tab {n + 1}, gone to, is in sight", inside(c), c)

    width = sv.cmd({"do": "probe"})["columnWidth"]
    for wheel, how in [(0, "as it was"), (-3000, "at its top"), (200, "partway through the bookmarks")]:
        if wheel: col(wheel=wheel)
        rest, scale = shot("rest")
        space(action="hold", dx=-8); time.sleep(0.4)
        held, _ = shot("setoff")
        space(action="release"); time.sleep(1)
        k, edge = round(8 * scale), round((width - 10) * scale)
        box = apart(rest.crop((k, 0, edge, rest.size[1])), held.crop((0, 0, edge - k, held.size[1])))
        t.ok(f"scrolled {how}: a swipe sets off from where the list stood", box is None, box)
    for dx, name in [(-width, "Two"), (width, "One")]:
        space(action="hold", dx=dx); time.sleep(0.4)
        held, _ = shot(f"held-{name}")
        space(action="release"); time.sleep(1.2)
        landed, _ = shot(f"landed-{name}")
        now = space()["current"]
        t.ok(f"swipe to {name}: it lands exactly where it was drawn coming in",
             now == name and apart(held, landed) is None, (now, apart(held, landed)))
        t.ok(f"swipe to {name}: its tab in front is in sight", inside(col()), col())
    for dx, name in [(-200, "Two"), (200, "One")]:
        r = sv.cmd({"do": "swipetime", "dx": dx}); time.sleep(0.5)
        offset = col()["offset"]
        t.ok(f"quick swipe to {name}: scrolled as the map drew it",
             r["landed"] and r["preview"] is not None and abs(r["preview"] - offset) < 2, (r["preview"], offset))
    sv.quit()

    start(MARKS[:5], (4, 0), (3, 0))
    c = col()
    t.ok("few of both: nothing scrolls", not c["scrolls"], c)


def pictures(folder, name, look):
    folder = Path(folder)
    folder.mkdir(parents=True, exist_ok=True)

    # Not staged: a window staged off every screen takes no wheel.
    def picture(to, **f):
        r = sv.cmd({"do": "layershot", "path": f"{OUT}/{to}", "frames": 1, "scale": 2, **f})
        os.replace(r["frames"][-1]["file"], folder / f"{to}.png")

    def dress():
        tab = sv.sp("state")["tabs"][0]["id"]
        sv.ev(tab, "document.title='Autumn trip plan';document.body.style.cssText='margin:0;padding:72px;font:17px/1.6 system-ui;"
                   "color-scheme:light dark;background:Canvas;color:CanvasText';document.body.innerHTML="
                   "'<h1>Autumn trip plan</h1><p>Friday: the late ferry, then the cabin.<p>Saturday: up to the ridge before the wind turns.'")
    if look == "frames":
        start(MARKS, (20, 0), (20, 16))
        dress()
        time.sleep(0.8)
        col(wheel=-3000)
        c = col()
        for n in range(int((c.get("content", 0) - c.get("visible", 0)) / 15) + 2):
            picture(f"{name}-frame-{n:03d}")
            col(wheel=15)
        sv.quit()
        start(MARKS[:5], (4, 0), (3, 0))
        picture(f"{name}-fits")
        return
    start(MARKS, (20, 0), (20, 16), look)
    dress()
    time.sleep(0.8)
    col(wheel=-3000)
    picture(f"{name}-{look}-top", wide=True)
    # Down to where the bookmarks end and the tabs start.
    col(wheel=620)
    picture(f"{name}-{look}-scrolled", wide=True)
    space(action="hold", dx=-120); time.sleep(0.4)
    picture(f"{name}-{look}-swipe", wide=True)
    space(action="release"); time.sleep(1)


parser = argparse.ArgumentParser()
parser.add_argument("--app")
parser.add_argument("--pictures", nargs=3, metavar=("DIR", "NAME", "LOOK"))
args = parser.parse_args()
# Short: a socket's path has little room.
sv.use(f"side-marks-{args.pictures[1]}-{args.pictures[2]}" if args.pictures else "side-marks")
OUT = Path(sv.SUPPORT) / "frames"
if args.app: sv.APP = str(Path(args.app).resolve())
try:
    pictures(*args.pictures) if args.pictures else checks()
finally:
    t.done()
    sv.finish()
sys.exit(1 if t.failed else 0)
