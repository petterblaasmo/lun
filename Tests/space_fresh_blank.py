#!/usr/bin/env python3
"""A space with nothing in front shows its empty tab on the way in (#1245).

Build first (`./build.sh`), then `python3 Tests/space_fresh_blank.py`. A
hidden probe (spaces on, Start with a fresh window off) gets a second space
with a pin and an empty tab in front, then is quit and opened again: the
empty tab isn't kept, so the space comes back with nothing in front, the
row a fresh start leaves.

- mid-swipe into it, the space coming in is drawn with an empty tab in
  front, as it will be once it lands, not with its pin alone (the New Tab
  row used to pop in a second after the rows stopped);
- once it lands, that same empty tab is the one in front: no second one.

Nothing here makes, shows or brings forward a window.
"""
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("space-fresh-blank")


def space(**f): return sv.cmd({"do": "space", **f})


def state(): return sv.sp("state")


def front():
    st = state()
    return next((x for x in st["tabs"] if x["id"] == st["activeID"]), None), st


def blanks(st): return [x for x in st["tabs"] if x.get("blank")]


def main():
    t = sv.T()
    try:
        sv.setup(**{"spaces": True, "start.fresh": False})
        sv.launch()
        space(action="new", name="Two")
        time.sleep(0.8)
        t.ok("in the second space", space()["current"] == "Two")
        pin = sv.page("alpha")
        sv.cmd({"do": "pin", "id": pin}); time.sleep(0.3)
        sv.sp("newTab"); time.sleep(0.5)
        blank, st = front()
        t.ok("an empty tab in front, beside the pin", blank and blank["blank"], blank)
        space(action="go", index=1); time.sleep(0.8)

        # The empty tab isn't kept: after a relaunch the space has its pin
        # and nothing in front.
        sv.quit(); time.sleep(1); sv.launch(); time.sleep(1)
        t.ok("back in the first space after a relaunch", space()["current"] != "Two")

        r = space(action="hold", dx=-30)
        d = r.get("drawn", {}).get("Two", {})
        coming = d.get("active", "")
        t.ok("mid-swipe, the space coming in is drawn with an empty tab in front",
             r.get("swipe", 0) != 0 and coming != "" and coming in d.get("loose", []), d)
        space(action="release"); time.sleep(1.5)
        if space()["current"] != "Two":
            space(action="go", index=2); time.sleep(1)
        f, st = front()
        t.ok("landed: an empty tab in front", f and f["blank"], f)
        t.ok("the one it was drawn with, not another", f and f["id"] == coming, (f, coming))
        t.ok("and only one empty tab in the space", len(blanks(st)) == 1, [x["id"] for x in blanks(st)])
    finally:
        t.done()
        sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
