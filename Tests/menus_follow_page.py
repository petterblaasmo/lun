#!/usr/bin/env python3
"""The menu bar's items follow the page in front, with no key pressed.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/menus_follow_page.py`.
A tab says itself that its page changed, not through the window, so Share,
Print and Boost stayed grey in the menus on a page opened in an empty tab, and
Back on one come to by a link, until something else drew the menus again.
AppKit fills a menu as it opens, from what SwiftUI drew last: each is filled
that way here (Bench `menus`) and then read, never opened. An item's key is
another matter: it meets the item as it was last filled, so a key is only
pressed here after that. PERF_APP names another build to ask.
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
STEPS = [("Tabs", "Back"), ("Tabs", "Forward")]
SLEEP = [("Tabs", "Put to Sleep")]


class Slow(sv.H):
    """/slow has a picture that takes four seconds to come."""
    def do_GET(self):
        if self.path == "/picture":
            time.sleep(4)
        if self.path != "/slow":
            return super().do_GET()
        body = b"<!doctype html><title>slow</title><img src=/picture>"
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


sv.srv.RequestHandlerClass = Slow


def look(items):
    """Each item as its menu would open with it now."""
    sv.cmd({"do": "menus"})
    return {title: "grey" if sv.cmd({"do": "greyed", "in": menu, "title": title})["greyed"] else "on"
            for menu, title in items}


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
    command()
    held = look(PAGE)
    t.ok("⌘ down and up: still there", set(held.values()) == {"on"}, held)
    sv.cmd({"do": "press", "chars": "b", "code": 11, "mods": ["cmd", "opt"], "held": 0.2})
    time.sleep(0.6)
    t.ok("⌥⌘B, which only the menu answers, opens Boost", sv.cmd({"do": "boost"})["open"] != "")
    sv.cmd({"do": "boost", "open": ""})

    first = look(STEPS)
    t.ok("one page: nothing to go back to", first == {"Back": "grey", "Forward": "grey"}, first)
    sv.ev(tab, f"var a = document.createElement('a'); a.href = '{sv.BASE}/two'; document.body.append(a); a.click(); 1")
    sv.cmd({"do": "wait", "id": tab})
    time.sleep(1.5)
    second = look(STEPS)
    t.ok("a link followed, no key pressed: Back is there", second == {"Back": "on", "Forward": "grey"}, second)
    sv.cmd({"do": "press", "chars": "[", "code": 33, "mods": ["cmd"], "held": 0.2})
    time.sleep(1.5)
    t.ok("⌘[ goes back", sv.ev(tab, "location.pathname") == "/one", sv.ev(tab, "location.pathname"))
    third = look(STEPS)
    t.ok("Forward is there now, and Back is grey", third == {"Back": "grey", "Forward": "on"}, third)

    # What says nothing as it changes is put right as the menu bar is used: a
    # page may sleep once it has loaded, with another tab to go to.
    sv.page("three")
    sv.cmd({"do": "go", "id": tab, "url": f"{sv.BASE}/slow"})
    time.sleep(1)
    sv.sp("select", id=tab)
    time.sleep(1)
    loading = look(SLEEP)
    t.ok("a page still loading stays awake", loading == {"Put to Sleep": "grey"}, loading)
    sv.cmd({"do": "wait", "id": tab})
    time.sleep(1.5)
    quiet = look(SLEEP)
    sv.cmd({"do": "greyed", "in": "Tabs", "title": "Put to Sleep", "opened": True})
    slept = look(SLEEP)
    t.ok("Put to Sleep, as the menus open once it has loaded: there", slept == {"Put to Sleep": "on"}, slept)
    print(json.dumps({"blank": blank, "page": after, "held": held, "steps": [first, second, third], "sleep": [loading, quiet, slept]}))
finally:
    t.done()
    sv.finish()
sys.exit(1 if t.failed else 0)
