#!/usr/bin/env python3
"""A row carried up and down the column, pictured frame by frame, in a
hidden probe.

Build first (`./build.sh`), then `python3 Tests/column_carry.py` (needs
Pillow). split_view.py's harness: started hidden, nothing shown, everything
removed afterwards. Bench "layershot" with "column" hosts the column in a
borderless window of its own, staged off every screen where it is drawn at
the display's pace and nobody sees it, as ColumnDragPaceTests hosts it; a
hand ("carry") presses a row, carries it a step every sixtieth of a second
and lets go, while the column's layers are pictured each frame. Each loose
tab's mark is painted a colour of its own ("paint"), so a picture says
where every row is; the ghost showing where the carried one would land
wears its colour faded.

Checked, for every row carried to every other place:

- it lands where the gap was shown when it was let go;
- it lands where it was carried;
- it stays under the hand: at rest, exactly where it was picked up from
  the hand; moving, never more than the hand's last two steps behind (a
  picture can come before the frame that draws them);
- the other rows glide out of its way, never most of a place in one frame,
  and none moves when it is let go.

`--groups` with tab groups on. `--table FROM TO` prints the frames of one
carry instead; `--out DIR` keeps the pictures; `--scale 2` pictures them at
the screen's scale; `--appearance dark`.
"""
import argparse
import json
import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

try:
    from PIL import Image
except ImportError:
    sys.exit("column_carry needs Pillow (python3 -m pip install pillow)")

sv.use("column-carry")
t = sv.T()
COLOURS = [(0.90, 0.10, 0.10), (0.05, 0.65, 0.15), (0.10, 0.25, 0.95), (0.95, 0.60, 0.00),
           (0.65, 0.10, 0.80), (0.00, 0.70, 0.75), (0.95, 0.10, 0.60), (0.45, 0.30, 0.10)]
NAMES = ["one", "two", "three", "four", "five", "six", "seven", "eight"]
OUT = Path(sv.SUPPORT) / "frames"
SCALE = 1
APPEARANCE = "light"
# How far the hand goes each sixtieth of a second, in points.
STEP = 2.5


def loose(st):
    return [x["id"] for x in st["tabs"] if x["id"] not in st["pins"]]


def name_of(st):
    return {x["id"]: x["url"].rsplit("/", 1)[-1] for x in st["tabs"]}


def shoot(path, frames, **req):
    return sv.cmd({"do": "layershot", "path": str(path), "frames": frames, "stage": True, "column": True,
                   "scale": SCALE, "appearance": APPEARANCE, "paint": [list(c) for c in COLOURS], **req})


def picture(file):
    """The column's picture the right way up: its window's layer is drawn
    from the bottom."""
    return Image.open(file).convert("RGB").transpose(Image.FLIP_TOP_BOTTOM)


def marks(file, scale):
    """Each painted mark's top, in points from the window's top, and how
    many of its pixels were seen: solid, a row's own; faded, the ghost's."""
    image = picture(file)
    w, h = image.size
    px = image.load()
    found = {}
    least = max(3, int(5 * scale))
    for y in range(h):
        line = {}
        for x in range(0, min(w, int(90 * scale))):
            p = [v / 255 for v in px[x, y]]
            best, near = None, 0.12
            for n, c in enumerate(COLOURS):
                d = sum(abs(p[i] - c[i]) for i in range(3))
                if d < near:
                    best, near = (n, "row"), d
            if not best:
                # The ghost's mark is drawn at 0.6 over a grey of its own:
                # the colour, faded towards one grey on every channel.
                for n, c in enumerate(COLOURS):
                    greys = [(p[i] - 0.6 * c[i]) / 0.4 for i in range(3)]
                    if max(greys) - min(greys) < 0.1 and -0.05 < min(greys) and max(greys) < 1.05:
                        best = (n, "ghost")
                        break
            if best:
                line[best] = line.get(best, 0) + 1
        # A line of a mark, not the soft edge of another's.
        for key, count in line.items():
            if count >= least:
                top, seen = found.get(key, (y, 0))
                found[key] = (min(top, y), seen + count)
    return {key: (top / scale, count) for key, (top, count) in found.items()}


