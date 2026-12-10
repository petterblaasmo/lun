#!/usr/bin/env python3
"""A space with no tabs or pins comes in on its empty page, not the old one (#1394).

Build first (`./build.sh`), then `python3 Tests/space_empty_ahead.py`
(needs Pillow). A hidden probe in a world of its own (split_view.py's
harness): two spaces, a red page in the first, nothing but an untouched empty tab
in Two. That tab goes as the space is left (Browser.leaveBlankForSpace), so
Two waits with an empty row. Bench "layershot" stages the window off every
screen and pictures its layers frame after frame through a swipe into Two,
which is taken only once the hand is still, 0.8 s after its rows stop
(SpaceSwipe.landSoon). Checked, in light and in dark:

- mid-swipe, Two is drawn with an empty tab in front, and lands on that one;
- over the second half of the wait, the page area is the empty page, not
  the first space's red one, and the column has the row it lands with;
- from an empty tab into an empty space the page area doesn't change: the
  field stays up until the space lands, rather than going halfway.

Nothing here makes, shows or brings forward a window. Pictures are kept in
PICTURES, if that is set.
"""
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

try:
    from PIL import Image, ImageChops
except ImportError:
    sys.exit("space_empty_ahead needs Pillow (python3 -m pip install pillow)")

sv.use("space-empty-ahead")
t = sv.T()
OUT = Path(sv.SUPPORT) / "frames"
KEEP = os.environ.get("PICTURES")
RED = "document.body.style.cssText='margin:0;height:100vh;background:#c33;color:#fff;font:600 40px system-ui;padding:60px';" \
      "document.body.textContent='A page in the first space'"


def wear(look):
    """The app light or dark, as Settings writes it (defaults_write.py)."""
    subprocess.run(["defaults", "write", sv.SUITE, "look", "-string", look])
    until = time.time() + 5
    while sv.cmd({"do": "probe"})["look"] != look and time.time() < until: time.sleep(0.1)


def space(**f): return sv.cmd({"do": "space", **f})


def red(image):
    r, g, b = image.getpixel((int(image.width * 0.7), int(image.height * 0.8)))[:3]
    return r > 150 and g < 100 and b < 100


def differs(a, b):
    """The share of pixels two pictures don't share."""
    diff = ImageChops.difference(a.convert("L"), b.convert("L")).point(lambda v: 255 if v > 12 else 0)
    return diff.histogram()[255] / (diff.width * diff.height)


def column(image, scale):
    """The column's rows, under the address, which is the window's until it lands."""
    return image.crop((0, int(86 * scale), int(200 * scale), int(400 * scale)))


def field(image, scale):
    """The page area around its middle, where an empty tab's field stands."""
    x, y = int(image.width * 0.62), image.height // 2
    return image.crop((x - int(250 * scale), y - int(200 * scale), x + int(250 * scale), y + int(120 * scale)))


def swipe(name):
    """A swipe into Two, pictured until it has landed: the frames from the
    second half of its wait, and the last one."""
    r = sv.cmd({"do": "layershot", "stage": True, "path": f"{OUT}/{name}", "frames": 60, "every": 0.02, "wide": True,
                "scale": 1, "action": "swipe", "dx": -200, "at": 2})
    shots = [(f["space"], f["t"], Image.open(f["file"]).convert("RGB")) for f in r["frames"] if "file" in f]
    coming = [s for s in shots[3:] if s[0] != "Two"]
    landed = [s for s in shots if s[0] == "Two"]
    if not landed:
        time.sleep(1.5)
        r = sv.cmd({"do": "layershot", "path": f"{OUT}/{name}-landed", "frames": 1, "wide": True, "scale": 1})
        landed = [(f["space"], 0, Image.open(f["file"]).convert("RGB")) for f in r["frames"]]
    waited = [s for s in coming if s[1] >= coming[-1][1] - 400]
    t.ok(f"{name}: pictured on its way in, and landed", len(waited) > 2 and landed[-1][0] == "Two",
         [(s[0], s[1]) for s in shots])
    if KEEP:
        os.makedirs(KEEP, exist_ok=True)
        waited[0][2].save(f"{KEEP}/{name}-coming.png")
        landed[-1][2].save(f"{KEEP}/{name}-landed.png")
    return shots, waited, landed[-1][2]


try:
    sv.setup(**{"spaces": True, "start.fresh": False, "sidebar": True})
    sv.launch()
    sv.cmd({"do": "resize", "width": 1100, "height": 760, "steps": 1})
    page = sv.page("one")
    sv.ev(page, RED)
    OUT.mkdir(parents=True, exist_ok=True)
    space(action="new", name="Two"); time.sleep(0.8)
    space(action="go", index=1); time.sleep(0.8)
    names = space()
    one = names["current"]
    t.ok("in the first space again", one != "Two", one)
    drawn = names["drawn"]["Two"]
    t.ok("Two waits with an empty row", drawn["loose"] == [] and drawn["active"] == "", drawn)

    r = space(action="hold", dx=-30)
    coming = r["drawn"]["Two"]
    t.ok("mid-swipe, Two is drawn with an empty tab in front",
         coming["active"] != "" and coming["active"] in coming["loose"], coming)
    space(action="release"); time.sleep(1.5)
    if space()["current"] != "Two": space(action="go", index=2); time.sleep(1)
    st = sv.sp("state")
    front = next(x for x in st["tabs"] if x["id"] == st["activeID"])
    t.ok("landed on that tab, and no other", front["blank"] and front["id"] == coming["active"] and len(st["tabs"]) == 1,
         (front["id"], coming["active"], len(st["tabs"])))

    for look in ("light", "dark"):
        wear(look)
        space(action="go", index=1); time.sleep(1)
        sv.cmd({"do": "layershot", "stage": True, "path": f"{OUT}/staged", "frames": 1}); time.sleep(0.8)
        shots, waited, landed = swipe(f"page-{look}")
        ground = landed.getpixel((int(landed.width * 0.7), int(landed.height * 0.8)))[0]
        t.ok(f"{look}: the window is {look}", (ground > 128) == (look == "light"), ground)
        t.ok(f"{look}: the page is up as the swipe begins", red(shots[0][2]))
        stale = [s[1] for s in waited if red(s[2])]
        t.ok(f"{look}: the old page on none of the {len(waited)} frames of the wait", not stale, f"on {len(stale)}")
        off = max(differs(column(s[2], 1), column(landed, 1)) for s in waited)
        t.ok(f"{look}: the column stands as it lands", off < 0.002, f"{off:.1%} off")

    # From an empty tab: nothing in the page area to change.
    for look in ("light", "dark"):
        wear(look)
        space(action="go", index=1); time.sleep(1)
        sv.sp("newTab"); time.sleep(1)
        shots, waited, landed = swipe(f"blank-{look}")
        off = max(differs(field(s[2], 1), field(shots[0][2], 1)) for s in waited)
        t.ok(f"{look}: from an empty tab, the field stays up", off < 0.005, f"{off:.1%} off")
    t.done()
finally:
    if KEEP and OUT.exists(): shutil.copytree(OUT, Path(KEEP) / "frames", dirs_exist_ok=True)
    sv.finish()
sys.exit(1 if t.failed else 0)
