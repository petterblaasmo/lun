#!/usr/bin/env python3
"""⌘S without a flash of empty page, in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/fold_flash.py`. It uses the
split suite's harness: started hidden in a world of its own, no window shown,
moved or resized, everything removed afterwards.

Hiding the column gives the page the column's room. Given it as the slide
started, the page grew while it slid, and the part WebKit had not drawn yet
at the new size came in from the far edge as a bar of the web view's own
ground, black or white with the theme. For a while the page took its new
size before the column moved and kept it through the slide, a header's ends
off the card until it stopped (fold_settle.py). Then it grew and shrank
with the slide, at every frame, which a heavy page couldn't keep up with.
Now it is held at the larger of its two sizes through the slide
(Browser.holdPage): it grows once as the column starts going away and
narrows once as the column lands coming back, the card alone moving
meanwhile, and its stage covers what WebKit has yet to draw in the page's
own colour, its own ground left on (PinnedDrawing). Read through the
bench's `foldtime`: the page's width,
whether the column is folded and what covers the page at the end of each
pass of the main run loop.
"""
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("fold-flash")
t = sv.T()


def fold():
    return sv.cmd({"do": "foldtime"})


def check(label):
    a = fold()
    passes = a["passes"]
    widths = [p["page"] for p in passes]
    t.ok(f"{label} hide: folded", a["folded"], a)
    final = widths[-1] if widths else 0
    t.ok(f"{label} hide: the page is wider", final > a["pageBefore"], (a["pageBefore"], final))
    def once(seq, sign):
        """Widths through the slide: one change, the right way."""
        return len(set(round(w) for w in seq)) <= 2 and all((b - a) * sign >= -0.5 for a, b in zip(seq, seq[1:]))
    def changed(passes):
        """When the page took its other width, in ms after the press."""
        first = round(passes[0]["page"]) if passes else 0
        return next((p["at"] for p in passes if round(p["page"]) != first), None)
    widths = [p["page"] for p in passes]
    t.ok(f"{label} hide: the page grows once, as the slide starts", once(widths, 1) and (changed(passes) or 0) <= 60,
         [(p["at"], round(p["page"]), p["folded"]) for p in passes][:40])
    t.ok(f"{label} hide: the page's own ground kept, never drawn clear",
         not any(p.get("clear") for p in passes), [p for p in passes if p.get("clear")][:3])
    time.sleep(0.6)
    b = fold()
    passes = b["passes"]
    t.ok(f"{label} show: out", not b["folded"], b)
    widths = [p["page"] for p in passes]
    t.ok(f"{label} show: the page narrows once, as the column lands",
         once(widths, -1) and widths[-1] <= b["pageBefore"] - 100 and (changed(passes) or 0) >= 100,
         [(p["at"], round(p["page"]), p["folded"]) for p in passes][:40])
    time.sleep(0.6)


def twice(label):
    a = sv.cmd({"do": "foldtime", "twice": True})
    t.ok(f"{label} ⌘S twice at once: the column stays, the page at its size",
         not a["folded"] and not a["passes"][-1]["away"] and a["passes"][-1]["page"] == a["pageBefore"],
         [(p["at"], p["page"], p["folded"], p["away"]) for p in a["passes"]][-3:])
    time.sleep(0.4)


try:
    sv.setup(sidebar=True); sv.launch()
    sv.page("flash")
    check("card")
    twice("card")
    sv.quit()
    sv.setup(**{"sidebar": True, "layout.cards": False}); sv.launch()
    sv.page("flash")
    check("edge to edge")
    twice("edge to edge")
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
