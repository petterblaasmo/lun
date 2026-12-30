#!/usr/bin/env python3
"""The window's buttons stay in the row above the page with the column
folded away (#1380).

Build first (`./build.sh`), then `python3 Tests/lights_in_row.py`. A hidden
probe in a world of its own (split_view.py's harness); Bench "foldframes"
stages its window far off every screen and records where each button is
drawn at every display frame of two ⌘S (away, then back).

With the address above the page, ⌘S took the buttons away with the column,
though the row they would have fitted in stayed. Now they stay, the column
sliding out from under them: across they never move, down only to the row's
own middle, 6 points. A column on the right, and the column of icons, have
them where the row can't: there the same three fade over, the far half of
the slide. Without the row (the address in the column, hidden, or the tabs
across the top) they go with the column as they always did, and so in full
screen they are macOS's.

LUN_PICTURES keeps a picture of each rest, light and dark.
"""
import json
import os
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("lights-in-row")
t = sv.T()
PICTURES = os.environ.get("LUN_PICTURES")
# The three's middles: in the column's corner, and in the row.
CORNER = [[26, 24], [49, 24], [72, 24]]
ROW = [[26, 18], [49, 18], [72, 18]]


def world(width=1200, side="left", **prefs):
    sv.quit()
    sv.setup(sidebar=True)
    prefs = {"address.shown": True, "address.place": "page", "sidebar.position": side, "window.glass": False, **prefs}
    for key, value in prefs.items():
        kind = ["-bool", "true" if value else "false"] if isinstance(value, bool) else ["-string", value]
        subprocess.run(["defaults", "write", sv.SUITE, key, *kind])
    if prefs.get("spaces"):
        os.makedirs(sv.SUPPORT, exist_ok=True)
        json.dump([{"id": sv.FIRST_SPACE.upper(), "name": "Work", "colour": 4, "sharesSignIns": True}],
                  open(f"{sv.SUPPORT}/spaces.json", "w"))
    sv.launch()
    sv.cmd({"do": "resize", "width": width, "height": 700, "steps": 1})
    tab = sv.cmd({"do": "open", "url": f"{sv.BASE}/tall"})
    time.sleep(1)
    sv.cmd({"do": "select", "id": tab["id"]})
    time.sleep(0.6)
    sv.cmd({"do": "foldframes", "times": 2})  # staged, warmed up


def at_rest():
    """Where the buttons are now, and whether they show."""
    now = sv.cmd({"do": "probe"})
    # Left edges from the bench, middles here: the buttons are 14 across.
    return now["lightsHidden"], [[x + 7, y] for x, y in now["lights"]]


def near(a, b):
    return len(a) == len(b) and all(abs(p - q) <= 1.5 for one, two in zip(a, b) for p, q in zip(one, two))


def picture(name):
    if not PICTURES:
        return
    os.makedirs(PICTURES, exist_ok=True)
    for look in ("light", "dark"):
        sv.cmd({"do": "ui", "look": look})
        time.sleep(0.6)
        sv.cmd({"do": "layershot", "path": f"{PICTURES}/{name}-{look}", "frames": 1, "wide": True, "stage": True})
    sv.cmd({"do": "ui", "look": "light"})


def presses():
    """The frames of ⌘S away and of ⌘S back."""
    a = sv.cmd({"do": "foldframes", "times": 2, "track": True, "span": 0.6, "rest": 0.5})
    return [[f for f in p["track"] if "buttons" in f] for p in a["presses"]]


def shown(f):
    """Seen: not hidden, not faded out, and not slid off the window."""
    return not f["lightsHidden"] and f["lightsAlpha"] > 0.02 and -10 < f["buttons"][0][0] < f["window"][2]


def stays(name):
    """The column on the left: the buttons there at every frame, never moved across."""
    for way, frames in zip(("away", "back"), presses()):
        t.ok(f"{name}, {way}: seen at every frame", frames and all(shown(f) and f["lightsAlpha"] == 1 for f in frames))
        across = {f["buttons"][0][0] for f in frames}
        t.ok(f"{name}, {way}: never moved across", across == {26}, sorted(across))
        down = [f["buttons"][0][1] for f in frames]
        steps = [abs(b - a) for a, b in zip(down, down[1:])]
        t.ok(f"{name}, {way}: down by the 6 points to the row's middle, no jump",
             min(down) >= 17.9 and max(down) <= 24.1 and max(steps) <= 3, (min(down), max(down), max(steps)))


def over(column):
    """The pointer said to be over the column: the Mac's own, wherever it is,
    sends a column out over the page back in. Or the Mac's own again."""
    sv.cmd({"do": "edgepointer", **({"x": 60, "down": 300} if column else {})})


# The fade ends on a spring's tail, at 0.99994: nothing a screen can show.
WHOLE = 0.998


