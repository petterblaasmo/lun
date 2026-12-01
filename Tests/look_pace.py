#!/usr/bin/env python3
"""Settings › Appearance's space colour picker, every display frame timed
while its Grain, its Strength or a colour point is dragged.

Build first (`./build.sh`), then `python3 Tests/look_pace.py [rounds] [app]`.
A hidden probe starts with 2 spaces of 40 tabs, the tabs down the side, a
three-colour gradient on the first; Bench "paceframes" (kind "look") stages
the window far off every screen, opens Settings › Appearance in a tab, and
moves the picker 240 times, one move every 1/120 s, as a drag moves it.

Prints a JSON line of medians for each: the main run loop's pass (median,
p95: a step's whole cost, the views' updates included), the gaps between
display frames (p95, late: over 13 ms), the CPU used, and how many times
the views that count themselves were built. At 120 Hz a frame is 8.3 ms.
Keep the display awake (`caffeinate -d`): asleep, no frame is timed.
"""
import json
import os
import statistics
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("look-pace")
ROUNDS = int(sys.argv[1]) if len(sys.argv) > 1 and sys.argv[1].isdigit() else 3
if len(sys.argv) > 2:
    sv.APP = sys.argv[2]
IDS = [sv.FIRST_SPACE.upper(), "5E4C0000-0000-4000-8000-0000000010C2"]
KEYS = ("passMedian", "passP95", "gapP95", "late", "busyMs", "cpuMs")


def world():
    os.makedirs(sv.SUPPORT, exist_ok=True)
    json.dump([{"id": i, "name": f"S{n}", "colour": n + 2, "sharesSignIns": True} for n, i in enumerate(IDS)],
              open(f"{sv.SUPPORT}/spaces.json", "w"))
    for n, i in enumerate(IDS):
        tabs = [{"url": f"{sv.BASE}/s{n}-{k}", "title": f"space {n} tab {k} with a longer title"} for k in range(40)]
        json.dump({"tabs": tabs, "active": 20},
                  open(f"{sv.SUPPORT}/" + ("session.json" if n == 0 else f"session-{i}.json"), "w"))


try:
    sv.setup(sidebar=True, spaces=True)
    world()
    sv.launch()
    sv.cmd({"do": "resize", "width": 1280, "height": 820, "steps": 1})
    time.sleep(2)
    out = {}
    for what in ("grain", "strength", "point"):
        sv.cmd({"do": "paceframes", "kind": "look", "what": what, "steps": 40, "tail": 0.5}); time.sleep(0.5)
        runs = []
        for _ in range(ROUNDS):
            runs.append(sv.cmd({"do": "paceframes", "kind": "look", "what": what, "steps": 240, "tail": 0.5}))
            time.sleep(0.6)
        row = {k: round(statistics.median(r[k] for r in runs), 1) for k in KEYS}
        row["hz"] = runs[0]["hz"]
        row["bodies"] = runs[-1]["bodies"]
        out[what] = row
        print(what, json.dumps(row), flush=True)
    print(json.dumps(out))
finally:
    sv.finish()
