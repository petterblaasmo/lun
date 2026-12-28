#!/usr/bin/env python3
"""The folded column out for a look, with Settings' "Page makes room for the
sidebar" on: the page makes room for it, frame by frame.

Build first (`./build.sh`), then `python3 Tests/peek_makes_room.py`. A hidden
probe in a world of its own (split_view.py's harness); Bench "foldframes"
stages its window far off every screen, brings the folded column out and
puts it away (View › Show Sidebar Briefly), and records where the column and the
page are at every display frame.

Before: the column came out over the page, as a card with a shadow, in some
100 ms, the page as wide as ever under it; ⌘S then swapped it for the docked
column and laid the page out beside that, a second move for one thing.

With the switch on it is the docked column from the start. The page's near
edge is at the column's on every frame, the page is laid out once at its new
size and carried there (PageRide.whole; Tests/peek_pace.py times it on heavy
pages), and ⌘S with the column out only keeps it: not a point of anything
moves.
"""
import json
import os
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("peek-room")
t = sv.T()


def run(name, right=False, cards=True):
    sv.setup(sidebar=True)
    subprocess.run(["defaults", "write", sv.SUITE, "layout.cards", "-bool", "true" if cards else "false"])
    subprocess.run(["defaults", "write", sv.SUITE, "sidebar.position", "-string", "right" if right else "left"])
    subprocess.run(["defaults", "write", sv.SUITE, "sidebar.makesRoom", "-bool", "true"])
    os.makedirs(sv.SUPPORT, exist_ok=True)
    tabs = [{"url": f"{sv.BASE}/tab-{i}", "title": f"tab {i}"} for i in range(12)]
    json.dump({"tabs": tabs, "active": 0}, open(f"{sv.SUPPORT}/session.json", "w"))
    sv.launch()
    sv.cmd({"do": "resize", "width": 1200, "height": 760, "steps": 1})
    time.sleep(2)
    sv.cmd({"do": "foldframes", "times": 3, "rest": 0.8})  # staged, warmed up, and folded
    a = sv.cmd({"do": "foldframes", "times": 6, "steps": ["peek"], "track": True, "span": 1.0, "rest": 0.5})
    frame = 1000 / (a["hz"] or 60)
    t.ok(f"{name}: staged off every screen", a["frame"][0] <= -10000, a["frame"])
    worst = sorted(p["worst"] for p in a["presses"])
    t.ok(f"{name}: no gap past three frames, but in one of six", worst[-2] <= 3 * frame + 1, (worst, frame))
    for p in a["presses"][2:4]:
        way = "out" if p["peeking"] else "away"
        tr = [f for f in p["track"] if "slot" in f and "column" in f]
        wide = tr[0]["window"][2]
        # The page's edge on the column's side, and how far the column is in.
        edge = [wide - f["slot"][0] - f["slot"][2] if right else f["slot"][0] for f in tr]
        rest = tr[-1 if way == "out" else 0]
        room = edge[-1 if way == "out" else 0]
        came = [room - abs(rest["column"] - f["column"]) for f in tr]
        off = max(abs(a - max(0, b)) for a, b in zip(edge, came))
        t.ok(f"{name}, {way}: the page has made the column's room", room >= 200, room)
        t.ok(f"{name}, {way}: the page's edge is at the column's on every frame", off <= 9, off)
        t.ok(f"{name}, {way}: the page is laid out once, at its new size", len(p["pageWidths"]) <= 2, p["pageWidths"])
        steps = [b - a for a, b in zip(edge, edge[1:])]
        on = 1 if way == "out" else -1
        t.ok(f"{name}, {way}: one way, never back", all(s * on >= -0.5 for s in steps), steps)
        # Nothing there at once: it starts from rest, and the page's edge
        # never moves further in a frame than the column does.
        column = [f["column"] for f in tr]
        fastest = max(abs(b - a) for a, b in zip(column, column[1:]))
        t.ok(f"{name}, {way}: no jump", max(abs(s) for s in steps) <= fastest + 2, (max(abs(s) for s in steps), fastest))
    # Out, and kept by ⌘S.
    b = sv.cmd({"do": "foldframes", "times": 2, "steps": ["peek", "fold"], "track": True, "span": 1.0, "rest": 0.5})
    out, kept = b["presses"]
    t.ok(f"{name}: ⌘S keeps it", kept["was"] and not kept["folded"] and not kept["peeking"], (kept["folded"], kept["peeking"]))
    still = {json.dumps([f.get(k) for k in ("slot", "pageSize", "column", "buttons")]) for f in kept["track"]}
    t.ok(f"{name}: and nothing moves", kept["moved"] == 0 and len(kept["pageWidths"]) == 1 and len(still) == 1, still)
    sv.quit()


try:
    run("card")
    run("edge to edge", cards=False)
    run("on the right", right=True)
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
