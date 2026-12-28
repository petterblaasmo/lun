#!/usr/bin/env python3
"""The column's edge held, in a hidden probe: the page slides with it (#574).

Build first (`./build.sh`), then `python3 Tests/column_edge_held.py`. It uses
the split suite's harness: started hidden in a world of its own, no window
made, shown or brought forward, everything removed afterwards. Checked
through the bench (`edgetime`, the edge held a frame at a time, and `icons`
for the column's width): narrower or wider, the page is laid out once as
the edge is taken and then only slides with it, where it was resized every
40 points going narrower and its far side jumped; let go, it takes the
width it was let go at. Past the widest and the narrowest it gives a few
points, only slides the page and comes back to the limit. The cursor over
the edge isn't checked: a hidden probe has no pointer.
"""
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("column-edge-held")

# The least the column with titles is pulled to (Metrics.sideMin).
LEAST = 120
# The most (Metrics.sideMax), and what the edge gives sixty points past
# either (SideBar.give): eleven, or nothing under Reduce Motion.
MOST = 440
GIVES = 11

t = sv.T()


def column():
    """The column's width as kept and as drawn (the bench's `icons`)."""
    return sv.cmd({"do": "icons"})


def held(start, end, steps=24):
    """The edge held from `start` to `end`, a frame at a time: the page's
    own widths at every held step after the first, and every sample. The
    first sample is where the page is laid out once for the hold, a frame
    late; the last is after it is let go."""
    drawn = sv.cmd({"do": "edgetime", "from": start, "to": end, "steps": steps, "held": True})["drawn"]
    return {round(d["maxX"] - d["minX"]) for d in drawn[1:-1]}, drawn


def follows(drawn):
    """The page's near side as far from the edge at the last held step as
    at the first after the hold's layout: the first step is drawn a frame
    late, before the page is laid out once for the hold (see held), and
    now and then the second too, after a leap to where the hold starts."""
    return abs((drawn[-2]["minX"] - drawn[-2]["edge"]) - (drawn[2]["minX"] - drawn[2]["edge"])) <= 1


def kept(w, within=4):
    until = time.time() + within
    while column()["sideWidth"] != w and time.time() < until:
        time.sleep(0.15)
    return column()


try:
    sv.setup(sidebar=True)
    sv.launch()
    sv.page("a")
    time.sleep(0.6)

    sizes, drawn = held(340, 180)
    t.ok("held narrower: the page laid out once, then only slid", len(sizes) == 1, sizes)
    t.ok("held narrower: it follows the edge", follows(drawn), (drawn[0], drawn[-2]))
    st = kept(180)
    t.ok("let go: the width kept", st["sideWidth"] == 180, st["sideWidth"])
    t.ok("let go: the page laid out to it",
         abs(drawn[-1]["minX"] - drawn[-1]["edge"] - (drawn[-2]["minX"] - drawn[-2]["edge"])) <= 1, drawn[-1])

    sizes, drawn = held(180, 420)
    t.ok("held wider: the page laid out once, then only slid", len(sizes) == 1, sizes)
    t.ok("held wider: it follows the edge", follows(drawn), (drawn[0], drawn[-2]))
    st = kept(420)
    t.ok("let go wider: the width kept", st["sideWidth"] == 420, st["sideWidth"])

    # Down to the least width with titles kept, 120 since #767, and back out
    # of it: the page follows the edge there too, and the width is kept as
    # it is let go.
    sizes, drawn = held(180, LEAST)
    t.ok("held to the least width: the page laid out once, then only slid", len(sizes) == 1, sizes)
    t.ok("held to the least width: it follows the edge", follows(drawn), (drawn[0], drawn[-2]))
    st = kept(LEAST)
    t.ok("let go at the least width: kept", st["sideWidth"] == LEAST and st["columnWidth"] == LEAST, st)

    sizes, drawn = held(LEAST, 200)
    t.ok("held out of the least width: the page laid out once, then only slid", len(sizes) == 1, sizes)
    t.ok("held out of the least width: it follows the edge", follows(drawn), (drawn[0], drawn[-2]))
    st = kept(200)
    t.ok("let go out of the least width: kept", st["sideWidth"] == 200 and st["columnWidth"] == 200, st)

    # Past the widest, taken there: the edge gives, the page beside it goes
    # along with the width it has, and no row is built for it.
    def stands(d): return round(d["maxX"] - d["minX"])
    answer = sv.cmd({"do": "edgetime", "from": MOST, "to": MOST, "steps": 1, "held": False})
    rest = answer["drawn"][-1]
    answer = sv.cmd({"do": "edgetime", "from": MOST, "to": MOST + 60, "steps": 20, "held": True})
    drawn = answer["drawn"]
    past = [round(d["minX"] - rest["minX"], 1) for d in drawn[:-1]]
    t.ok(f"held past the widest: the edge stands {GIVES} points on", abs(past[-1] - GIVES) <= 1, past)
    t.ok("held past the widest: less and less", past == sorted(past) and past[len(past) // 2] > past[-1] / 2, past)
    t.ok("held past the widest: the page keeps its width", {stands(d) for d in drawn} == {stands(rest)},
         ({stands(d) for d in drawn}, stands(rest)))
    # The passes of the held steps: not the first, where the edge is taken,
    # nor those of it being let go.
    built = sum(p["rows"] for p in answer["passes"] if 60 < p["at"] < 250)
    t.ok("held past the widest: no row built again", built == 0, built)
    st = kept(MOST)
    t.ok("let go past the widest: the widest kept", st["sideWidth"] == MOST and st["columnWidth"] == MOST, st)
    t.ok("let go past the widest: the page back beside it", abs(drawn[-1]["minX"] - rest["minX"]) <= 1, drawn[-1])

    sizes, drawn = held(200, LEAST - 60)
    t.ok("held past the least: the page laid out once, then only slid", len(sizes) == 1, sizes)
    inset = drawn[-1]["minX"] - LEAST
    t.ok(f"held past the least: the edge stands {GIVES} points on",
         abs(LEAST - (drawn[-2]["minX"] - inset) - GIVES) <= 1, drawn[-2])
    t.ok("held past the least: nothing bare on the page's far side", drawn[-2]["maxX"] >= drawn[-1]["maxX"] - 1, drawn[-2:])
    # The page takes its new width and its new place in one pass: as every
    # pass ends, which is what is drawn, its far side reaches the window's.
    far = drawn[-1]["maxX"]
    bare = []
    for _ in range(4):
        passes = sv.cmd({"do": "edgetime", "from": LEAST, "to": LEAST - 60, "steps": 6, "held": True})["passes"]
        bare += [(p["at"], p["page"]) for p in passes if p["page"][1] < far - 1]
    t.ok("let go past the least: the page's far side never bare on the way back", not bare, bare)
    st = kept(LEAST)
    t.ok("let go past the least: the least kept", st["sideWidth"] == LEAST and st["columnWidth"] == LEAST, st)
finally:
    sv.finish()
t.done()
sys.exit(1 if t.failed else 0)
