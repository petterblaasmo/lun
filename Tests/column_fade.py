#!/usr/bin/env python3
"""The column fades under the Mac's Reduce Motion, in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/column_fade.py`. It uses the
split suite's harness: started hidden in a world of its own, no window shown,
moved or resized, everything removed afterwards. Reduce Motion is only ever
told to this copy of the app (the bench's `reduceMotion`), never set on the
Mac.

With Reduce Motion off, ⌘S folds the column on its short springs, as it
always did. With it on, the column was there or gone in one frame while
everything else faded: a fade had been written for it, and hung on a switch
that was retired. Now it fades in 0.2 s where it stands, the window's buttons
with it, and is only then put off the window's edge; coming back it is put in
its place, still clear, and fades in.

The page has its room at once, laid out one time. What WebKit has yet to draw
of it is where the column still stands, and the column stands there, whole,
until the page is drawn, or for 0.12 s: gone before that, its place was a flat
band of the page's ground (idea 1254). `beside` and `under` in the bench's
`foldtime` are that band's width in sight, next to the column and in its
place; `shows` is how much of the column shows, 1 to 0. On both sides, card
and edge to edge, the column of icons, out over the page for a look, and on a
page that takes 250 ms over every size.
"""
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("column-fade")
t = sv.T()

# 250 ms of work on every resize: drawn at the new size only after it.
BUSY = "window.addEventListener('resize',function(){var t=Date.now();while(Date.now()-t<250){}});1"
# The card's gap on its far side, which a page folded edge to edge takes too.
GAP = 20


def fold(**more):
    a = sv.cmd({"do": "foldtime", **more})
    time.sleep(0.6)
    return a


def there(a): return [p for p in a["passes"] if isinstance(p.get("column"), (int, float))]
def shows(a): return [p for p in there(a) if isinstance(p.get("shows"), (int, float))]
def brief(ps, *keys): return [tuple(p.get(k) for k in ("at",) + keys) for p in ps][:16]


def faded(label, a, away, busy=False):
    """One ⌘S with Reduce Motion on, `away` or back."""
    lights = a["lights"] or {}
    ps = there(a)
    held = [p for p in ps if p["held"]]
    t.ok(f"{label}: {'folded' if away else 'out'}", a["folded"] == away, a["folded"])
    t.ok(f"{label}: the buttons fade, 0.2 s", lights.get("path") == "opacity" and abs(lights.get("duration", 0) - 0.2) < 0.01, lights)
    # Where it stands: at one place from the first pass to the last, but
    # for the turn that puts it there, still clear, as it comes back.
    at = [round(p["column"]) for p in held]
    places = [x for n, x in enumerate(at) if n == 0 or x != at[n - 1]]
    home = set(places[-1:])
    t.ok(f"{label}: the column never slides", len(places) == 1 or (not away and len(places) == 2), brief(held, "column"))
    off = [p for p in ps if not p["held"] and round(p["column"]) not in home]
    if away:
        t.ok(f"{label}: …it fades where it stood beside the page", bool(ps) and round(ps[0]["column"]) in home, (ps[:1], home))
        t.ok(f"{label}: …and is off the edge once faded", bool(off) and ps[-1] in off, brief(ps[-3:], "column", "held"))
        t.ok(f"{label}: …the buttons hidden with it, not before", a["passes"][-1]["lightsHidden"]
             and not any(p["lightsHidden"] for p in held if p["at"] < 200), brief(ps, "lightsHidden"))
    else:
        t.ok(f"{label}: …and stays in its place", not ps[-1]["held"] and round(ps[-1]["column"]) in home, brief(ps[-3:], "column", "held"))
        t.ok(f"{label}: …the buttons there with it", not a["passes"][-1]["lightsHidden"])
    seen = [p["shows"] for p in shows(a) if p["held"]]
    way = -1 if away else 1
    t.ok(f"{label}: a fade: through values between, one way only",
         any(0.05 < s < 0.95 for s in seen) and all((y - x) * way >= -0.02 for x, y in zip(seen, seen[1:])), seen[:24])
    widths = [round(a["pageBefore"])] + [round(p["page"]) for p in a["passes"]]
    t.ok(f"{label}: the page laid out once", sum(x != y for x, y in zip(widths, widths[1:])) == 1, sorted(set(widths)))
    # Idea 1254: the flat band. Never next to the column, and in its place
    # only while the column stands there whole, but for a page slower than
    # the wait.
    t.ok(f"{label}: no flat band beside the column", all(p["beside"] <= GAP for p in a["passes"]), brief(a["passes"], "beside"))
    if away and not busy:
        bare = [p for p in shows(a) if p["under"] > 0 and p["shows"] < 0.9]
        t.ok(f"{label}: nor in its place once it is going", not bare, brief(bare, "under", "shows"))
    if away and busy:
        went = [p["at"] for p in ps if p["held"] and not p["waits"]]
        t.ok(f"{label}: it stands there for as long as it waits", bool(went) and went[0] >= 110, went[:3])
    t.ok(f"{label}: nothing left over the page", a.get("coveredAfter") == 0, a.get("coveredAfter"))


