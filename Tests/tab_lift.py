#!/usr/bin/env python3
"""The card a tab is carried as once it is off its row (TabLift), in a
hidden probe.

Build first (`./build.sh`), then `python3 Tests/tab_lift.py` (needs Pillow
and numpy). column_carry.py's hand and pictures: the column, or with
`--strip` the row across the top, in a window staged off every screen. The
card is a window of its own, pictured by itself ("lift") with where it lies.

A tab is carried out over the page, held there, and Escape pressed ("escape").
Checked: the card lies where the tab was taken, under the hand, as wide as
its row (140 to 240 points); it goes back to the row's place, never past it,
and is gone within half a second; the tabs are as they were.

`--out DIR` keeps the pictures; `--app PATH` runs another build;
`--appearance dark`; `--reduce` with Reduce Motion: it only fades.
"""
import argparse
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402
import column_carry as cc  # noqa: E402

sv.use("tab-lift")
t = sv.T()
# The room round the card in its window, for its shadow (TabLift.margin).
MARGIN = 32


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out")
    ap.add_argument("--app")
    ap.add_argument("--appearance", default="light")
    ap.add_argument("--strip", action="store_true")
    ap.add_argument("--reduce", action="store_true")
    args = ap.parse_args()
    if args.app:
        sv.APP = str(Path(args.app).resolve())
    cc.APPEARANCE, cc.SCALE = args.appearance, 2 if args.out else 1
    cc.OUT = Path(args.out) if args.out else Path(sv.SUPPORT) / "frames"
    kind = cc.Strip() if args.strip else cc.Kind()
    kind.paint_all = {}
    try:
        sv.setup(splitView=True, **kind.prefs())
        sv.launch()
        cc.OUT.mkdir(parents=True, exist_ok=True)
        made = kind.make()
        kind.paint_all = {n: id for id, n in kind.paint.items()}
        before = sv.order(sv.sp("state"))
        _, _, rows = cc.at_rest(kind, "rest")
        lead = rows[2][0]
        # From a little into the row, out over the page and held there.
        start = [lead + 30, 14] if args.strip else [70, lead + 8]
        end = [start[0] + 120, 260] if args.strip else [430, start[1] + 90]
        steps = 24
        hand = [start] + [[float(a + (b - a) * n / steps) for a, b in zip(start, end)] for n in range(1, steps + 1)] + [end] * 24
        shot = cc.shoot(kind, cc.OUT / "carry", len(hand) + 45, action="carry", hand=hand, lift=True, escape=True,
                        reduceMotion=args.reduce)
        hands, frames = shot["hands"], shot["frames"]
        let_go = hands[-1][0]
        # Held still from the hand's last step on; a busy Mac takes few pictures.
        still = [f for f in frames if hands[steps + 1][0] < f["t"] < let_go - 20]
        held = [f for f in still if "lift" in f]
        t.ok("the card is out while it is held", held and len(held) == len(still), (len(held), len(still)))
        card = lambda f: (f["lift"]["x"] + MARGIN, f["lift"]["y"] + MARGIN, f["lift"]["w"] - 2 * MARGIN, f["lift"]["h"] - 2 * MARGIN)
        x, y, w, h = card(held[-1])
        t.ok("as wide as its row, 140 to 240 points", 140 <= w <= 240, w)
        t.ok("under the hand", x <= end[0] <= x + w and y <= end[1] <= y + h, (x, y, w, h, end))
        going = [f for f in frames if "lift" in f and f["t"] >= let_go]
        last = max([f["t"] for f in going], default=0)
        t.ok("Escape: gone within half a second", going and last - let_go < 500, last - let_go)
        if args.reduce:
            t.ok("Reduce Motion: it stays where it is", all(abs(card(f)[1] - y) < 1 for f in going), [card(f)[:2] for f in going])
        else:
            down = [card(f)[1] for f in going]
            t.ok("on its way home", down == sorted(down, reverse=True) and down[-1] < y - (100 if args.strip else 60), down)
        # Its window taken out of sight, nothing over the page.
        t.ok("no card in the last frames", all("lift" not in f for f in frames[-10:]))
        time.sleep(0.5)
        t.ok("the tabs as they were", sv.order(sv.sp("state")) == before)
        print("  held", (x, y, w, h), "home by", [tuple(round(v) for v in card(f)[:2]) + (round(f["lift"]["alpha"], 2),) for f in going])
    finally:
        t.done()
        sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