def carry(rows, scale, at, to, name, hold=12, after=36):
    """Row `at` carried to where row `to` stands, a little past its middle
    the way it goes, held, and let go: the frames, read."""
    x = 70
    y0 = rows[at] + 8
    y1 = rows[to] + 8 + (6 if to > at else -6)
    steps = max(1, int(abs(y1 - y0) / STEP))
    hand = [[x, y0]] + [[x, y0 + (y1 - y0) * (i / steps)] for i in range(1, steps + 1)] + [[x, y1]] * hold
    shot = shoot(OUT / name, len(hand) + after, action="carry", hand=hand)
    hands = shot["hands"]
    frames = []
    for f in shot["frames"]:
        m = marks(f["file"], scale) if "file" in f else {}
        sent = [h for h in hands if h[0] <= f["t"]]
        frames.append({"t": f["t"], "ms": f.get("ms", 0), "hand": sent[-1][2] if sent else None,
                       "moved": len(sent) >= 2 and sent[-1][2] != sent[-2][2],
                       "down": len(sent), "released": len(sent) == len(hands),
                       "rows": {n: m[(n, "row")] for n in range(len(COLOURS)) if (n, "row") in m},
                       "ghost": m.get((at, "ghost"))})
    return frames


def whole(n, full):
    """Row n's mark seen whole in a frame: not under the carried row."""
    return lambda f: n in f["rows"] and f["rows"][n][1] >= full[n] * 0.8


def read(frames, at, full):
    """What a carry did: the gap shown when let go, how far the carried
    mark kept from the hand, the most any other moved in a frame while it
    was held, and how far any moved once it was let go."""
    held = [f for f in frames if f["down"] >= 2 and not f["released"]]
    last = held[-1]
    others = sorted(y for n, (y, _) in last["rows"].items() if n != at and whole(n, full)(last))
    gap = None if last["ghost"] is None else sum(1 for y in others if y < last["ghost"][0])
    # Pressed 8 points under its mark's top (carry): kept there.
    base = -8
    rest, moving = 0.0, 0.0
    for f in held[1:]:
        if at not in f["rows"]:
            continue
        off = abs(f["rows"][at][0] - f["hand"] - base)
        if f["moved"]:
            moving = max(moving, off)
        else:
            rest = max(rest, off)
    step = 0.0
    for p, q in zip(held, held[1:]):
        for n in range(len(COLOURS)):
            if n != at and whole(n, full)(p) and whole(n, full)(q):
                step = max(step, abs(q["rows"][n][0] - p["rows"][n][0]))
    # Each row where it was last seen whole while the carry lasted, and
    # where it is once all is still.
    released = [f for f in frames if f["released"]]
    settle = 0.0
    if released:
        for n in range(len(COLOURS)):
            seen = [f for f in held if n != at and whole(n, full)(f)]
            if seen and whole(n, full)(released[-1]):
                settle = max(settle, abs(released[-1]["rows"][n][0] - seen[-1]["rows"][n][0]))
    return {"gap": gap, "rest": rest, "moving": moving, "step": step, "settle": settle}


def table(frames, at):
    cols = [n for n in range(len(COLOURS)) if n != at]
    print("| frame | ms | hand y | carried − hand | ghost y | " + " | ".join(f"row {n}" for n in cols) + " |")
    print("|" + "---|" * (5 + len(cols)))
    for i, f in enumerate(frames):
        if f["hand"] is None:
            continue
        own = f["rows"].get(at)
        off = None if own is None else own[0] - f["hand"]
        cells = ["–" if n not in f["rows"] else f"{f['rows'][n][0]:.1f}" for n in cols]
        g = f["ghost"]
        print(f"| {i} | {f['t']} | {f['hand']:.1f} | {'–' if off is None else f'{off:.1f}'} | "
              f"{'–' if g is None else f'{g[0]:.1f}'} | " + " | ".join(cells) + (" | let go" if f["released"] else " |"))


