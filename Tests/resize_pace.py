#!/usr/bin/env python3
"""The window taken to another size with 40 tabs open, every display frame timed (#1636).

Build first (`./build.sh`), then `python3 Tests/resize_pace.py [rounds]`.
PERF_APP=<path to Lun.app> times another build (a copy kept for
before/after). A hidden probe starts with 40 tabs on local pages, the tabs
down the side; Bench "paceframes" (kind "zoom") stages its window far off
every screen (FoldFrames.stage) and takes it from 900×600 to 1700×1050 in
30 frames, and back, as Fill, Zoom and a tiling of the window do.

Prints one JSON line of medians: the gaps between frames (p95, max; late:
over 13 ms), the main thread's busy time and its longest pass, the CPU used,
and how many times each counted view's body ran (`bodies`; before the fix
ContentView's ran once a frame, for the window's size alone).
"""
import json
import os
import statistics
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("resize-pace")
if os.environ.get("PERF_APP"):
    sv.APP = os.environ["PERF_APP"]
ROUNDS = int(sys.argv[1]) if len(sys.argv) > 1 and sys.argv[1].isdigit() else 8
KEYS = ("gapMedian", "gapP95", "gapMax", "late", "busyMs", "longestPass", "passP95", "cpuMs", "stepMedianMs")
SMALL, LARGE = [900, 600], [1700, 1050]


def world():
    os.makedirs(sv.SUPPORT, exist_ok=True)
    tabs = [{"url": f"{sv.BASE}/r{k}", "title": f"resize tab {k} with a longer title"} for k in range(40)]
    json.dump({"tabs": tabs, "active": 20}, open(f"{sv.SUPPORT}/session.json", "w"))


def med(rs, k): return round(statistics.median(r[k] for r in rs), 1)


try:
    sv.setup(sidebar=True)
    world()
    sv.launch()
    time.sleep(2)
    out = {"tabs": len(sv.sp("state")["tabs"])}
    # Warmed up: the first sizes build what every later one reuses.
    for a, b in ((SMALL, LARGE), (LARGE, SMALL)):
        sv.cmd({"do": "paceframes", "kind": "zoom", "from": a, "to": b, "steps": 30, "every": 1 / 60, "tail": 0.6})
        time.sleep(0.4)
    runs = []
    for r in range(ROUNDS):
        a, b = (SMALL, LARGE) if r % 2 == 0 else (LARGE, SMALL)
        runs.append(sv.cmd({"do": "paceframes", "kind": "zoom", "from": a, "to": b, "steps": 30, "every": 1 / 60,
                            "tail": 0.6}))
        time.sleep(0.4)
    out["zoom"] = {k: med(runs, k) for k in KEYS}
    names = sorted({n for r in runs for n in r["bodies"]})
    out["bodies"] = {n: statistics.median(r["bodies"].get(n, 0) for r in runs) for n in names}
    out["hz"] = runs[0]["hz"]
    print(json.dumps(out))
finally:
    sv.finish()
