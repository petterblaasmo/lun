#!/usr/bin/env python3
"""A page opened beside another and closed again, read on every frame drawn
(`split` film, SplitFrames) in a hidden probe. Under a minute.

Build first (`./build.sh debug`), then `python3 Tests/split_slide.py`. The
split suite's harness: started hidden, nothing shown, everything removed
afterwards.

Checked: each page goes from where it was to where it is laid out in one
move, never back and never by a jump, whichever side the other page comes
and goes on, one above the other as side by side; the page coming or going
stands still in its own place; two swapped and two turned go the same way, each
straight to its new place; the end is where the live pages stand, with nothing
left over them; and under Reduce Motion nothing travels at all. Then, in a picture half way put together as
the window server does it: the page is where it was, its top left corner
kept, and over the page it uncovers or covers.
"""
import struct
import sys
import time
import zlib
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("split-slide")
t = sv.T()


def film(name, act, reduce=False):
    """What `act` looked like: for each page, by the start of its id, its
    place and size as drawn on each frame, and where it ended."""
    r = sv.cmd({"do": "split", "action": "film", "act": act, "seconds": 0.8, "settle": 0.4, "reduceMotion": reduce})
    if "frames" not in r:
        t.ok(f"{name}: filmed", False, r)
        return {}
    pages = {}
    for frame in r["frames"]:
        for p in frame["pages"]: pages.setdefault(p["id"], []).append(p)
    t.ok(f"{name}: nothing left over the pages", r["end"].get("pictures") == [], r["end"])
    return pages


def key(id): return id[:8].lower()


def moves(name, seen, id):
    """That page `id` went one way to its place, over many frames."""
    looks = seen.get(key(id), [])
    for axis, i in (("left edge", 0), ("top edge", 1), ("width", 2), ("height", 3)):
        v = [p["drawn"][i] for p in looks]
        if len(v) < 2: t.ok(f"{name}: drawn", False, v); return
        steps = [b - a for a, b in zip(v, v[1:])]
        whole = abs(v[-1] - v[0])
        t.ok(f"{name}: its {axis} goes one way", all(s >= -0.1 for s in steps) or all(s <= 0.1 for s in steps), v)
        t.ok(f"{name}: …to where it is laid out", abs(v[-1] - looks[-1]["laid"][i]) < 0.1, (v[-1], looks[-1]["laid"]))
        # A busy Mac drops frames; a jump is most of the way at once.
        if whole > 1: t.ok(f"{name}: …and never by a jump", max(map(abs, steps)) < whole * 0.6, v)


def still(name, seen, id):
    places = {tuple(round(x) for x in p["drawn"]) for p in seen.get(key(id), [])}
    t.ok(f"{name}: the other page stands in its own place", len(places) <= 1, places)


