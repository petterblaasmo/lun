#!/usr/bin/env python3
"""The floating video dragged from one display to the next (#1398).

Build first (`./build.sh`), then `python3 Tests/float_displays.py`. The
window is opened off every screen and dragged through the bench, on one
made-up 1440x900 display and then on two side by side: with two it goes over
with the pointer and settles wholly on the one it is let go on, with one it
is held at the edge.
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("float-displays")
t = sv.T()


def drag(two, dx):
    sv.cmd({"do": "float", "action": "screens", "two": two})
    sv.cmd({"do": "float", "action": "place", "args": [500, 326]})
    got = sv.cmd({"do": "float", "action": "drag", "args": [dx, 0, abs(dx) // 10]})
    print(f"  {'two' if two else 'one'} display(s), {dx:+d}: off {got['off']}, longest step {got['jump']}, "
          f"held {got['held']}, let go {got['x'], got['y']}")
    return got


try:
    sv.setup()
    sv.launch()
    up = sv.cmd({"do": "float", "action": "up"})
    t.ok("the window is up, off screen", up.get("showing") is True, up)
    side = 1440 - 6 - sv.cmd({"do": "float", "action": "screens"})["width"]

    over = drag(True, 1440)
    t.ok("two displays: it stays with the pointer all the way over", over["off"] <= 1, over)
    t.ok("and never jumps", over["jump"] <= 11, over)
    t.ok("and stays where it is let go", [over["x"], over["y"]] == [1940, 326], over)
    near = drag(True, 700)
    t.ok("let go between them, the pointer on the first: wholly on it", [near["x"], near["y"]] == [side, 326], near)
    far = drag(True, 740)
    t.ok("let go between them, the pointer on the second: wholly on it", [far["x"], far["y"]] == [1446, 326], far)

    one = drag(False, 800)
    t.ok("one display: held at its edge", side < one["held"][0] <= side + 28, one)
    t.ok("and back in as it is let go", [one["x"], one["y"]] == [side, 326], one)
    out = drag(True, -800)
    t.ok("two displays: held at the side with nothing past it", -22 <= out["held"][0] < 6 and out["x"] == 6, out)
finally:
    t.done()
    sv.finish()
sys.exit(1 if t.failed else 0)
