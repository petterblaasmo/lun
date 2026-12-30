#!/usr/bin/env python3
"""A tab group's mark in the column, which tells it from a pin folder
(#1950), measured in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/group_mark.py` (needs
Pillow and numpy). split_view.py's harness: started hidden, nothing shown,
everything removed afterwards. A coloured group, one inside it and
a tab in none, a tab's icon in each painted solid (bench "layershot"), at
both sizes of row. Checked: the outer group's dot is on the centre line of
the icon of the tab in none, half its size; the group inside is a step
further in; and each group's own tab is a step in under its dot.

`--out DIR` keeps the pictures; `--app PATH` runs another build.
"""
import argparse
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

try:
    import numpy as np
    from PIL import Image
except ImportError:
    sys.exit("group_mark needs Pillow and numpy (python3 -m pip install pillow numpy)")

sv.use("group-mark")
t = sv.T()
SCALE = 2
# Metrics.nestStep.
STEP = 14
# Spaces.colours: orange (3) and blue (1).
ORANGE, BLUE = (245, 158, 51), (66, 133, 245)


def box(picture, colour):
    """Where `colour` is, in points: its middle across and its width."""
    ys, xs = np.nonzero(np.abs(picture - np.array(colour)).max(axis=2) <= 12)
    if not len(xs):
        return None
    return (xs.min() + xs.max() + 1) / 2 / SCALE, (xs.max() - xs.min() + 1) / SCALE


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out")
    ap.add_argument("--app")
    args = ap.parse_args()
    if args.app:
        sv.APP = str(Path(args.app).resolve())
    out = Path(args.out).resolve() if args.out else Path(sv.SUPPORT) / "pictures"
    try:
        sv.setup(sidebar=True, **{"tabs.groups": True})
        sv.launch()
        out.mkdir(parents=True, exist_ok=True)
        one, two, front = (sv.page(n) for n in ("one", "two", "front"))
        for id, name in ((one, "Outer"), (two, "Inner")):
            sv.cmd({"do": "group", "id": id, "new": True, "name": name})
        sv.cmd({"do": "group", "name": "Outer", "colour": 3})
        sv.cmd({"do": "group", "name": "Inner", "colour": 1})
        sv.cmd({"do": "group", "name": "Inner", "into": "Outer"})
        sv.sp("select", id=front)
        for size, mark in (("", 16), ("XL", 18)):
            sv.cmd({"do": "ui", "textSize": size}); time.sleep(0.5)
            for look in ("light", "dark"):
                where = f"{'larger' if size else 'normal'} {look}"
                # The column takes the appearance, and the icons their paint, a
                # moment late on a busy Mac: twice, and again until all are drawn.
                for round in range(6):
                    a = sv.cmd({"do": "layershot", "path": str(out / where.replace(" ", "-")), "frames": 2, "every": 0.4,
                                "stage": True, "column": True, "scale": SCALE, "appearance": look, "reduceMotion": True,
                                "paintTabs": [[front, 1, 0, 1], [one, 0, 1, 0], [two, 0, 1, 1]]})
                    file = a["frames"][-1]["file"]
                    picture = np.asarray(Image.open(file).convert("RGB").transpose(Image.FLIP_TOP_BOTTOM), dtype=np.int16)
                    outer, inner = box(picture, ORANGE), box(picture, BLUE)
                    loose, tab, deeper = box(picture, (255, 0, 255)), box(picture, (0, 255, 0)), box(picture, (0, 255, 255))
                    seen = (outer, inner, loose, tab, deeper)
                    if round and all(seen):
                        break
                t.ok(f"{where}: both dots and all three icons are found", all(seen), seen)
                if not all(seen):
                    continue
                t.ok(f"{where}: the dot is in line with the icon of a tab in no group", abs(outer[0] - loose[0]) <= 0.5, seen)
                t.ok(f"{where}: half an icon wide", abs(outer[1] - mark / 2) <= 1, outer)
                t.ok(f"{where}: its own tab a step in", abs(tab[0] - outer[0] - STEP) <= 0.5, seen)
                t.ok(f"{where}: a group inside, a step in", abs(inner[0] - outer[0] - STEP) <= 0.5, seen)
                t.ok(f"{where}: …and its tab a step in from that", abs(deeper[0] - inner[0] - STEP) <= 0.5, seen)
    finally:
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
