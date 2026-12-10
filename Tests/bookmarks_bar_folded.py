#!/usr/bin/env python3
"""The bookmarks bar with the sidebar hidden (⌘S) and the address above the
page (#1399), in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/bookmarks_bar_folded.py`. It
uses the split suite's harness: started hidden in a world of its own, no
window shown or brought forward, everything removed afterwards. The retired
settings are as the shipped app fixes them (LUN_SETTLE=1).

With the address above the page, its row stays when the sidebar goes, and the
bookmarks bar stays under it, on either side. With no row there, the address
in the sidebar or hidden, the bar goes with the tabs, as it always did.

LUN_PICTURES keeps a picture of each, light and dark.
"""
import json
import os
import subprocess
import sys
import time
import uuid
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("bookmarks-bar-folded")
t = sv.T()
PICTURES = os.environ.get("LUN_PICTURES")
HEIGHT = 30  # BookmarksBar.height
ROW = 36     # Toolbar.height, edge to edge


def launch():
    """sv.launch, with the retired switches as the shipped app fixes them."""
    if os.path.exists(sv.SOCK): os.remove(sv.SOCK)
    before = sv.running()
    subprocess.run(["open", "-n", "-g", "-j", "--env", f"SEARCH_PROBE={sv.W}", "--env", "LUN_SETTLE=1", sv.APP])
    for _ in range(150):
        if os.path.exists(sv.SOCK): break
        time.sleep(0.1)
    time.sleep(2)
    sv.started.update((sv.running() - before) & sv.holding())


def world(place, side, shown=True):
    sv.quit()
    sv.setup(sidebar=True, **{"bookmarks.bar": True, "address.shown": shown})
    subprocess.run(["defaults", "write", sv.SUITE, "address.place", "-string", place])
    subprocess.run(["defaults", "write", sv.SUITE, "sidebar.position", "-string", side])
    marks = [{"id": str(uuid.uuid4()).upper(), "title": title, "url": f"{sv.BASE}/{title}"}
             for title in ("Reading", "Recipes", "Weather")]
    os.makedirs(sv.SUPPORT, exist_ok=True)
    json.dump(marks, open(f"{sv.SUPPORT}/bookmarks.json", "w"))
    launch()
    sv.cmd({"do": "resize", "width": 1000, "height": 600, "steps": 1})
    return sv.page("page")


def bar(**ui):
    if ui: sv.cmd({"do": "ui", **ui})
    time.sleep(0.8)
    return sv.cmd({"do": "bar"})


def picture(name):
    if not PICTURES: return
    os.makedirs(PICTURES, exist_ok=True)
    for look in ("light", "dark"):
        sv.cmd({"do": "ui", "look": look}); time.sleep(0.6)
        sv.cmd({"do": "layershot", "path": f"{PICTURES}/{name}-{look}", "frames": 1, "wide": True, "stage": True})
    sv.cmd({"do": "ui", "look": "light"})


def brief(at):
    return {"bar": at["barForTab"], "pageTop": at["pageTop"], "first": at["frames"][0]}


try:
    for side in ("left", "right"):
        name = f"address above the page, sidebar {side}"
        page = world("page", side)
        out = bar()
        print("      out:   ", brief(out))
        t.ok(f"{name}: shown, the bar is there", out["barForTab"], brief(out))
        picture(f"page-{side}-shown")
        away = bar(folded=True)
        print("      hidden:", brief(away))
        picture(f"page-{side}-hidden")
        t.ok(f"{name}: hidden, the bar stays", away["barForTab"], brief(away))
        t.ok(f"{name}: hidden, the page starts under the row and the bar", abs(away["pageTop"] - ROW - HEIGHT) <= 1, brief(away))
        x, y, _, tall = away["frames"][0]
        t.ok(f"{name}: hidden, the bar is between the row and the page", away["barForTab"] and ROW <= y and y + tall <= ROW + HEIGHT, brief(away))
        t.ok(f"{name}: hidden, the bar starts at the window's edge", away["barForTab"] and 0 < x < 20, brief(away))
        peek = bar(peek=True)
        t.ok(f"{name}: peeking out, the bar stays where it is", away["barForTab"] and brief(peek) == brief(away), brief(peek))
        picture(f"page-{side}-peek")
        bar(peek=False)
        sv.sp("newTab")
        blank = bar()
        t.ok(f"{name}: hidden, a new tab has it too", blank["barForTab"] and blank["active"] == "", brief(blank))
        sv.sp("select", id=page)
        filled = bar(fullscreen=True)
        t.ok(f"{name}: hidden, in full screen it is there", filled["barForTab"], brief(filled))
        bar(fullscreen=False)
        back = bar(folded=False)
        t.ok(f"{name}: shown again, all where it was", brief(back) == brief(out), brief(back))

    for side in ("left", "right"):
        for place, shown, name in (("side", True, "address in the sidebar"), ("page", False, "address hidden")):
            name = f"{name}, sidebar {side}"
            world(place, side, shown)
            out = bar()
            print("      out:   ", brief(out))
            t.ok(f"{name}: shown, the bar is there", out["barForTab"], brief(out))
            away = bar(folded=True)
            print("      hidden:", brief(away))
            t.ok(f"{name}: hidden, the bar goes with the tabs", not away["barForTab"] and abs(away["pageTop"]) <= 1, brief(away))
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
