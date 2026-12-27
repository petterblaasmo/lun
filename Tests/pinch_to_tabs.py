#!/usr/bin/env python3
"""Two fingers together on a page lead to all the tabs, unless the page
uses the pinch itself.

Build first (`./build.sh`), then `python3 Tests/pinch_to_tabs.py`. It uses
the split suite's harness: started hidden, no window shown, everything
removed afterwards. The window is staged off every screen, so that WebKit
and the grid draw. The pinch goes in as a trackpad's events would (bench
"pinch"), and the page answers it for real: it is WebKit's hook for what a
page leaves alone that is tried here.
"""
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("pinch-to-tabs")

IN = [-0.02, -0.04] + [-0.06] * 7   # 0.48 together: past the line
# What a page does with a pinch, and whether it is then the page's.
PAGES = {
    "that does nothing with it": ("", False),
    "that only listens": ("addEventListener('gesturechange',function(){});", False),
    "that prevents gesturestart": ("addEventListener('gesturestart',function(e){e.preventDefault()},{passive:false});", True),
    "that prevents gesturechange": ("addEventListener('gesturechange',function(e){e.preventDefault()},{passive:false});", True),
    "that prevents the wheel with ⌃": ("addEventListener('wheel',function(e){if(e.ctrlKey)e.preventDefault()},{passive:false});", True),
    "that prevents every wheel": ("document.documentElement.addEventListener('wheel',function(e){e.preventDefault()},{passive:false});", True),
}
COUNT = "window.heard=0;addEventListener('gesturechange',function(){heard++},{passive:true,capture:true});"


def pinch(steps=(), **more):
    return sv.cmd({"do": "pinch", "steps": list(steps), **more})


def grid():
    return sv.cmd({"do": "switcher"})


def fresh(id, script=""):
    """The page anew, with `script` in it."""
    sv.ev(id, "location.reload()")
    time.sleep(0.6)
    sv.ev(id, COUNT + script + ";1")


def main():
    t = sv.T()
    try:
        sv.setup(sidebar=True)
        sv.launch()
        ids = [sv.page(name) for name in "abcdef"]
        here = ids[2]
        sv.sp("select", id=here)
        with tempfile.TemporaryDirectory() as folder:
            sv.cmd({"do": "layershot", "stage": True, "frames": 1, "path": f"{folder}/x", "reduceMotion": False})
        time.sleep(0.5)

        for name, (script, keeps) in PAGES.items():
            if keeps:
                # After one that was taken from the same view: left without
                # its end, it cost the next page its own pinch.
                fresh(here)
                t.ok("a pinch taken just before", pinch(IN, after=900)["grid"])
                sv.cmd({"do": "switcher", "all": True})
            fresh(here, script)
            r = pinch(IN, after=900)
            # Nothing at all from a page whose process WebKit has ended.
            heard = int(sv.ev(here, "heard") or -1)
            if keeps:
                t.ok(f"a page {name} keeps it", not r["grid"] and not r["flying"] and heard >= 8, (r, heard))
                t.ok("…and isn't stretched", abs(r["magnification"] - 1) < 0.001, r["magnification"])
            else:
                t.ok(f"a page {name} goes to its card", r["grid"] and not r["flying"] and r["taps"] == ["latch"], (r, heard))
                t.ok("…and lives on", heard > 0, heard)
                t.ok("…carried from its place, and never back", r["way"][0] > 0.3 and all(b >= a - 0.02 for a, b in zip(r["way"], r["way"][1:])), r["way"])
                pinched = grid()
                sv.cmd({"do": "switcher", "all": True})
                time.sleep(0.2)
                sv.cmd({"do": "switcher", "all": True})
                time.sleep(0.6)
                asked = grid()
                t.ok("…in the grid Show All Tabs opens", all(pinched[k] == asked[k] for k in ("candidates", "selected", "panel", "cards")), (pinched, asked))
                sv.cmd({"do": "switcher", "all": True})
                time.sleep(0.2)

        # A page busy as the fingers come down answers when they are gone.
        fresh(here, "addEventListener('gesturestart',function(){var e=performance.now()+700;while(performance.now()<e);});")
        r = pinch(IN, after=1200)
        t.ok("a page that doesn't answer in time isn't taken from", not r["grid"] and r["magnification"] == 1, r)

        fresh(here)
        r = pinch([-0.02, -0.04, -0.06], after=700)
        t.ok("a small pinch in comes to nothing", not r["grid"] and not r["flying"] and r["taps"] == [], r)
        r = pinch(IN + [0.06] * 5, after=700)
        t.ok("back again before letting go: nothing either", not r["grid"] and r["taps"] == ["latch", "unlatch"], r)
        r = pinch(IN, end="cancel", after=700)
        t.ok("cancelled: the page again", not r["grid"] and not r["flying"], r)

        r = pinch([0.05, 0.1, 0.1], after=700)
        t.ok("fingers spread zoom the page, as ever", r["magnification"] > 1.1 and not r["grid"], r)
        big = r["magnification"]
        r = pinch(IN[:5], after=700)
        t.ok("a zoomed page takes its pinch in", r["magnification"] < big and not r["grid"], r)
        sv.cmd({"do": "magnify", "id": here, "scale": 1})
        r = pinch([-0.03, -0.03, -0.03, 0.05, 0.05, 0.1, 0.1], after=700)
        t.ok("in and then out past where it began: WebKit's zoom after all", r["magnification"] > 1.05 and not r["grid"], r)
        sv.cmd({"do": "magnify", "id": here, "scale": 1})

        # Let go, and caught on its way back. A hidden window gets no frames,
        # and is stepped on from a twentieth of a second.
        r = pinch(IN[:5], after=100)
        t.ok("let go too soon, it goes straight back", all(b <= a for a, b in zip(r["way"], r["way"][1:])), r["way"])
        caught = pinch([], end="hold", after=200)
        t.ok("a page on its way is held where it is", caught["flying"] and 0 < caught["progress"] < r["way"][0], (r["way"], caught["progress"]))
        t.ok("…still, under still fingers", max(caught["way"]) - min(caught["way"]) < 0.001, caught)
        r = pinch([-0.06] * 3, more=True, after=700)
        t.ok("…and goes the other way with them", r["grid"] and not r["flying"], r)

        # Spread on the grid.
        r = pinch([0.05] * 3, after=700)
        t.ok("a little apart on the grid: still the grid", r["grid"] and not r["flying"], r)
        r = pinch([0.05] * 9, after=900)
        t.ok("apart on the grid: the page again", not r["grid"] and not r["flying"] and r["active"] == here, r)
        sv.cmd({"do": "switcher", "all": True})
        time.sleep(0.4)
        cards = grid()["cards"]
        x, y, w, h = cards[ids[4]]
        r = pinch([0.05] * 9, x=x + w / 2, y=y + h / 2, after=1200)
        t.ok("…or the page whose card is under them", not r["grid"] and not r["flying"] and r["active"] == ids[4], r)

        sv.sp("select", id=here)
        time.sleep(0.4)
        r = pinch(IN, reduceMotion=True, end="hold")
        t.ok("Reduce Motion: nothing travels", not r["grid"] and not r["flying"] and r["taps"] == ["latch"], r)
        r = pinch([], more=True, after=500)
        t.ok("…and the grid comes as the fingers let go", r["grid"] and r["progress"] == 1, r)
    finally:
        t.done(); sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
