#!/usr/bin/env python3
"""A pin folder folded and opened, pictured frame by frame, in a hidden
probe (#1324).

Build first (`./build.sh`), then `/usr/bin/python3 Tests/pin_folder_fold.py`
(needs Pillow and numpy). split_view.py's harness: started hidden, nothing
shown, everything removed afterwards. Bench "layershot" with "column" hosts
the column in a borderless window of its own, staged off every screen,
where it is drawn at the display's pace and nobody sees it (as
column_carry.py does). Each pinned row's mark, the loose tab's and each
folder's are painted a colour of their own, so a picture says where every
line is and how much of it shows.

Six pins kept as rows, at rest, in folders: "Reading" holds three of them
and the folder "Inner", which holds a fourth; two more pins after the
folder, and a loose tab under the pinned rows. Each is folded and opened again:

- click: a press and a let-go on the heading, as a hand does it;
- menu: Collapse Folder / Expand Folder in the heading's menu (Bench
  "pinfolder" runs what the menu item runs);
- reduced: the menu again with Reduce Motion on, where it should be one step.

Checked, for each: the lines under the folder slide rather than jump (no
frame takes most of the way), the frames between the folded and the open
picture number at least FRAMES, and no line coming or going lies across
another on the way (a line faded in where it would stand while the lines
under it slid down through it). Printed: each fold's frames in between,
the largest share of the way any line took in one frame, and the frames
where a line crossed another.

`--app PATH` runs another build; `--out DIR` keeps the pictures;
`--appearance dark`; `--scale 2`; `--table` prints each fold's frames.
"""
import argparse
import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

try:
    import numpy as np
    from PIL import Image
except ImportError:
    sys.exit("pin_folder_fold needs Pillow and numpy (python3 -m pip install pillow numpy)")

sv.use("pin-folder-fold")
t = sv.T()
COLOURS = [(0.90, 0.10, 0.10), (0.05, 0.65, 0.15), (0.10, 0.25, 0.95), (0.95, 0.60, 0.00),
           (0.65, 0.10, 0.80), (0.00, 0.70, 0.75), (0.95, 0.10, 0.60), (0.45, 0.30, 0.10),
           (0.55, 0.85, 0.10), (0.00, 0.45, 0.35)]
NAMES = ["one", "two", "three", "four", "five", "six"]
# The loose tab's colour and the folders'.
LOOSE, READING, INNER = 6, 8, 9
OUT = Path(sv.SUPPORT) / "frames"
SCALE = 1
APPEARANCE = "light"
TABLE = False
# Pictured for about three quarters of a second: Motion.settle, a 0.3 s
# spring, is still by then.
SHOTS = 50
# Pictured this many frames before the fold, the column's own window
# drawn by then; the frame it is taken after is the "before".
AT = 6
# Fewer frames than this between folded and open is a jump, not a fold.
FRAMES = 4
# Most of the way in one frame is a jump too.
MOST = 0.6
# What a mark is, in points: lines of it at least this wide.
LEAST = 5


def pf(**f):
    return sv.cmd({"do": "pinfolder", **f})


def make():
    made = [sv.page(n) for n in NAMES]
    for x in sv.sp("state")["tabs"]:
        if x["blank"]:
            sv.sp("close", id=x["id"])
    for id in made:
        pf(action="pin", id=id)
    # At rest, as pins not opened since launch are: a pin holding its page
    # stays in sight in a folded folder, as in Arc.
    for id in made:
        sv.cmd({"do": "sleep", "id": id, "hand": True})
    pf(action="new", name="Reading", id=made[1])
    pf(action="move", id=made[2], folder="Reading", anchor=made[1], after=True)
    pf(action="move", id=made[3], folder="Reading", anchor=made[2], after=True)
    pf(action="new", name="Inner", **{"in": "Reading"})
    pf(action="move", id=made[4], folder="Inner")
    front = sv.page("front")
    sv.sp("select", id=front)
    paint = {id: n for n, id in enumerate(made)}
    paint[front] = LOOSE
    return paint


