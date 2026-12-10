#!/usr/bin/env python3
"""Show Back History and Show Forward History (#1440), in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/history_menu_keys.py`.
Uses the split suite's harness: hidden, nothing shown, everything removed
afterwards. The menu itself is never opened here: the bench (`rewind`) says
what it would list, where it would open and whether the address field offers
its command, with the tabs in the column, across the top, with the address
above the page, with the buttons hidden and with the column folded away.
Opened and used with the arrow keys in HistoryMenuKeysTests.
"""
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("history-menu-keys")
t = sv.T()


def rewind(back=True): return sv.cmd({"do": "rewind", "back": back})


def under(r):
    """The menu's corner just under its button's foot."""
    b = r.get("button")
    return bool(b) and abs(r["at"][0] - b[0]) < 1 and abs(r["at"][1] - (b[1] + b[3] + 4)) < 1


def corner(r):
    """…or just inside the page's top left."""
    p = r.get("page")
    return r.get("button") == [] and bool(p) and abs(r["at"][0] - p[0] - 12) < 1 and abs(r["at"][1] - p[1] - 12) < 1


def visited():
    a = sv.page("a")
    sv.sp("select", id=a)
    time.sleep(0.5)
    fresh = rewind(), rewind(False)
    for path in ("b", "c", "d"):
        sv.cmd({"do": "go", "id": a, "url": f"{sv.BASE}/{path}"})
        sv.cmd({"do": "wait", "id": a})
        time.sleep(0.3)
    sv.ev(a, "history.back(); 1")
    time.sleep(1)
    return fresh


try:
    for name, prefs in [("the column", {"sidebar": True}),
                        ("across the top", {"sidebar": False}),
                        ("the address above the page", {"sidebar": True, "address.shown": True}),
                        ("the buttons hidden", {"sidebar": True, "helm.back.hidden": True, "helm.forward.hidden": True})]:
        sv.setup(**prefs)
        if "above" in name:
            subprocess.run(["defaults", "write", sv.SUITE, "address.place", "-string", "page"])
        sv.launch()
        sv.cmd({"do": "resize", "width": 1100, "height": 700, "steps": 1})
        fresh = visited()
        t.ok(f"{name}: no history, nothing to open and nothing offered",
             all(r.get("items") == [] and not r["offered"] for r in fresh), fresh)
        back, ahead = rewind(), rewind(False)
        t.ok(f"{name}: back lists the pages, nearest first", len(back["items"]) == 2 and back["offered"], back)
        t.ok(f"{name}: forward lists its one", len(ahead["items"]) == 1 and ahead["offered"], ahead)
        at = corner if "hidden" in name else under
        t.ok(f"{name}: each opens at its place", at(back) and at(ahead), (back, ahead))
        if name == "the column" or name == "across the top":
            sv.cmd({"do": "ui", "folded": True})
            time.sleep(1.2)
            back, ahead = rewind(), rewind(False)
            t.ok(f"{name}, folded away: both open in the page's corner",
                 back.get("folded") and corner(back) and corner(ahead), (back, ahead))
finally:
    t.done()
    sv.finish()
sys.exit(1 if t.failed else 0)