def trades(name):
    """Faded over from where the row can't have them, in one place at a time."""
    for way, frames in zip(("away", "back"), presses()):
        seen = [f for f in frames if shown(f)]
        rest = [f for f in (frames[0], frames[-1])]
        t.ok(f"{name}, {way}: whole at either end", all(shown(f) and f["lightsAlpha"] > WHOLE for f in rest),
             [(f["lightsHidden"], f["lightsAlpha"]) for f in rest])
        in_row = [f["buttons"][0][0] == 26 and f["buttons"][1][0] == 49 for f in seen]
        over = [(a["lightsAlpha"], b["lightsAlpha"]) for a, b, was, now in zip(seen, seen[1:], in_row, in_row[1:]) if was != now]
        t.ok(f"{name}, {way}: over once, not back and forth", len(over) == 1, len(over))
        t.ok(f"{name}, {way}: faint as they change places", all(max(pair) < 0.6 for pair in over), over)


try:
    for cards in (True, False):
        name = "card" if cards else "edge to edge"
        world(**{"layout.cards": cards})
        hidden, lights = at_rest()
        t.ok(f"{name}: column out, in its corner", not hidden and near(lights, CORNER), (hidden, lights))
        picture(f"{name.replace(' ', '-')}-out")
        sv.cmd({"do": "ui", "folded": True}); time.sleep(0.8)
        hidden, lights = at_rest()
        t.ok(f"{name}: folded, at the start of the row", not hidden and near(lights, ROW), (hidden, lights))
        picture(f"{name.replace(' ', '-')}-folded")
        # The column out over the page has them in its own corner.
        over(True); sv.cmd({"do": "ui", "peek": True}); time.sleep(0.4)
        hidden, lights = at_rest()
        gap = 8 if cards else 0
        t.ok(f"{name}: the column out over the page, in its corner",
             not hidden and near(lights, [[x + gap, y + gap] for x, y in CORNER]), (hidden, lights))
        picture(f"{name.replace(' ', '-')}-peek")
        over(False); sv.cmd({"do": "ui", "peek": False}); time.sleep(0.4)
        t.ok(f"{name}: and back in the row after", near(at_rest()[1], ROW), at_rest())
        # A page filling the window takes the row, and so do the settings
        # that have none: the buttons go with the column there.
        sv.cmd({"do": "ui", "fullscreen": True}); time.sleep(0.4)
        sv.cmd({"do": "ui", "fullscreen": False}); time.sleep(0.4)
        t.ok(f"{name}: in the row after full screen", not at_rest()[0] and near(at_rest()[1], ROW), at_rest())
        sv.cmd({"do": "ui", "folded": False}); time.sleep(0.6)
        stays(name)

    world(**{"layout.cards": True, "address.place": "side"})
    sv.cmd({"do": "ui", "folded": True}); time.sleep(0.8)
    t.ok("the address in the column: gone with it, as before", at_rest()[0])
    world(**{"layout.cards": True, "address.shown": False})
    sv.cmd({"do": "ui", "folded": True}); time.sleep(0.8)
    t.ok("no address: gone with the column, as before", at_rest()[0])
    world(**{"sidebar": False})
    sv.cmd({"do": "ui", "folded": True}); time.sleep(0.8)
    t.ok("tabs across the top: gone with them, as before", at_rest()[0])

    world(side="right", **{"layout.cards": True})
    picture("right-out")
    sv.cmd({"do": "ui", "folded": True}); time.sleep(0.8)
    t.ok("on the right: folded, at the start of the row", not at_rest()[0] and near(at_rest()[1], ROW), at_rest())
    picture("right-folded")
    over(True); sv.cmd({"do": "ui", "peek": True}); time.sleep(0.4)
    t.ok("on the right: the column out over the page leaves them there", near(at_rest()[1], ROW), at_rest())
    picture("right-peek")
    sv.cmd({"do": "ui", "peek": False, "folded": False}); time.sleep(0.6)
    trades("on the right")

    world(**{"layout.cards": True, "sidebar.icons": True})
    sv.cmd({"do": "ui", "folded": True}); time.sleep(0.8)
    t.ok("icons only: folded, side by side in the row", not at_rest()[0] and near(at_rest()[1], ROW), at_rest())
    picture("icons-folded")
    over(True); sv.cmd({"do": "ui", "peek": True}); time.sleep(0.4)
    at = at_rest()[1]
    t.ok("icons only: out over the page, one above the other", len({x for x, _ in at}) == 1 and len({y for _, y in at}) == 3, at)
    picture("icons-peek")
    sv.cmd({"do": "ui", "peek": False, "folded": False}); time.sleep(0.6)
    trades("icons only")

    if PICTURES:
        world(width=640, **{"layout.cards": True})
        sv.cmd({"do": "ui", "folded": True}); time.sleep(0.8)
        picture("narrow-folded")
        world(**{"layout.cards": True, "sidebar.hides": True, "window.glass": True})
        picture("glass-hidden-for-good")
        world(spaces=True, **{"layout.cards": True})
        sv.cmd({"do": "ui", "folded": True}); time.sleep(0.8)
        picture("colour-folded")

    # Two pages side by side: the row runs over both, the buttons over the left one.
    world(**{"layout.cards": True})
    left = sv.page("left"); right = sv.page("right")
    sv.sp("pair", id=right, **{"with": left}, side="right"); time.sleep(0.8)
    sv.cmd({"do": "ui", "folded": True}); time.sleep(0.8)
    t.ok("split: folded, at the start of the row", not at_rest()[0] and near(at_rest()[1], ROW), at_rest())
    picture("split-folded")
    sv.cmd({"do": "ui", "folded": False}); time.sleep(0.6)
    stays("split")
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