def shoot(paint, path, frames, **req):
    return sv.cmd({"do": "layershot", "path": str(path), "frames": frames, "stage": True, "column": True,
                   "scale": SCALE, "appearance": APPEARANCE,
                   "paintTabs": [[id, *COLOURS[n]] for id, n in paint.items()],
                   "paintFolders": [["Reading", *COLOURS[READING]], ["Inner", *COLOURS[INNER]]], **req})


def picture(file):
    """The picture the right way up: its window's layer is drawn from the
    bottom. The marks lie in the column's first 110 points."""
    px = np.asarray(Image.open(file).convert("RGB").transpose(Image.FLIP_TOP_BOTTOM), dtype=np.float32) / 255
    return px[:, : int(110 * SCALE)]


def marks(px):
    """Each painted mark seen, solid or faded: its top and bottom, in
    points, and how solid it is, from 0 to 1. A pixel is of a mark when it
    lies between the column's own colour (its left edge, row by row) and the
    mark's."""
    bg = px[:, : max(1, int(3 * SCALE))].mean(axis=1, keepdims=True)
    alphas, offs = [], []
    for c in COLOURS:
        d = np.array(c, dtype=np.float32) - bg
        alpha = ((px - bg) * d).sum(axis=2) / np.maximum((d * d).sum(axis=2), 1e-3)
        off = np.abs(px - (bg + alpha[..., None] * d)).sum(axis=2)
        alphas.append(alpha)
        offs.append(np.where(alpha > 0.15, off, np.inf))
    # Each pixel goes to the one colour it lies nearest the way to.
    best = np.argmin(np.stack(offs), axis=0)
    found = {}
    for n, alpha in enumerate(alphas):
        hits = (best == n) & (offs[n] < 0.1)
        per_line = hits.sum(axis=1)
        lines = np.nonzero(per_line >= LEAST * SCALE)[0]
        if len(lines):
            # Its longest run of lines: a stray pixel of the same hue
            # elsewhere is not the mark.
            runs = np.split(lines, np.nonzero(np.diff(lines) > 1)[0] + 1)
            run = max(runs, key=len)
            within = hits[run[0]: run[-1] + 1]
            found[n] = (run[0] / SCALE, (run[-1] + 1) / SCALE,
                        float(np.clip(alpha[run[0]: run[-1] + 1][within], 0, 1).mean()))
    return found


def sign(m):
    """A frame as the lines stand in it, to a point and a tenth of solid."""
    return {n: (round(top), round(solid, 1)) for n, (top, _, solid) in m.items() if solid > 0.25}


def fold(paint, name, how, label, reduced=False):
    """Folder `name` folded or opened by `how`; each frame's marks."""
    req = {}
    if how == "click":
        y = REST[READING if name == "Reading" else INNER][0] + 7
        # A press and a let-go a sixtieth of a second later, where the hand
        # would rest on the heading's name.
        req = {"action": "carry", "hand": [[70, y], [70, y]]}
    else:
        req = {"action": "pinfolder", "name": name}
    req["reduceMotion"] = reduced
    req["at"] = AT
    shot = shoot(paint, OUT / label, SHOTS, **req)
    frames = []
    for f in shot["frames"][AT:]:
        if "file" not in f:
            continue
        px = picture(f["file"])
        frames.append({"t": f["t"], "px": px, "marks": marks(px)})
    return frames


