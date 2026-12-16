#!/usr/bin/env python3
"""⌘S leaves the page exactly where it would have been without a slide.

Build first (`./build.sh`), then `python3 Tests/fold_rest.py`. A hidden probe
in a world of its own (split_view.py's harness), its window staged far off
every screen (Bench "foldframes") so that its pages draw.

The page goes with the column (PageRide), given sizes on the way that are
none of its own. Where each page is once the column rests is compared, to
the point, with where it is when the column is put there with no slide: at
every column width, on both sides, as a card and edge to edge, one page and
two. The page's own idea of its width (innerWidth) has to agree, so WebKit
has drawn it at that size too. Then what can come in the way: ⌘S pressed
fast, the window resized half way, full screen as the chrome has it, a page
busy at every resize, one that hangs, one asleep, another tab chosen.
"""
import sys
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("fold-rest")
t = sv.T()
pressed = []

BUSY = "window.addEventListener('resize',function(){var t=Date.now();while(Date.now()-t<%d){}});1"


def press():
    """⌘S's own action, not waited for: "foldtime" toggles at once and
    answers 0.7 s later, too late for a second press on the way."""
    asked = threading.Thread(target=lambda: sv.cmd({"do": "foldtime"}))
    asked.start(); pressed.append(asked)
    time.sleep(0.01)


def widen(width): sv.cmd({"do": "edgetime", "from": width, "to": width, "steps": 1, "held": False})
def folded(): return sv.cmd({"do": "probe"})["folded"]


def rest(wait=1.0):
    """Each page on screen, in the window, and its own width."""
    time.sleep(wait)
    while pressed: pressed.pop().join()
    return {i: (f["x"], f["y"], f["width"], f["height"]) for i, f in sv.frames(sv.sp("state")).items()}


def inner(ids): return {i: sv.ev(i, "innerWidth") for i in ids}


def still(on):
    sv.cmd({"do": "ui", "folded": on})
    return rest()


def same(label, got, want, drawn=True):
    t.ok(f"{label}: where it is with no slide", got == want and got, (got, want))
    if drawn:
        wide = inner(want)
        t.ok(f"{label}: and drawn so", all(abs(wide[i] - want[i][2]) < 1 for i in want), (wide, want))


def around(label):
    """Away and back, from and to each."""
    out, gone = still(False), still(True)
    t.ok(f"{label}: the column takes its room", out != gone, (out, gone))
    press(); same(f"{label}, back", rest(), out)
    press(); same(f"{label}, away", rest(), gone)
    sv.cmd({"do": "ui", "folded": False}); time.sleep(0.5)
    return out, gone


def stage(): sv.cmd({"do": "foldframes", "times": 2, "rest": 0.6})


try:
    sv.setup(sidebar=True, splitView=True)
    sv.launch()
    sv.cmd({"do": "resize", "width": 1200, "height": 760, "steps": 1})
    a = sv.page("a")
    stage()
    for side in ["left", "right"]:
        sv.cmd({"do": "ui", "side": side})
        for cards in [True, False]:
            sv.cmd({"do": "ui", "cards": cards})
            for width in [200, 233.5, 320]:
                widen(width)
                around(f"{side}, {'card' if cards else 'edge to edge'}, {width}")
    sv.cmd({"do": "ui", "side": "left", "cards": True}); widen(240)

    out, gone = around("before the rest")
    for n in range(2, 8):
        for gap in (0.0, 0.05, 0.12):
            was = folded()
            for _ in range(n):
                press(); time.sleep(gap)
            got = rest()
            t.ok(f"{n} presses, {gap} s apart: each counted", folded() == (was if n % 2 == 0 else not was))
            same(f"{n} presses, {gap} s apart", got, gone if folded() else out)
    if folded(): press(); time.sleep(1)

    for to in [(1000, 640), (1280, 820)]:
        press(); time.sleep(0.04)
        sv.cmd({"do": "resize", "width": to[0], "height": to[1], "steps": 8})
        got = rest()
        same(f"resized to {to} on the way", got, still(folded()))
    sv.cmd({"do": "resize", "width": 1200, "height": 760, "steps": 1}); time.sleep(0.5)
    if folded(): press(); time.sleep(1)

    press(); time.sleep(0.04)
    sv.cmd({"do": "ui", "fullscreen": True})
    got = rest()
    same("full screen on the way", got, still(folded()))
    press(); time.sleep(0.04)
    sv.cmd({"do": "ui", "fullscreen": False})
    got = rest()
    same("and out of it on the way", got, still(folded()))
    still(False)

    # Another tab, and back.
    b = sv.page("b"); stage()
    press(); time.sleep(0.06); sv.sp("select", id=a)
    same("another tab chosen on the way", rest(), {a: next(iter(gone.values()))})
    press(); time.sleep(0.06); sv.sp("select", id=b)
    same("and back to the first", rest(), {b: next(iter(out.values()))})

    # Two pages.
    sv.sp("pair", id=b, **{"with": a}, side="right"); time.sleep(1)
    stage()
    around("two pages")
    for n in (3, 4, 5):
        for _ in range(n): press(); time.sleep(0.05)
        got = rest()
        same(f"two pages, {n} presses", got, still(folded()))
    if folded(): press(); time.sleep(1)
    # Room for two only while the column is away.
    widen(320)
    sv.cmd({"do": "resize", "width": 640, "height": 600, "steps": 1}); time.sleep(0.5)
    print("   narrow:", around("two pages, too narrow with the column"))
    sv.cmd({"do": "resize", "width": 1200, "height": 760, "steps": 1})
    widen(240)
    sv.sp("detach", id=b); time.sleep(0.5)
    sv.quit()

    for work in (60, 150, 400):
        sv.setup(sidebar=True, splitView=True); sv.launch()
        sv.cmd({"do": "resize", "width": 1200, "height": 760, "steps": 1})
        c = sv.page("c"); stage()
        sv.cmd({"do": "eval", "id": c, "js": BUSY % work})
        out, gone = still(False), still(True)
        if folded(): press()
        same(f"busy {work} ms, back", rest(2.5), out)
        for n in (1, 2, 3, 5):
            for _ in range(n): press(); time.sleep(0.08)
            got = rest(3)
            same(f"busy {work} ms, {n} presses", got, gone if folded() else out)
        sv.quit()

    # Hung for longer than anything waits: in its place all the same, and
    # right once it is back.
    sv.setup(sidebar=True, splitView=True); sv.launch()
    sv.cmd({"do": "resize", "width": 1200, "height": 760, "steps": 1})
    d = sv.page("d"); stage()
    gone = still(True); out = still(False)
    sv.cmd({"do": "eval", "id": d, "js": "setTimeout(function(){var t=Date.now();while(Date.now()-t<5000){}},50);1"})
    time.sleep(0.1)
    press()
    same("hung, away", rest(2.4), gone, drawn=False)
    same("hung, then back to life", rest(4), gone)
    # Asleep, and woken on the way.
    e = sv.page("e"); sv.cmd({"do": "sleep", "id": d, "hand": True}); time.sleep(0.5)
    sv.sp("select", id=d); time.sleep(0.03); press()
    same("woken as it slides", rest(2), {d: next(iter(out.values()))})
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
