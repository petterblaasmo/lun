#!/usr/bin/env python3
"""The menu bar's items follow the page in front, with no key pressed.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/menus_follow_page.py`.
A tab says itself that its page changed, not through the window, so Share,
Print and Boost stayed grey on a page opened in an empty tab, and Back on one
come to by a link, until something else drew the menus again. A key for a
greyed item does nothing. Hidden: the menu bar is read and told it is used
(Bench `greyed`), never opened. PERF_APP names another build to ask.
"""
import json
import os
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.APP = os.path.realpath(os.environ.get("PERF_APP", sv.APP))
sv.use("menus-follow-page")
t = sv.T()
PAGE = [("File", "Share"), ("File", "Print"), ("Edit", "Copy Clean Link"), ("View", "Boost This Site"),
        ("View", "Developer Mode"), ("Bookmarks", "Add This Page")]
B = dict(chars="b", code=11, mods=["cmd", "opt"], held=0.2)


def item(menu, title, **f): return sv.cmd({"do": "greyed", "in": menu, "title": title, **f})
def grey(menu, title): return item(menu, title)["greyed"]
def look(items): return {title: "grey" if grey(menu, title) else "on" for menu, title in items}
def boosting(): return sv.cmd({"do": "boost"})["open"] != ""


def command():
    """⌘ down and up, with no key between."""
    sv.cmd({"do": "press", "alone": True, "mods": ["cmd"], "held": 0.3})
    time.sleep(0.4)


def go(id, name):
    sv.cmd({"do": "go", "id": id, "url": f"{sv.BASE}/{name}"})
    sv.cmd({"do": "wait", "id": id})
    time.sleep(1)


try:
    sv.setup(sidebar=True, **{"tabs.split": False})
    sv.launch()
    sv.cmd({"do": "resize", "width": 1100, "height": 700, "steps": 1})
    time.sleep(1)
    tab = next(x["id"] for x in sv.cmd({"do": "tabs"})["tabs"] if not x.get("url"))
    blank = look(PAGE)
    t.ok("an empty tab: nothing to share, print or boost", set(blank.values()) == {"grey"}, blank)

    go(tab, "one")
    after = look(PAGE)
    t.ok("a page in it, no key pressed: all of them are there", set(after.values()) == {"on"}, after)
    sv.cmd({"do": "press", **B})
    time.sleep(0.6)
    t.ok("⌥⌘B, which only the menu answers, opens Boost", boosting())
    sv.cmd({"do": "boost", "open": ""})
    command()
    held = look(PAGE)
    t.ok("⌘ down and up: as they were", held == after, held)

    t.ok("one page: nothing to go back to", grey("Tabs", "Back"))
    sv.ev(tab, f"var a = document.createElement('a'); a.href = '{sv.BASE}/two'; document.body.append(a); a.click(); 1")
    sv.cmd({"do": "wait", "id": tab})
    time.sleep(1.5)
    t.ok("a link followed, no key pressed: Back is there", not grey("Tabs", "Back"))
    command()
    t.ok("⌘ down and up: still there", not grey("Tabs", "Back"))
    sv.cmd({"do": "press", "chars": "[", "code": 33, "mods": ["cmd"], "held": 0.2})
    time.sleep(1.5)
    t.ok("⌘[ goes back", sv.ev(tab, "location.pathname") == "/one", sv.ev(tab, "location.pathname"))
    now = look([("Tabs", "Back"), ("Tabs", "Forward")])
    t.ok("Forward is there now, and Back is grey", now == {"Back": "grey", "Forward": "on"}, now)

    # What says nothing as it changes is put right as the menu bar is used:
    # with another tab to go to, the page in front may sleep.
    sv.page("three")
    sv.sp("select", id=tab)
    time.sleep(1)
    go(tab, "four")
    slept = item("Tabs", "Put to Sleep", opened=True)
    t.ok("Put to Sleep, as the menus open: there", not slept["opened"], slept)
    print(json.dumps({"blank": blank, "page": after, "held": held, "sleep": slept}))
finally:
    t.done()
    sv.finish()
sys.exit(1 if t.failed else 0)
