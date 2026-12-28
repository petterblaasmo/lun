#!/usr/bin/env python3
"""What Lun says it can do, where someone already looks, in the real app: the
first week's line under ⌘T's places (FirstWeek.swift), and what is always on
found by Find a setting (SettingsIndex.swift).

Build first (`./build.sh`), then `python3 Tests/first_week.py [PICTURES_DIR]`.
It uses the split suite's harness: started hidden, in a world of its own,
everything removed afterwards. Which line comes on which day is
FirstWeekTests' part; this is the line in the field, chosen and dropped.
With a folder, the field and the find field are pictured there, light and dark.
"""
import datetime
import os
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("first-week")
PICTURES = sys.argv[1] if len(sys.argv) > 1 else None
# The app from before has none of this to answer with: pictures alone.
BEFORE = os.environ.get("LUN_BEFORE") == "1"

TITLES = {"/maps": "Trail maps for the west", "/bread": "A plain loaf, step by step", "/ferry": "Ferry times, winter",
          "/films": "Films this week", "/garden": "What to sow in March", "/news": "The morning paper", "/hut": "Huts with a free bed"}


class H(BaseHTTPRequestHandler):
    def do_GET(self):
        title = TITLES.get(self.path, self.path.strip("/"))
        body = (f"<!doctype html><title>{title}</title><meta name=color-scheme content='light dark'>"
                f"<style>body{{font:17px -apple-system;margin:60px 80px;max-width:560px;line-height:1.5}}</style>"
                f"<h1>{title}</h1><p>Written for this picture: nothing here is a real page.</p><a href=/hut>Huts</a>").encode()
        self.send_response(200); self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)

    def log_message(self, *a): pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), H)
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://localhost:{srv.server_port}"


def write(key, *value): subprocess.run(["defaults", "write", sv.SUITE, key, *value])
def begun(days):
    """The welcome finished that many days ago."""
    at = datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(days=days)
    write("firstweek.since", "-date", at.strftime("%Y-%m-%d %H:%M:%S +0000"))
def said(tip):
    """That line was yesterday's, so today's is the next in turn."""
    day = datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(days=1)
    write("firstweek.today", f"<dict><key>tip</key><string>{tip}</string><key>day</key><date>{day:%Y-%m-%dT%H:%M:%SZ}</date></dict>")
def suggest(**f): return sv.cmd({"do": "suggest", **f})
def cmd_t():
    sv.cmd({"do": "press", "code": 17, "chars": "t", "mods": ["cmd"], "letgo": True}); time.sleep(0.8)
    return suggest()
def world(tabs=("/news", "/maps", "/bread")):
    """A few places been to, and a few tabs open, the first in front."""
    ids = []
    for path in tabs:
        ids.append(sv.sp("open", url=BASE + path)["resultID"]); time.sleep(0.5)
    for path in ("/ferry", "/films", "/garden", "/hut"):
        sv.cmd({"do": "history", "take": BASE + path, "title": TITLES[path]}); time.sleep(0.05)
    sv.sp("select", id=ids[0]); time.sleep(0.5)
    return ids
def fresh(days=None, after=None, **prefs):
    sv.setup(**{"newtab.floating": True, "newtab.recent": True, **prefs})
    if days is not None: begun(days)
    if after: said(after)