def main():
    global OUT, SCALE, APPEARANCE
    ap = argparse.ArgumentParser()
    ap.add_argument("--table", nargs=2, type=int, metavar=("FROM", "TO"))
    ap.add_argument("--out")
    ap.add_argument("--scale", type=float, default=1)
    ap.add_argument("--appearance", default="light")
    ap.add_argument("--groups", action="store_true")
    args = ap.parse_args()
    OUT = Path(args.out) if args.out else OUT
    SCALE, APPEARANCE = args.scale, args.appearance
    os.makedirs(OUT, exist_ok=True)
    try:
        sv.setup(sidebar=True, **{"tabs.groups": args.groups})
        sv.launch()
        made = [sv.page(n) for n in NAMES]
        for x in sv.sp("state")["tabs"]:
            if x["blank"]:
                sv.sp("close", id=x["id"])
        sv.sp("select", id=made[0])
        st = sv.sp("state")
        ids = loose(st)
        t.ok("eight loose rows", [name_of(st)[i] for i in ids] == NAMES, [name_of(st)[i] for i in ids])
        # The first pictures are of what was drawn before the paint: the
        # last, half a second on, is of the column painted.
        first = shoot(OUT / "start", 30)
        scale = first["scale"]
        m = marks(first["frames"][-1]["file"], scale)
        rows = [m[(n, "row")][0] for n in range(len(ids)) if (n, "row") in m]
        full = [m[(n, "row")][1] for n in range(len(ids)) if (n, "row") in m]
        t.ok("every row's mark is seen, in order", len(rows) == len(ids) and rows == sorted(rows), rows)
        if len(rows) != len(ids):
            return
        if args.table:
            a, b = args.table
            frames = carry(rows, scale, a, b, f"carry-{a}-{b}")
            table(frames, a)
            print(json.dumps(read(frames, a, full)))
            print("picture ms, median:", sorted(f["ms"] for f in frames)[len(frames) // 2])
            return
        worst = {"rest": 0.0, "moving": 0.0, "step": 0.0, "settle": 0.0}
        missed = 0
        for a in range(len(ids)):
            for b in range(len(ids)):
                if a == b:
                    continue
                order = loose(sv.sp("state"))
                frames = carry(rows, scale, a, b, f"carry-{a}-{b}")
                seen = read(frames, a, full)
                after = loose(sv.sp("state"))
                landed = after.index(order[a])
                for k in worst:
                    worst[k] = max(worst[k], seen[k])
                if seen["gap"] != landed:
                    missed += 1
                t.ok(f"{a}→{b}: lands where the gap was shown", seen["gap"] == landed,
                     f"gap shown at {seen['gap']}, landed at {landed}")
                t.ok(f"{a}→{b}: lands where it was carried", landed == b, f"landed at {landed}")
                # Moving, a picture may come before the frame that draws
                # the hand's last step or two: no more behind than that.
                t.ok(f"{a}→{b}: under the hand", seen["rest"] <= 0.5 and seen["moving"] <= 2 * STEP + 0.5,
                     f"{seen['rest']:.1f} pt at rest, {seen['moving']:.1f} pt moving")
                t.ok(f"{a}→{b}: the others glide", seen["step"] <= 12, f"{seen['step']:.1f} pt in a frame")
                t.ok(f"{a}→{b}: nothing else moves when let go", seen["settle"] <= 0.5,
                     f"{seen['settle']:.1f} pt")
                # Put back as it was, for the next.
                if after != order:
                    sv.sp("move", id=order[a], to=a)
                t.ok(f"{a}→{b}: put back", loose(sv.sp("state")) == order, loose(sv.sp("state")))
        print(json.dumps({"carries": len(ids) * (len(ids) - 1), "gapMissed": missed, **worst}))
    finally:
        t.done()
        sv.finish()


if __name__ == "__main__":
    main()
    sys.exit(1 if t.failed else 0)
