#!/usr/bin/env python3
"""Put to Sleep on a key of your own (#312), in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/sleep_front_key.py`. It uses
the split suite's harness: started hidden, nothing brought forward,
everything removed afterwards. Put to Sleep is given ⌃⌥⌘Z in the saved
shortcuts and pressed through the app's own key queue, with four pages in
a row, d and then b looked at. On b it goes back to d, the tab looked at
before it, as a quick ⌃Tab does, not to a neighbour in the row; b goes to
sleep, and the others stay awake.
The Tabs menu has the line. With a single tab left in the row there is
nowhere to go, and the key does nothing.
"""
import json
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("sleep-front-key")

KEY = {"key": "z", "command": True, "option": True, "control": True, "shift": False}


def tab(st, id): return next((x for x in st["tabs"] if x["id"] == id), {})


def press():
    sv.cmd({"do": "press", "code": 6, "chars": "z", "mods": ["ctrl", "opt", "cmd"]})
    time.sleep(0.4)
    for _ in range(30):
        st = sv.sp("state")
        if all(not x.get("loading") for x in st["tabs"]): break
        time.sleep(0.2)
    time.sleep(1.5)
    return sv.sp("state")


t = sv.T()
try:
    sv.setup()
    subprocess.run(["defaults", "write", sv.SUITE, "shortcuts", "-data",
                    json.dumps({"tabs.sleep": {"key": KEY}}).encode().hex()], check=True)
    sv.launch()
    a, b, c, d = sv.page("a"), sv.page("b"), sv.page("c"), sv.page("d")
    st = sv.sp("state")
    for x in st["tabs"]:
        if x["id"] not in (a, b, c, d): sv.sp("close", id=x["id"])
    for id in (d, b):
        sv.sp("select", id=id); time.sleep(0.5)
    tabs = sv.cmd({"do": "menus"})["menus"].get("Tabs", [])
    t.ok("the Tabs menu has Put to Sleep", "Put to Sleep" in tabs, tabs)

    st = press()
    t.ok("goes back to the tab looked at before", st["activeID"] == d, (st["activeID"], d))
    t.ok("and the tab left is asleep", tab(st, b).get("asleep") is True, tab(st, b))
    t.ok("the others stay awake", not any(tab(st, x).get("asleep") for x in (a, c, d)),
         [tab(st, x) for x in (a, c, d)])

    # One tab left: nowhere to go, nothing done.
    for id in (a, b, c): sv.sp("close", id=id); time.sleep(0.3)
    st = press()
    t.ok("one tab: stays on it", st["activeID"] == d and len(st["tabs"]) == 1, (st["activeID"], len(st["tabs"])))
    t.ok("one tab: awake", tab(st, d).get("asleep") is False, tab(st, d))
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