def week(t):
    fresh(); sv.launch(); world()
    s = cmd_t()
    t.ok("an install from before: the places and no more", s["editing"] and len(s["offers"]) == 5 and s["tip"] == "", s)
    sv.quit()

    fresh(days=1); sv.launch(); ids = world()
    s = cmd_t()
    t.ok("the first week: one line, under the same rows", s["tip"] == "groups" and len(s["offers"]) == 5, s)
    t.ok("Return's row is still New Tab", s["picked"] == 0 and s["offers"][0][1] == "command", s)
    picks = [suggest(action="walk", step=1)["picked"] for _ in range(5)]
    t.ok("the arrow keys never reach it", set(picks) <= {-1, 0, 1, 2, 3, 4}, picks)
    suggest(action="esc"); time.sleep(0.4)
    s = cmd_t()
    t.ok("the same line again the same day", s["tip"] == "groups", s)
    s = suggest(action="tip")
    t.ok("chosen: the page's tab in a group of its own, the field away",
         not s["editing"] and len(sv.sp("state")["groups"]) == 1 and s["tipDone"] == ["groups"], s)
    sv.sp("select", id=ids[1]); time.sleep(0.4)
    s = cmd_t()
    t.ok("used: gone, and nothing in its place today", s["tip"] == "" and len(s["offers"]) == 5, s)
    sv.quit()

    fresh(days=2, after="groups"); sv.launch(); world()
    s = cmd_t()
    t.ok("the next day, the next", s["tip"] == "boost", s)
    s = suggest(action="tip", drop=True)
    t.ok("its cross: gone, the field still up with its rows", s["tip"] == "" and s["editing"] and len(s["offers"]) == 5
         and s["tipDone"] == ["boost"], s)
    sv.quit()

    fresh(days=2, after="split"); sv.launch(); world()
    s = cmd_t()
    t.ok("hiding the tabs", s["tip"] == "fold", s)
    before = sv.sp("state").get("folded")
    s = suggest(action="tip"); time.sleep(0.6)
    t.ok("chosen, it does it", "fold" in s["tipDone"] and not s["editing"], (before, s))
    sv.quit()

    fresh(days=7.1); sv.launch(); world()
    t.ok("after seven days: nothing", cmd_t()["tip"] == "", suggest())
    sv.quit()


def finds(t):
    fresh(); sv.launch()
    for words, id in {"peek": "note.peek", "split": "note.optionLink", "rename": "note.rename", "sleep": "note.sleep",
                      "picture in picture": "note.float", "top hit": "note.topSuggestion", "previous tab": "note.closeBack"}.items():
        found = sv.cmd({"do": "settings", "find": words})["found"]
        hit = next((i for i in found if i["id"] == id), None)
        t.ok(f"“{words}” finds what is always there", hit and hit["note"] and hit["detail"].startswith("Always there: "), [i["id"] for i in found])
    sv.quit()


def shot(name, look):
    for _ in range(2):
        sv.cmd({"do": "layershot", "path": f"{PICTURES}/{name}-{look}", "frames": 1, "stage": True, "wide": True, "appearance": look}); time.sleep(0.5)
    os.replace(f"{PICTURES}/{name}-{look}-00.png", f"{PICTURES}/{name}-{look}.png")


def pictures():
    Path(PICTURES).mkdir(parents=True, exist_ok=True)
    kind = "before" if BEFORE else "after"
    for look in ("light", "dark"):
        for name, after, prefs, width in ([("field-groups", None, {"sidebar": True}, 1180)] if BEFORE else [
                ("field-groups", None, {"sidebar": True}, 1180), ("field-peek", "boost", {"sidebar": True}, 1180),
                ("field-top-narrow", "peek", {"sidebar": False}, 640)]):
            fresh(days=1, after=after, **prefs); write("look", "-string", look); sv.launch(); world()
            sv.cmd({"do": "resize", "width": width, "height": 760, "steps": 1}); time.sleep(0.5)
            cmd_t(); shot(f"{name}-{kind}", look)
            sv.quit()
        fresh(sidebar=True); write("look", "-string", look); sv.launch()
        sv.cmd({"do": "resize", "width": 1180, "height": 760, "steps": 1})
        page = sv.sp("open", url=BASE + "/news")["resultID"]; time.sleep(0.6)
        for words in ("split", "peek"):
            sv.cmd({"do": "ui", "show": "search://settings/general"}); time.sleep(0.8)
            # Taken up as the tab is shown again.
            sv.cmd({"do": "settings", "query": words}); sv.sp("select", id=page); time.sleep(0.4)
            sv.cmd({"do": "ui", "show": "search://settings/general"}); time.sleep(1)
            shot(f"find-{words}-{kind}", look)
        sv.quit()


def main():
    t = sv.T()
    try:
        if not BEFORE: week(t); finds(t)
        if PICTURES: pictures()
    finally:
        t.done()
        sv.finish()
    return 1 if t.failed else 0


if __name__ == "__main__":
    sys.exit(main())
