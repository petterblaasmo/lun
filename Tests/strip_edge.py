#!/usr/bin/env python3
"""The tabs across the top, put away with ⌘S and brought back at the top edge.

Build first (`./build.sh`), then `python3 Tests/strip_edge.py`. A hidden
probe in a world of its own, its window staged off every screen. The pointer
is told where it is (bench `edgepointer`), and the folded tabs' own watch
does the rest (Fold.follow): in a window; and in full screen as told (bench
`seam`, `ui` fullscreen and reveal), where macOS's menu bar and title bar
come down over the top 60 points and push the strip under them (#1713). What
macOS does by itself at the top of a real full screen is checked by hand.
"""
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import keyboard  # noqa: E402
import split_view as sv  # noqa: E402

sv.use("strip-edge")
REVEAL = 60.0


def point(down, x=500, wait=0.5): return sv.cmd({"do": "edgepointer", "x": x, "down": down, "wait": wait})["peeking"]
def reveal(by): sv.cmd({"do": "ui", "reveal": by}); time.sleep(0.6)


def main():
    t = sv.T()
    s = keyboard.code("s")
    try:
        sv.setup(sidebar=False)
        sv.launch()
        page = sv.page("strip")
        sv.cmd({"do": "resize", "width": 1200, "height": 760, "steps": 1})
        sv.cmd({"do": "layershot", "path": f"{sv.SUPPORT}/staged", "stage": True, "frames": 1, "scale": 1})
        point(400)
        tall = sv.ev(page, "innerHeight")
        press = sv.cmd({"do": "keyeq", "code": s, "chars": "s"})
        time.sleep(0.6)
        t.ok("⌘S puts the strip away", press["folded"] == [False, True], press)
        t.ok("…and the page has its room", sv.ev(page, "innerHeight") > tall, (tall, sv.ev(page, "innerHeight")))

        t.ok("in a window: resting at the top edge brings it out", point(2))
        t.ok("…it stays while the pointer is on it", point(25))
        t.ok("…and goes once the pointer is off it", not point(200))

        sv.cmd({"do": "seam", "fullScreen": True})
        sv.cmd({"do": "ui", "fullscreen": True}); time.sleep(0.6)
        t.ok("full screen: against the very top brings it out", point(0))
        reveal(REVEAL)
        t.ok("…it stays with the pointer on the menu bar over it", point(12))
        t.ok("…and on the title bar's row", point(50))
        t.ok("…and on the strip, under them", point(REVEAL + 20))
        reveal(0.0)
        t.ok("the menu bar gone up again, it waits for the pointer to follow it", point(REVEAL + 21))
        t.ok("…on it where it lies now", point(20))
        t.ok("…and goes once the pointer is off it", not point(REVEAL + 20))

        reveal(REVEAL)
        t.ok("the menu bar down already: the top still brings it out", point(3))
        t.ok("…and it goes with the pointer in the page", not point(REVEAL + 200))
        reveal(0.0)
        press = sv.cmd({"do": "keyeq", "code": s, "chars": "s"})
        t.ok("⌘S brings it back to stay", press["folded"] == [True, False], press)
    finally:
        t.done(); sv.finish()
    return 1 if t.failed else 0


if __name__ == "__main__":
    sys.exit(main())
