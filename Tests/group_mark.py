#!/usr/bin/env python3
"""A tab group's mark in the column, where a pin folder has its folder
(#1950), measured in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/group_mark.py` (needs
Pillow and numpy). split_view.py's harness: started hidden, nothing shown,
everything removed afterwards. A folder among the pins, a coloured group,
one inside it and one without a colour, the tabs' icons and the folder
painted solid (bench "layershot"), at both sizes of row. Checked: each
group's dot is on the centre line of its own tabs' icons, half their size;
the folder is on the outer group's line too.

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
        sv.setup(sidebar=True, **{"tabs.groups": True, "pins.list": True})
        sv.launch()
        out.mkdir(parents=True, exist_ok=True)
        pin, one, two, three, front = (sv.page(n) for n in ("pin", "one", "two", "three", "front"))
        for action in ({"action": "on"}, {"action": "pin", "id": pin}, {"action": "new", "name": "Kept", "id": pin}):
            sv.cmd({"do": "pinfolder", **action})
        for id, name in ((one, "Outer"), (two, "Inner"), (three, "Plain")):
            sv.cmd({"do": "group", "id": id, "new": True, "name": name})
        sv.cmd({"do": "group", "name": "Outer", "colour": 3})
        sv.cmd({"do": "group", "name": "Inner", "colour": 1})
        sv.cmd({"do": "group", "name": "Inner", "into": "Outer"})
        sv.sp("select", id=front)
        for size, mark in (("", 16), ("XL", 18)):
            sv.cmd({"do": "ui", "textSize": size}); time.sleep(0.5)
            for look in ("light", "dark"):
                where = f"{'larger' if size else 'normal'} {look}"
                for _ in range(2):  # The column takes the appearance a frame late.
                    a = sv.cmd({"do": "layershot", "path": str(out / where.replace(" ", "-")), "frames": 2, "every": 0.4,
                                "stage": True, "column": True, "scale": SCALE, "appearance": look, "reduceMotion": True,
                                "paintFolders": [["Kept", 1, 0, 1]]})
                file = a["frames"][-1]["file"]
                picture = np.asarray(Image.open(file).convert("RGB").transpose(Image.FLIP_TOP_BOTTOM), dtype=np.int16)
                outer, inner, folder = box(picture, ORANGE), box(picture, BLUE), box(picture, (255, 0, 255))
                # A row's icon starts 10 points in, and a group's rows a step
                # of 14 further in than the group (Metrics.nestStep); the
                # column has 8 of its own.
                line = 8 + 14 + 10 + mark / 2
                t.ok(f"{where}: the dot is on its tabs' icons' line", outer and abs(outer[0] - line) <= 0.5, (outer, line))
                t.ok(f"{where}: half an icon wide", outer and abs(outer[1] - mark / 2) <= 1, outer)
                t.ok(f"{where}: a group inside, a step further in", inner and abs(inner[0] - line - 14) <= 0.5, (inner, line + 14))
                t.ok(f"{where}: the folder is on the outer dot's line", folder and outer and abs(folder[0] - outer[0]) <= 2, (folder, outer))
    finally:
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