def greens(act, at=0.12, down=False):
    """The green boxes of /tall in the window, `at` seconds into `act`: each
    one's left and right edge, in points, across the row that has most; or
    with `down` its top and bottom edge, down the middle of the first."""
    path = f"{sv.SUPPORT}/split-slide.png"
    sv.cmd({"do": "split", "action": "film", "act": act, "seconds": 0.6, "settle": 0.4, "at": at, "path": path, "scale": 1,
            "reduceMotion": False})
    data, pos, packed = open(path, "rb").read(), 8, b""
    while pos < len(data):
        size, kind = struct.unpack(">I4s", data[pos:pos + 8])
        if kind == b"IHDR": width, height, _, colour = struct.unpack(">IIBB", data[pos + 8:pos + 18])
        if kind == b"IDAT": packed += data[pos + 8:pos + 8 + size]
        pos += 12 + size
    raw, each = zlib.decompress(packed), 4 if colour == 6 else 3
    stride, last, best, rows = width * each, bytearray(width * each), [], []
    def green(line, x):
        r, g, b = line[x * each:x * each + 3]
        return g > 130 and r < 90 and b < 90
    def boxes(along):
        """Where what is green begins and ends, of these."""
        runs, start = [], None
        for x, on in enumerate([*along, False]):
            if on and start is None: start = x
            if not on and start is not None:
                if x - start > 8: runs.append((start, x))
                start = None
        return runs
    for y in range(height):
        kind, line = raw[y * (stride + 1)], bytearray(raw[y * (stride + 1) + 1:(y + 1) * (stride + 1)])
        for i in range(stride):
            a, b, c = line[i - each] if i >= each else 0, last[i], last[i - each] if i >= each else 0
            by = min((a, b, c), key=lambda v: abs(a + b - c - v)) if kind == 4 else (0, a, b, (a + b) // 2)[kind]
            line[i] = (line[i] + by) & 255
        last = line
        rows.append(line)
        runs = boxes(green(line, x) for x in range(width))
        if sum(b - a for a, b in runs) > sum(b - a for a, b in best): best = runs
    if not down or not best: return best
    middle = sum(best[0]) // 2
    return boxes(green(line, middle) for line in rows)


try:
    sv.setup(splitView=True); sv.launch()
    a = sv.page("a")
    for side in ("right", "left", "bottom", "top"):
        b = sv.page("b"); sv.sp("select", id=a); time.sleep(0.5)
        seen = film(f"open {side}", {"action": "pair", "id": b, "with": a, "side": side})
        moves(f"open {side}", seen, a); still(f"open {side}", seen, b)
        name = f"close {side}"
        moves(name, film(name, {"action": "close", "id": b}), a)
    # Swapped and turned, and back: each page straight to its new place.
    b = sv.page("b"); sv.sp("pair", id=b, **{"with": a}, side="right"); time.sleep(0.8)
    for name, act in (("turn", "rotate"), ("swap, one above the other", "swap"), ("turn back", "rotate")):
        seen = film(name, {"action": act})
        moves(f"{name}, one page", seen, a); moves(f"{name}, the other", seen, b)
    sv.sp("close", id=b); time.sleep(0.6)
    # Two pages with a box each: one at rest, then half way in and out.
    c = sv.page("tall"); d = sv.page("tall"); sv.sp("select", id=c); time.sleep(0.5)
    rest = greens({"action": "focus", "id": c})
    t.ok("pictured: the page's box", len(rest) == 1 and rest[0][1] - rest[0][0] > 250, rest)
    opening = greens({"action": "pair", "id": d, "with": c, "side": "right"}); time.sleep(0.6)
    t.ok("opening, half way: it is where it was", opening[:1] == rest, (opening, rest))
    sv.sp("focus", id=c); time.sleep(0.4)
    both = greens({"action": "focus", "id": c})
    t.ok("open: one in each page", len(both) == 2, both)
    closing = greens({"action": "close", "id": d})
    t.ok("closing, half way: it is where it was, over the page going",
         closing[:1] == rest and (len(closing) == 1 or closing[1][0] > both[1][0]), (closing, both))
    # The same, one above the other: down the page rather than across.
    d = sv.page("tall"); sv.sp("select", id=c); time.sleep(0.5)
    rest = greens({"action": "focus", "id": c}, down=True)
    opening = greens({"action": "pair", "id": d, "with": c, "side": "bottom"}, down=True); time.sleep(0.6)
    t.ok("opening below, half way: it is where it was", len(rest) == 1 and opening[:1] == rest, (opening, rest))
    sv.sp("focus", id=c); time.sleep(0.4)
    both = greens({"action": "focus", "id": c}, down=True)
    t.ok("open: one in each page, one above the other", len(both) == 2 and both[0] == rest[0], both)
    closing = greens({"action": "close", "id": d}, down=True)
    t.ok("closing below, half way: it is where it was, over the page going",
         closing[:1] == rest and (len(closing) == 1 or closing[1][0] >= both[1][0]), (closing, both))
    b = sv.page("b"); sv.sp("select", id=a); time.sleep(0.5)
    seen = film("Reduce Motion", {"action": "pair", "id": b, "with": a, "side": "right"}, reduce=True)
    at = {tuple(round(x) for x in p["drawn"]) for p in seen.get(key(a), []) if p["drawn"][2] == p["laid"][2]}
    off = [p for p in seen.get(key(a), []) if p["drawn"] != p["laid"]]
    t.ok("Reduce Motion: the page is in its place at once", at and not off, off[:3])
finally:
    sv.finish()
t.done()
sys.exit(1 if t.failed else 0)
