#!/usr/bin/env python3
"""#1344: the + at the far end of the column's foot: New Space… in its menu
makes a new space, as New Space… in the space's menu does.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/space_new_plus.py`.
It uses the split suite's harness: started hidden in a world of its own, no
window made, shown or brought forward, everything removed afterwards.

With Spaces on and three spaces, the + is drawn at the foot, as large as a
space's button. New Space… brings the new space's card, with nothing made
yet; Escape puts the card away and leaves the spaces as they were. A second
time brings it back. With Spaces off the + is still there, New Space… in it:
its card alone turns nothing on, and the space made does.
Its menu's line is run as a choice runs it: a hidden probe's window takes no
click on a SwiftUI button (NewSpaceButtonTests clicks it).

LUN_APP=<path to a Lun.app> runs it against another build (the one before
the change, to see it fail). LUN_PICTURES=<folder> also saves the window, light
and dark, as window-light.png and window-dark.png there.
"""
import os
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("space-new-plus")
if os.environ.get("LUN_APP"):
    sv.APP = os.environ["LUN_APP"]
t = sv.T()


def space(**f): return sv.cmd({"do": "space", **f})


def settle(want, within=4):
    """The spaces again until `want` holds of them."""
    until = time.time() + within
    st = space()
    while not want(st) and time.time() < until:
        time.sleep(0.15); st = space()
    return st


def press():
    """New Space… in the +'s menu, as a choice runs it (bench space
    plus). A hidden probe's window hands a click to no SwiftUI button, the
    space dots' or any other, through the app or straight to the view under
    it; NewSpaceButtonTests clicks it in a window of its own."""
    sv.cmd({"do": "space", "action": "plus"})


def escape():
    sv.cmd({"do": "press", "code": 53, "chars": "\u001b"})


def pictures(folder):
    """The whole window, light and dark, from the hidden window's own
    drawing, as window-light.png and window-dark.png."""
    os.makedirs(folder, exist_ok=True)
    for look in ("light", "dark"):
        sv.cmd({"do": "ui", "look": look}); time.sleep(1.2)
        sv.cmd({"do": "picture", "path": os.path.join(folder, f"window-{look}.png"), "page": False})
    sv.cmd({"do": "ui", "look": "system"})


try:
    sv.setup(sidebar=True); sv.launch()
    sv.page("a")
    sv.cmd({"do": "ui", "spaces": True})
    while len(space()["spaces"]) < 3:
        space(action="new", name=f"Space {len(space()['spaces']) + 1}")
    space(action="go", index=1); time.sleep(1)
    st = settle(lambda st: len(st.get("plus") or []) == 4)
    names = [s["name"] for s in st["spaces"]]
    t.ok("three spaces, the first on screen", len(names) == 3 and st["current"] == names[0], (names, st["current"]))
    plus = st.get("plus") or []
    t.ok("the + is drawn at the foot", len(plus) == 4, st.get("plus"))
    if len(plus) == 4:
        t.ok("as large as a space's button", round(plus[2]) == 26 and round(plus[3]) == 26, plus)

    if os.environ.get("LUN_PICTURES"):
        pictures(os.environ["LUN_PICTURES"])
        st = settle(lambda st: len(st.get("plus") or []) == 4)
        plus = st.get("plus") or []

    if len(plus) == 4:
        before = [s["id"] for s in st["spaces"]]
        press()
        st = settle(lambda st: st["making"])
        t.ok("pressed, it brings the new space's card", st["making"], st["making"])
        t.ok("and makes nothing until it is named", [s["id"] for s in st["spaces"]] == before, [s["name"] for s in st["spaces"]])

        escape()
        st = settle(lambda st: not st["making"])
        t.ok("Escape puts the card away", not st["making"], st["making"])
        t.ok("and the spaces are as they were", [s["id"] for s in st["spaces"]] == before, [s["name"] for s in st["spaces"]])

        press()
        st = settle(lambda st: st["making"])
        t.ok("a second press brings it back", st["making"], st["making"])
        escape()
        st = settle(lambda st: not st["making"])
        t.ok("and Escape puts it away again", not st["making"] and len(st["spaces"]) == 3, (st["making"], len(st["spaces"])))
    else:
        t.ok("pressed, the + brings the new space's card", False, "no + to press")

    sv.cmd({"do": "ui", "spaces": False})
    time.sleep(1); st = space()
    t.ok("Spaces off: the + is still there", len(st.get("plus") or []) == 4, st.get("plus"))
    press()
    st = settle(lambda st: st["making"])
    t.ok("and New Space… brings the card", st["making"], st["making"])
    escape()
    st = settle(lambda st: not st["making"])
    t.ok("Escape puts it away, with Spaces still off", not st["making"] and not st["on"], (st["making"], st["on"]))
    space(action="new", name="Made")
    st = settle(lambda st: st["on"])
    t.ok("one made turns Spaces on, and is in front", st["on"] and st["current"] == "Made" and len(st["spaces"]) == 4,
         (st["on"], st["current"], [s["name"] for s in st["spaces"]]))
finally:
    t.done()
    sv.finish()
sys.exit(1 if t.failed else 0)
