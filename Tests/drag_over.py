#!/usr/bin/env python3
"""Something dragged from elsewhere held over the column's tabs, or let go
there, in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/drag_over.py` (needs Pillow
and numpy). column_carry.py's pictures: the column in a window staged off
every screen, each row's mark painted a colour of its own. A system drag
starts only from a press of the mouse, so it is made up (DragOver) and
handed to the view it is over ("hold").

Checked: a file held over a tab brings it forward, its grey on a moment
before, and held a little less does nothing; a folded group opens
under it, and folds again once it is over; a link let go on a group's name
goes in it, and on a tab opens beside the rest; a group carried by its name
and let go over the loose tabs lands under the groups, no tab opened for it.

`--out DIR` keeps the pictures; `--app PATH` runs another build;
`--appearance dark`.
"""
import argparse
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402
import column_carry as cc  # noqa: E402
import drag_copy as dc  # noqa: E402
from PIL import Image  # noqa: E402

sv.use("drag-over")
t = sv.T()


# The column's window is made for each hold, and drawn by its fifth frame.
AT = 4


def hold(kind, name, frames=30, **req):
    """The frames, each its picture and when: milliseconds into the hold."""
    a = cc.shoot(kind, cc.OUT / name, frames, every=0.05, action="hold", at=AT, **req)
    time.sleep(0.6)
    began = a["frames"][AT]["t"]
    return a["scale"], [(f["t"] - began, cc.picture(f["file"])) for f in a["frames"]]


def grey(picture, scale, y):
    """How light the row at `y` is, past its title."""
    return sum(picture.getpixel((int(150 * scale), int((y + 8) * scale))))


def folded(name):
    return next(g for g in sv.cmd({"do": "group", "name": name})["groups"] if g["name"] == name)["collapsed"]


def front():
    st = sv.sp("state")
    return next(x["url"].rsplit("/", 1)[-1] for x in st["tabs"] if x["id"] == st["activeID"])


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out")
    ap.add_argument("--app")
    ap.add_argument("--appearance", default="light")
    args = ap.parse_args()
    if args.app:
        sv.APP = str(Path(args.app).resolve())
    cc.APPEARANCE, cc.SCALE = args.appearance, 2 if args.out else 1
    cc.OUT = Path(args.out) if args.out else Path(sv.SUPPORT) / "frames"
    try:
        kind = cc.Grouped()
        sv.setup(splitView=True, **kind.prefs())
        sv.launch()
        cc.OUT.mkdir(parents=True, exist_ok=True)
        # Reading (Notes, Paper, Review), Work (Inbox, Calendar), Weather, News.
        made = dc.make()
        row = dc.names()
        kind.paint = {id: n for n, id in enumerate(made)}
        dc.drawn(kind, "warm")
        rows = dc.drawn(kind, "rest")

        hold(kind, "passing", 20, over=made[5], **{"for": 0.4})
        t.ok("a file over a tab on its way past: nothing", front() == "News", front())
        scale, frames = hold(kind, "held", 26, over=made[5], **{"for": 0.9})
        t.ok("a file held over a tab: it comes forward", front() == "Weather", front())
        # Under the grey the whole column has while a link or a file is over it.
        at = {round(ms): grey(p, scale, rows[5]) for ms, p in frames if 200 < ms < 700}
        rest = at[min(at)]
        lit = [ms for ms in at if abs(at[ms] - rest) > 9]
        t.ok("…its grey on a moment before, and not until then", lit and min(lit) >= 460, at)
        t.ok("…and no tab opened for it", dc.names() == row, dc.names())
        sv.sp("select", id=made[6])

        sv.cmd({"do": "group", "name": "Reading", "fold": True})
        t.ok("Reading folded", folded("Reading"))
        dc.drawn(kind, "warm2")
        scale, frames = hold(kind, "folder", 40, heading=0, **{"for": 1.3})
        # By when each was taken: a busy Mac takes fewer.
        shown = [round(ms) for n, (ms, _) in enumerate(frames) if (0, "row") in cc.marks(cc.OUT / f"folder-{n:02d}.png", scale, False)]
        t.ok("a folded group held over: its tabs are drawn, and not before its time", shown and min(shown) >= 700,
             (shown, [round(ms) for ms, _ in frames]))
        t.ok("…and it folds again, nothing let go in it", folded("Reading"))

        hold(kind, "link", 16, heading=0, carrying=f"{sv.BASE}/link", drop=True, **{"for": 0.3})
        t.ok("a link let go on a group's name goes in it, last", dc.names() == row[:3] + ["link"] + row[3:], dc.names())
        sv.sp("close", id=sv.sp("state")["activeID"])
        sv.sp("select", id=made[6])

        if folded("Reading"):
            sv.cmd({"do": "group", "name": "Reading", "fold": True})
        dc.drawn(kind, "warm3")
        hold(kind, "group", 16, over=made[5], group="Reading", drop=True, **{"for": 0.3})
        t.ok("a group let go over the loose tabs: under the groups, its tabs with it",
             dc.names() == row[3:5] + row[:3] + row[5:], dc.names())

        now = dc.names()
        hold(kind, "loose", 16, over=made[5], carrying=f"{sv.BASE}/link", drop=True, **{"for": 0.3})
        t.ok("a link let go on a tab is a tab among the rest", sorted(dc.names()) == sorted(now + ["link"]) and front() == "link", dc.names())
    finally:
        t.done()
        sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