def both(label, busy=False):
    faded(f"{label}, away", fold(reduceMotion=True), True, busy)
    faded(f"{label}, back", fold(), False, busy)


def halfway(label):
    """⌘S again on the way, both ways: back from where it was."""
    for away in (True, False):
        a = fold(again=0.17 if away else 0.1)
        way = "away" if away else "back"
        t.ok(f"{label}, turned back on its way {way}: it is as it was", a["folded"] != away, a["folded"])
        ps = there(a)
        seen = [p["shows"] for p in shows(a) if p["held"]]
        jumps = [(x, y) for x, y in zip(seen, seen[1:]) if abs(x - y) > 0.5]
        t.ok(f"{label}, turned back {way}: from how much of it showed, no blink", not jumps, seen[:30])
        t.ok(f"{label}, turned back {way}: its buttons as it is", a["passes"][-1]["lightsHidden"] == a["folded"], ps[-1:])
        t.ok(f"{label}, turned back {way}: at rest", not ps[-1]["held"] and not ps[-1]["waits"], ps[-1:])
        if away:
            fold()  # folded, for the way back
    fold()          # and out again


def look(label):
    """The folded column out over the page and back, which keeps its size."""
    fold()
    sv.cmd({"do": "columnscroll", "peek": True}); time.sleep(0.5)
    a = fold()      # ⌘S keeps it
    ps = there(a)
    t.ok(f"{label}: ⌘S on the column out for a look keeps it", not a["folded"] and all(p["column"] > 0 for p in ps), brief(ps, "column"))
    t.ok(f"{label}: …whole all the way", all(p["shows"] > 0.95 for p in shows(a)), brief(shows(a), "shows"))


def world(busy=False, side=None, **prefs):
    sv.setup(sidebar=True, **prefs); sv.launch()
    if side:
        sv.cmd({"do": "settings", "set": "tabs.layout", "value": side}); time.sleep(0.8)
    tab = sv.page("fade")
    if busy:
        sv.cmd({"do": "eval", "id": tab, "js": BUSY})
    time.sleep(0.3)


try:
    world()
    a = fold(reduceMotion=False)
    t.ok("Reduce Motion off: folded on a spring", a["folded"] and (a["lights"] or {}).get("kind") in ("spring", None), a["lights"])
    xs = {round(p["column"]) for p in there(a)}
    t.ok("Reduce Motion off: it slides", len(xs) > 2 and not any(p["held"] for p in a["passes"]), sorted(xs))
    b = fold()
    t.ok("Reduce Motion off: and back", not b["folded"] and not any(p["held"] for p in b["passes"]), b["folded"])
    both("card, on the left")
    halfway("card")
    look("card")
    a = fold(reduceMotion=False)
    t.ok("off again: it slides as before", a["folded"] and not any(p["held"] for p in a["passes"]), a["folded"])
    sv.quit()

    world(busy=True)
    both("a slow page", busy=True)
    sv.quit()

    world(side="right")
    both("on the right")
    sv.quit()

    world(**{"sidebar.icons": True})
    both("icons only")
    sv.quit()

    world(**{"layout.cards": False})
    both("edge to edge")
    sv.quit()

    world(**{"window.glass": True})
    both("on glass")
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
