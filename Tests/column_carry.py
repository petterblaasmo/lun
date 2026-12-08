#!/usr/bin/env python3
"""A row carried up and down the column, pictured frame by frame, in a
hidden probe.

Build first (`./build.sh`), then `python3 Tests/column_carry.py` (needs
Pillow and numpy). split_view.py's harness: started hidden, nothing shown, everything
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
  the hand; moving, never more than the hand's last three steps behind (a
  picture can come before the frame that draws them);
- the other rows glide out of its way, never most of a place in one frame,
  and none moves when it is let go.

`--groups` with tab groups on; `--app PATH` runs another build. `--table FROM TO` prints the frames of one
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
    import numpy as np
    from PIL import Image
except ImportError:
    sys.exit("column_carry needs Pillow and numpy (python3 -m pip install pillow numpy)")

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
    px = np.asarray(picture(file), dtype=np.float32)[:, : int(90 * scale)] / 255
    least = max(3, int(5 * scale))
    found = {}
    solid_any = np.zeros(px.shape[:2], dtype=bool)
    solids = []
    for c in COLOURS:
        near = np.abs(px - np.array(c, dtype=np.float32)).sum(axis=2) < 0.12
        solids.append(near)
        solid_any |= near
    for n, c in enumerate(COLOURS):
        # The ghost's mark is drawn at 0.6 over a grey of its own: the
        # colour, faded towards one grey on every channel.
        greys = (px - 0.6 * np.array(c, dtype=np.float32)) / 0.4
        faded = (greys.max(axis=2) - greys.min(axis=2) < 0.1) & (greys.min(axis=2) > -0.05) & (greys.max(axis=2) < 1.05)
        for kind, hits in (("row", solids[n]), ("ghost", faded & ~solid_any)):
            per_line = hits.sum(axis=1)
            # A line of a mark, not the soft edge of another's.
            lines = np.nonzero(per_line >= least)[0]
            if len(lines):
                found[(n, kind)] = (lines[0] / scale, int(per_line[lines].sum()))
    return found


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


def gap_of(frame, at, rows):
    """Where the gap stands among the other rows: the first of them a
    place further down than its place among them would be. The ghost lies
    under the carried row once the hand rests on it, so it is read from the
    rows around it; when one of them is hidden, from the ghost."""
    others = sorted(y for n, (y, _) in frame["rows"].items() if n != at)
    if len(others) == len(rows) - 1:
        for i, y in enumerate(others):
            if abs(y - rows[i + 1]) < abs(y - rows[i]):
                return i
        return len(others)
    if frame["ghost"] is not None:
        return sum(1 for y in others if y < frame["ghost"][0])
    return None


def read(frames, at, full, rows):
    """What a carry did: the gap shown when let go, how far the carried
    mark kept from the hand, the most any other moved in a frame while it
    was held, and how far any moved once it was let go."""
    held = [f for f in frames if f["down"] >= 2 and not f["released"]]
    last = held[-1]
    gap = gap_of(last, at, rows)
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
    ap.add_argument("--app", help="another build of Lun.app, such as a copy of main's")
    args = ap.parse_args()
    if args.app:
        sv.APP = str(Path(args.app).resolve())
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
            print(json.dumps(read(frames, a, full, rows)))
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
                seen = read(frames, a, full, rows)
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
                # the hand's last steps: no more than three behind.
                t.ok(f"{a}→{b}: under the hand", seen["rest"] <= 0.5 and seen["moving"] <= 3 * STEP + 0.5,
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
