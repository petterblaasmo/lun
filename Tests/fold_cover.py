#!/usr/bin/env python3
"""⌘S on a page slow to draw at its new size, in a hidden probe (idea 737).

Build first (`./build.sh`), then `python3 Tests/fold_cover.py`. It uses the
split suite's harness: started hidden in a world of its own, no window shown,
moved or resized, everything removed afterwards.

Folding the column gives the page its room. A page busy at a resize (a
large app, a page that works on resize) was drawn at its old size while the
column moved, and the room it grew into slid into the window as a block of
the web view's own ground, black in the dark theme, on the far side, until
the page caught up: seen frame by frame in an off-screen recording at 250
ms. The room is now covered in the page's own colour until WebKit has drawn
it (by its stage as the page grows with the slide, PinnedDrawing, or where
nothing slides by Browser.cover). Read through the bench's `foldtime`: covers laid, one there
while the column moves, none left once the page is drawn. Card, edge to
edge and Reduce Motion, where the column stands over the page until it is
drawn and then fades (column_fade.py).

And ⌘S with the column out over the page (the pointer at the edge brought
it): it stays where it is. It was put away for a frame, the page bare where
it had been with the window's buttons over it, and slid out again.
"""
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("fold-cover")
t = sv.T()

# 250 ms of work on every resize: drawn at the new size only after it.
BUSY = "window.addEventListener('resize',function(){var t=Date.now();while(Date.now()-t<250){}});1"


def check(label, slides=True):
    tab = sv.page("cover")
    sv.cmd({"do": "eval", "id": tab, "js": BUSY})
    time.sleep(0.3)
    a = sv.cmd({"do": "foldtime", "reduceMotion": not slides})
    passes = a["passes"]
    t.ok(f"{label}: folded", a["folded"], a)
    if not slides:
        t.ok(f"{label}: the room the page grew into was covered", any(p["covered"] for p in passes), [p["covered"] for p in passes][:12])
    if slides:
        # From the first pass the column has moved in: the page is asked
        # for its next size before that (PageRide.lead), with nothing bare.
        at = [p["column"] for p in passes if isinstance(p.get("column"), (int, float))]
        grown = [p for p in passes if p["folded"] and p["page"] > a["pageBefore"] + 0.5
                 and isinstance(p.get("column"), (int, float)) and p["column"] < at[0] - 0.5]
        t.ok(f"{label}: covered while the column slides",
             bool(grown) and grown[0]["covered"] >= 1, [(p["at"], round(p["page"]), p["covered"]) for p in passes][:12])
    t.ok(f"{label}: the cover goes once the page is drawn", a.get("coveredAfter") == 0, a.get("coveredAfter"))
    # Gone at once under Reduce Motion, the column left its place a
    # flat band of the page's ground until the page was drawn (idea 1254).
    # It waits for the page as the slide does, up to 0.12 s for this one.
    # Sliding, the page grows with the column (fold_flash.py).
    if not slides:
        gone = [p["at"] for p in passes if isinstance(p.get("column"), (int, float)) and p["column"] < 0]
        t.ok(f"{label}: the column waits for the page before it goes", bool(gone) and gone[0] >= 110, gone[:3])
    time.sleep(0.5)
    b = sv.cmd({"do": "foldtime"})
    t.ok(f"{label}: showing it lays none", not b["folded"] and b.get("covers") == 0, (b["folded"], b.get("covers")))
    time.sleep(0.6)


def from_peek(label):
    sv.cmd({"do": "foldtime"}); time.sleep(0.6)
    sv.cmd({"do": "columnscroll", "peek": True})
    a = sv.cmd({"do": "foldtime"})
    away = [(x["at"], x["folded"], x["peeking"]) for x in a["passes"] if x["folded"] and not x["peeking"]]
    t.ok(f"{label}: ⌘S on the column out over the page keeps it out", not a["folded"] and not away, away or a)
    xs = [x["column"] for x in a["passes"] if isinstance(x.get("column"), (int, float))]
    t.ok(f"{label}: …where it was, never put away on the way", bool(xs) and min(xs) > 0, xs[:8])
    time.sleep(0.6)


try:
    sv.setup(sidebar=True); sv.launch()
    check("card")
    from_peek("card")
    sv.quit()
    sv.setup(**{"sidebar": True, "layout.cards": False}); sv.launch()
    check("edge to edge")
    sv.quit()
    sv.setup(sidebar=True); sv.launch()
    check("Reduce Motion", slides=False)
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
