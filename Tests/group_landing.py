#!/usr/bin/env python3
"""Where a tab group carried by its heading would land, and the room under
a coloured group's last tab (#1487), pictured in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/group_landing.py` (needs
Pillow and numpy). split_view.py's harness: started hidden, nothing shown,
everything removed afterwards. Bench "layershot" with "column" hosts the
column in a borderless window staged off every screen (as column_carry.py
does); "groupLanding" shows the line a heading's drag would, which a hidden
run can't start (a system drag).

Two coloured groups, Reading and Work, the last of Reading's tabs in front,
pictured in light and dark: at rest, and with the line over Work and under
it. Checked: the line is drawn, and nothing else changes for it (a few rows
of pixels, in the gap over or under Work's block). The room under the tab
in front is for the pictures: run with `--app` on main's build for before.

`--out DIR` keeps the pictures; `--app PATH` runs another build.
"""
import argparse
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

try:
    import numpy as np
    from PIL import Image
except ImportError:
    sys.exit("group_landing needs Pillow and numpy (python3 -m pip install pillow numpy)")

sv.use("group-landing")
t = sv.T()
OUT = Path(sv.SUPPORT) / "pictures"


def shot(name, appearance, **req):
    path = OUT / f"{name}-{appearance}"
    a = sv.cmd({"do": "layershot", "path": str(path), "frames": 2, "every": 0.4, "stage": True,
                "column": True, "scale": 2, "appearance": appearance, **req})
    file = a["frames"][-1]["file"]
    return np.asarray(Image.open(file).convert("RGB").transpose(Image.FLIP_TOP_BOTTOM), dtype=np.int16), file


def main():
    global OUT
    ap = argparse.ArgumentParser()
    ap.add_argument("--out")
    ap.add_argument("--app")
    args = ap.parse_args()
    if args.app:
        sv.APP = str(Path(args.app).resolve())
    OUT = Path(args.out) if args.out else OUT
    try:
        # Its world's folder is made afresh here, and the pictures go in it.
        sv.setup(sidebar=True, **{"tabs.groups": True})
        OUT.mkdir(parents=True, exist_ok=True)
        sv.launch()
        made = [sv.page(n) for n in ["Notes", "Paper", "Review", "Inbox", "Calendar", "Weather", "News"]]
        for x in sv.sp("state")["tabs"]:
            if x["blank"]:
                sv.sp("close", id=x["id"])
        sv.cmd({"do": "group", "id": made[0], "new": True, "name": "Reading"})
        for id in made[1:3]:
            sv.cmd({"do": "group", "id": id, "name": "Reading"})
        sv.cmd({"do": "group", "id": made[3], "new": True, "name": "Work"})
        sv.cmd({"do": "group", "id": made[4], "name": "Work"})
        sv.cmd({"do": "group", "name": "Reading", "colour": 3})
        sv.cmd({"do": "group", "name": "Work", "colour": 5})
        sv.sp("select", id=made[2])
        for appearance in ("light", "dark"):
            # The column takes the appearance a frame late: a picture first.
            shot("warm", appearance)
            rest, rest_file = shot("rest", appearance)
            over, over_file = shot("over-work", appearance, groupLanding=["Work", False])
            under, under_file = shot("under-work", appearance, groupLanding=["Work", True])
            # Put away before the next picture.
            sv.cmd({"do": "layershot", "path": str(OUT / "clear"), "frames": 1, "stage": True,
                    "column": True, "scale": 1, "groupLanding": ["", False]})
            for name, pic in (("over", over), ("under", under)):
                rows = np.nonzero(np.abs(pic - rest).sum(axis=2).max(axis=1) > 60)[0]
                t.ok(f"{appearance}: the line {name} Work is drawn", len(rows) > 0)
                # A line two points thick, at scale 2: a few rows of pixels.
                t.ok(f"{appearance}: only the line changes ({name})", 0 < len(rows) <= 10,
                     f"{len(rows)} rows changed")
            print("  pictures:", rest_file, over_file, under_file)
    finally:
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
