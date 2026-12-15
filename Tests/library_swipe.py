#!/usr/bin/env python3
"""The Library as the page before the first space, in a hidden probe.

Build first (`./build.sh debug`), then `python3 Tests/library_swipe.py`.
Two-finger strokes over the column are made up as the trackpad sends them
(Bench "spacestroke"): past the first space they bring the Library, back
the other way they put it away, a short one does neither, and from another
space they still go to the space before. Then the button at the foot, from
the first space and from the last. Nothing is shown on screen.
"""
import json
import os
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("library-swipe")
IDS = [sv.FIRST_SPACE.upper()] + [f"5E4C0000-0000-4000-8000-0000000000E{i}" for i in range(1, 3)]


def world():
    os.makedirs(sv.SUPPORT, exist_ok=True)
    json.dump([{"id": x, "name": f"S{k}", "colour": k + 1, "sharesSignIns": True} for k, x in enumerate(IDS)],
              open(f"{sv.SUPPORT}/spaces.json", "w"))
    for k, x in enumerate(IDS):
        name = "session.json" if k == 0 else f"session-{x}.json"
        json.dump({"tabs": [{"url": f"{sv.BASE}/s{k}-{i}", "title": f"s{k} {i}"} for i in range(4)], "active": 0},
                  open(f"{sv.SUPPORT}/{name}", "w"))


def stroke(dx, **f):
    """`dx` in points as the rows move. AppKit reads the bench's own events
    at eight times the distance they were made with."""
    r = sv.cmd({"do": "spacestroke", "glide": 0, "dx": dx / 8, **f})
    time.sleep(0.6)
    return r


def state():
    """A stroke that goes nowhere: where the window stands."""
    r = sv.cmd({"do": "spacestroke", "dx": 0.0001, "steps": 2, "ms": 2, "glide": 0})
    return r["library"], r["space"], r["samples"][-1][1]


def main():
    t = sv.T()
    try:
        sv.setup(sidebar=True, spaces=True)
        world()
        sv.launch()
        time.sleep(1.5)

        r = stroke(dx=130, steps=10, ms=150)
        t.ok("past the first space: the Library", (r["library"], r["space"]) == ("open", 0), (r["library"], r["space"]))
        far = max(s[1] for s in r["samples"])
        t.ok("a whole page, and no further", abs(far - r["width"]) < 2, (far, r["width"]))
        t.ok("then the rows are back in their place under it", r["samples"][-1][1] == 0, r["samples"][-1])

        r = stroke(dx=40, steps=10, ms=600)
        t.ok("further the same way: it stays", (r["library"], r["space"]) == ("open", 0), (r["library"], r["space"]))
        r = stroke(dx=-40, steps=10, ms=600)
        t.ok("a little way off it: it stays", (r["library"], r["space"]) == ("open", 0), (r["library"], r["space"]))
        r = stroke(dx=-130, steps=10, ms=150)
        t.ok("back: the first space, not the one after", (r["library"], r["space"]) == ("away", 0), (r["library"], r["space"]))

        r = stroke(dx=40, steps=10, ms=600)
        t.ok("a short stroke toward it: back to the rows", (r["library"], r["samples"][-1][1]) == ("away", 0), r["library"])
        r = stroke(dx=45, steps=5, ms=50)
        t.ok("a flick brings it", r["library"] == "open", r["library"])

        r = stroke(dx=-45, steps=5, ms=50)
        t.ok("a flick puts it away", (r["library"], r["space"]) == ("away", 0), (r["library"], r["space"]))
        r = stroke(dx=-130, steps=10, ms=150)
        t.ok("on to the second space as before", (r["library"], r["space"]) == ("away", 1), (r["library"], r["space"]))
        r = stroke(dx=130, steps=10, ms=150)
        t.ok("back from it: the first space, not the Library", (r["library"], r["space"]) == ("away", 0), (r["library"], r["space"]))

        sv.cmd({"do": "ui", "libraryButton": True}); time.sleep(1.2)
        t.ok("the button brings it", state() == ("open", 0, 0), state())
        sv.cmd({"do": "ui", "libraryButton": True}); time.sleep(1.2)
        t.ok("and puts it away", state() == ("away", 0, 0), state())

        stroke(dx=-130, steps=10, ms=150); stroke(dx=-130, steps=10, ms=150)
        sv.cmd({"do": "ui", "libraryButton": True}); time.sleep(1.2)
        t.ok("from the last space too", state() == ("open", 2, 0), state())
        r = stroke(dx=-130, steps=10, ms=150)
        t.ok("a stroke off it there: back to that space", (r["library"], r["space"], r["making"]) == ("away", 2, False),
             (r["library"], r["space"], r["making"]))
        r = stroke(dx=130, steps=10, ms=150)
        t.ok("a stroke back from there is to the space before", (r["library"], r["space"]) == ("away", 1), (r["library"], r["space"]))
    except Exception as error:
        t.ok("ran to the end", False, error)
    finally:
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
