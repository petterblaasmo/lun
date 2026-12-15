#!/usr/bin/env python3
"""A tab and a tab group copied by carrying them with ⌥ held (#1487), in the
real column of a hidden probe.

Build first (`./build.sh`), then `python3 Tests/drag_copy.py` (needs Pillow
and numpy). column_carry.py's hand and pictures: the column in a window
staged off every screen, each row's mark painted a colour of its own. A hand
with ⌥ down ("option") carries a tab along the rows and into a group. A
group's heading goes by a system drag, which a hidden run can't start: its
drop is made by the bench ("group", "copy"), and the copy's order is read
from the model and from where the column draws its rows.

`--out DIR` keeps pictures of the column before and after a group's copy,
in light and dark; `--app PATH` runs another build.
"""
import argparse
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402
import column_carry as cc  # noqa: E402

sv.use("drag-copy")
t = sv.T()
NAMES = ["Notes", "Paper", "Review", "Inbox", "Calendar", "Weather", "News"]


def names(st=None):
    """The row's pages, in order, by the name in their address."""
    return [x["url"].rsplit("/", 1)[-1] for x in (st or sv.sp("state"))["tabs"]]


def make():
    """Reading (Notes, Paper, Review), Work (Inbox, Calendar), and two loose."""
    made = [sv.page(n) for n in NAMES]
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
    sv.sp("select", id=made[6])
    return made


def drawn(kind, name):
    """Each painted row's top edge down the column, by its colour."""
    shot = cc.shoot(kind, cc.OUT / name, 2, every=0.4)
    from PIL import Image
    file = shot["frames"][-1]["file"]
    scale = cc.SCALE
    seen = cc.marks(file, scale, False)
    return {n: at[0] for (n, what), at in seen.items() if what == "row"}


def carry(kind, rows, at, to, name):
    """The row of colour `at` picked up with ⌥ and let go on colour `to`'s."""
    a0, a1 = rows[at] + 8, rows[to] + 8 + (6 if rows[to] > rows[at] else -9)
    steps = max(1, int(abs(a1 - a0) / cc.STEP))
    track = [a0] + [a0 + (a1 - a0) * i / steps for i in range(1, steps + 1)] + [a1] * 36
    cc.shoot(kind, cc.OUT / name, len(track) + 36, action="carry", option=True, hand=[[70, y] for y in track])
    time.sleep(0.4)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out")
    ap.add_argument("--app")
    args = ap.parse_args()
    if args.app:
        sv.APP = str(Path(args.app).resolve())
    cc.OUT = Path(sv.SUPPORT) / "frames"
    try:
        kind = cc.Grouped()
        sv.setup(splitView=True, **kind.prefs())
        sv.launch()
        cc.OUT.mkdir(parents=True, exist_ok=True)
        made = make()
        row = names()
        kind.paint = base = {id: n for n, id in enumerate(made)}
        drawn(kind, "warm")
        rows = drawn(kind, "rest")
        t.ok("every row is drawn", len(rows) == 7, rows)

        # News carried up over Weather: a copy there, News where it was.
        carry(kind, rows, 6, 5, "along")
        t.ok("a tab carried along with ⌥: a copy there, the tab where it was",
             names() == row[:5] + ["News", "Weather", "News"], names())
        t.ok("…and the tab itself is the one that stayed", sv.order(sv.sp("state"))[-1] == made[6])
        copy = next(x["id"] for x in sv.sp("state")["tabs"] if x["url"].endswith("/News") and x["id"] != made[6])
        sv.sp("close", id=copy)

        # Into Reading, over Paper.
        drawn(kind, "warm2")
        rows = drawn(kind, "rest2")
        carry(kind, rows, 6, 1, "into")
        got = names()
        t.ok("carried into a group with ⌥: one more there, the tab where it was",
             len(got) == 8 and got[-2:] == ["Weather", "News"] and "News" in got[:4], got)
        t.ok("…the group's own tabs in their order", [n for n in got[:4] if n != "News"] == row[:3], got)
        copy = next(x["id"] for x in sv.sp("state")["tabs"] if x["url"].endswith("/News") and x["id"] != made[6])
        sv.sp("close", id=copy)
        t.ok("back to the row there was", names() == row, names())

        if args.out:
            picture(kind, args.out, "before")
        # The group's heading let go after Work: the copy under it.
        for front in (made[0], made[6]):
            sv.sp("select", id=front)
            a = sv.cmd({"do": "group", "name": "Reading", "copy": True})
            new = a["groups"][-1]
            where = "in" if front == made[0] else "outside"
            t.ok(f"a group copied, the tab in front {where} it: the copy's tabs in its order",
                 names() == row[:5] + row[:3] + row[5:], names())
            t.ok("…the group as it was", sv.order(sv.sp("state"))[:5] == made[:5])
            # As the column draws them: the copies painted in their order.
            ids = new["tabs"]
            kind.paint = {**base, **{id: 7 + n for n, id in enumerate(ids)}}
            drawn(kind, "warm3")
            rows = drawn(kind, "copied")
            want = [0, 1, 2, 3, 4, 7, 8, 9, 5, 6]
            t.ok("…and the column draws them in it, under Work", sorted(rows, key=rows.get) == want, rows)
            if args.out and front == made[6]:
                picture(kind, args.out, "after")
            sv.cmd({"do": "group", "name": new["id"], "close": True})
            time.sleep(0.4)
    finally:
        t.done()
        sv.finish()
    sys.exit(1 if t.failed else 0)


def picture(kind, out, name):
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    for appearance in ("light", "dark"):
        for n in range(2):  # it takes the appearance a frame late
            a = sv.cmd({"do": "layershot", "path": str(out / f"{name}-{appearance}"), "frames": 2, "every": 0.4,
                        "stage": True, "column": True, "scale": 2, "appearance": appearance})
        cc.picture(a["frames"][-1]["file"]).save(out / f"column-{name}-{appearance}.png")


if __name__ == "__main__":
    main()