def read(frames, label):
    """The frames between the first picture and the last: how many differ
    from both; the largest share of the way a line took in one frame; and
    in how many a line coming or going lay across another, as one fading in
    where it would stand while the lines under it slid down through it."""
    first, last = frames[0]["marks"], frames[-1]["marks"]
    movers = [n for n in first if n in last and abs(first[n][0] - last[n][0]) > 2]
    come = sorted(set(first) ^ set(last))
    between = crossed = 0
    most = 0.0
    rows = []
    for i, f in enumerate(frames):
        m = f["marks"]
        moving = sign(m) not in (sign(first), sign(last))
        across = any(min(m[a][1], m[b][1]) - max(m[a][0], m[b][0]) > 2
                     for a in come if a in m and m[a][2] > 0.25 for b in m if b != a and m[b][2] > 0.25)
        cells = [f"{m[n][0]:.0f}" if n in m else "–" for n in movers]
        cells += [f"{m[n][0]:.0f} ({m[n][2]:.2f})" if n in m else "–" for n in come]
        rows.append((i, f["t"], cells, moving, across))
        between += moving
        crossed += across
    for n in movers:
        way = abs(last[n][0] - first[n][0])
        seen = [f["marks"][n][0] for f in frames if n in f["marks"]]
        for p, q in zip(seen, seen[1:]):
            most = max(most, abs(q - p) / way)
    if TABLE:
        heads = [f"line {n}" for n in movers] + [f"line {n} (solid)" for n in come]
        print(f"  {label}:")
        print("  | frame | ms | " + " | ".join(heads) + " |")
        for i, ms, cells, moving, across in rows:
            print(f"  | {i} | {ms} | " + " | ".join(cells) + " |" + (" ←" if moving else "") + (" ✕" if across else ""))
    return {"between": between, "most": round(most, 2), "crossed": crossed, "movers": movers, "come": come}


REST = {}


def main():
    global OUT, SCALE, APPEARANCE, TABLE, REST
    ap = argparse.ArgumentParser()
    ap.add_argument("--app", help="another build of Lun.app, such as a copy of main's")
    ap.add_argument("--out")
    ap.add_argument("--scale", type=float, default=1)
    ap.add_argument("--appearance", default="light")
    ap.add_argument("--table", action="store_true")
    args = ap.parse_args()
    if args.app:
        sv.APP = str(Path(args.app).resolve())
    OUT = Path(args.out) if args.out else OUT
    SCALE, APPEARANCE, TABLE = args.scale, args.appearance, args.table
    results = []
    try:
        sv.setup(sidebar=True, **{"pins.list": True, "pins.folders": True, "tabs.groups": False})
        sv.launch()
        os.makedirs(OUT, exist_ok=True)
        paint = make()
        rest = shoot(paint, OUT / "rest", 30)
        REST = marks(picture(rest["frames"][-1]["file"]))
        every = sorted(set(paint.values()) | {READING, INNER})
        t.ok("every line's mark is seen", all(n in REST for n in every), sorted(REST))
        for how in ("click", "menu"):
            for name in ("Reading", "Inner"):
                for verb in ("fold", "open"):
                    label = f"{how}-{name}-{verb}"
                    seen = read(fold(paint, name, how, label), label)
                    results.append((label, seen))
                    t.ok(f"{label}: {seen['between']} frames between folded and open (≥ {FRAMES})",
                         seen["between"] >= FRAMES, seen)
                    t.ok(f"{label}: no line takes most of its way in one frame ({seen['most']} < {MOST})",
                         seen["most"] < MOST, seen)
                    t.ok(f"{label}: no line comes or goes across another ({seen['crossed']} frames)",
                         seen["crossed"] == 0, seen)
        for verb in ("fold", "open"):
            label = f"reduced-Reading-{verb}"
            seen = read(fold(paint, "Reading", "menu", label, reduced=True), label)
            results.append((label, seen))
            t.ok(f"{label}: Reduce Motion folds in one step ({seen['between']} between)",
                 seen["between"] <= 1, seen)
        print("\n| fold | frames between | most of the way in one frame | frames a line crosses another |")
        print("|---|---|---|---|")
        for label, seen in results:
            print(f"| {label} | {seen['between']} | {seen['most']} | {seen['crossed']} |")
    finally:
        t.done()
        sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
