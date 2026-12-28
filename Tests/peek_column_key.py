#!/usr/bin/env python3
"""The hidden column out over the page from a key (#301), in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/peek_column_key.py`. It uses
the split suite's harness: started hidden, nothing brought forward,
everything removed afterwards. Show Sidebar Briefly is given ⌃⌥⌘P in the
saved shortcuts and pressed through the app's own key queue. With the column
beside the page it does nothing. Folded, it brings the column out over the
page, nothing docked, and it stays out until: the same key again, Esc, a
click on the page (a click on the column keeps it), or a tab picked; the
View menu's line says which. The strip across the top does the same. ⌘S on
a key-held peek docks it, and the hold is over.
"""
import json
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("peek-column-key")

KEY = {"key": "p", "command": True, "option": True, "control": True, "shift": False}


def state():
    s = sv.cmd({"do": "probe"})
    return {"folded": s["folded"], "peeking": s["peeking"], "held": s["peekHeld"]}


def press(code, chars, mods):
    sv.cmd({"do": "press", "code": code, "chars": chars, "mods": mods})
    time.sleep(0.6)
    return state()


def peek_key(): return press(35, "p", ["ctrl", "opt", "cmd"])
def escape(): return press(53, "\x1b", [])
def fold(on): sv.cmd({"do": "ui", "folded": on}); time.sleep(0.6)
def view_menu(): return sv.cmd({"do": "menus"})["menus"].get("View", [])


def lines():
    """The View menu's two lines for the tabs: away for good, and for a look."""
    menu = view_menu()
    at = menu.index("Show Tabs in Sidebar") + 1
    return menu[at:at + 2]


def click(x, y): sv.sp("mouse", points=[[x, y], [x, y]]); time.sleep(0.6); return state()


OUT = {"folded": True, "peeking": True, "held": True}
AWAY = {"folded": True, "peeking": False, "held": False}

t = sv.T()
try:
    sv.setup()
    subprocess.run(["defaults", "write", sv.SUITE, "shortcuts", "-data",
                    json.dumps({"view.peekColumn": {"key": KEY}}).encode().hex()], check=True)
    sv.launch()
    a = sv.page("a")
    b = sv.page("b")
    sv.sp("select", id=a); time.sleep(0.6)
    # The column down the side; a test world starts with the strip.
    sv.cmd({"do": "ui", "sidebar": True, "folded": False}); time.sleep(0.6)

    s = peek_key()
    t.ok("column beside the page: the key does nothing", s == {"folded": False, "peeking": False, "held": False}, s)

    fold(True)
    t.ok("folded: away", state() == AWAY, state())
    t.ok("View menu: Show Sidebar Briefly, under Show Sidebar", lines() == ["Show Sidebar", "Show Sidebar Briefly"], view_menu())
    s = peek_key()
    t.ok("the key brings it out over the page, nothing docked", s == OUT, s)
    t.ok("View menu, held out: Hide Sidebar, under Show Sidebar", lines() == ["Show Sidebar", "Hide Sidebar"], view_menu())
    time.sleep(1.5)
    t.ok("and it stays out", state() == OUT, state())
    s = peek_key()
    t.ok("the same key again puts it away", s == AWAY, s)

    peek_key()
    s = escape()
    t.ok("Esc puts it away", s == AWAY, s)

    peek_key()
    s = click(100, 600)
    t.ok("a click on the column keeps it out", s == OUT, s)
    s = click(700, 300)
    t.ok("a click on the page puts it away", s == AWAY, s)

    peek_key()
    sv.sp("select", id=b); time.sleep(0.6)
    t.ok("a tab picked puts it away", state() == AWAY, state())

    # ⌘S on it docks it: the column stays, beside the page now.
    peek_key()
    s = press(1, "s", ["cmd"])
    t.ok("⌘S docks it, and the hold is over", s == {"folded": False, "peeking": False, "held": False}, s)

    # The strip across the top, the same.
    sv.cmd({"do": "ui", "sidebar": False}); time.sleep(0.6)
    fold(True)
    t.ok("strip: View menu says Show Tab Bar Briefly", lines() == ["Show Tab Bar", "Show Tab Bar Briefly"], view_menu())
    s = peek_key()
    t.ok("strip: the key brings it down over the page", s == OUT, s)
    s = click(400, 20)
    t.ok("strip: a click on it keeps it", s == OUT, s)
    s = click(400, 400)
    t.ok("strip: a click on the page puts it away", s == AWAY, s)
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
