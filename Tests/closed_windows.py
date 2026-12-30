#!/usr/bin/env python3
"""A window closed while another stays open is freed, and comes back with its
tabs after a quit, in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/closed_windows.py`. It uses
the split suite's harness: started hidden, nothing brought forward, and its
folder moved to the Trash afterwards. Each cycle opens a second window and
closes it: NSApp.windows must not grow, and every new window's traffic
lights must be where the first window's are — a new window can be given a
freed one's address, and Lights must not take it for the old one.

Then the closed windows' own file, closed-windows.json (ClosedWindows.swift):
two windows closed, the app quit and started again, both listed in History ›
Recently Closed and neither open; one picked there and the other by ⇧⌘T come
back whole; a crash (kill -9) right after a close loses nothing; the last
window closed before a quit comes back open and is not listed; and Clear
History empties the file at once.
"""
import ctypes
import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import probe_settings  # noqa: E402
import split_view as sv  # noqa: E402

sv.use("closed-windows")

def trash():
    if os.path.exists(sv.SUPPORT):
        shutil.move(sv.SUPPORT, f"{sv.HOME}/.Trash/{os.path.basename(sv.SUPPORT)}.{time.time_ns()}")
    probe_settings.forget(sv.SUITE)
sv.wipe = trash

def windows(action, **f): return sv.cmd({"do": "windows", "action": action, **f})["windows"]
def alive(): return len(sv.cmd({"do": "probe"})["windows"])
def lights(n): return sv.cmd({"do": "probe", "window": n}).get("lights")
def asleep():
    """Whether the Mac's display sleeps. While it does, no window opened and
    closed is let go of: 0.6.14 and 0.7.0 alike (29 Dec 2026)."""
    screen = ctypes.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")
    return bool(screen.CGDisplayIsAsleep(screen.CGMainDisplayID()))
def listed(): return sv.cmd({"do": "windows"})["closed"]
def names(w): return [u.rsplit("/", 1)[-1] for u in w["tabs"] if u]
def rows(): return sorted(names(w) for w in windows(None))
def open_in(n, name):
    r = sv.cmd({"do": "split", "action": "open", "url": f"{sv.BASE}/{name}", "window": n})["resultID"]
    time.sleep(0.7); return r
def file():
    try: return json.load(open(f"{sv.SUPPORT}/closed-windows.json"))
    except FileNotFoundError: return None
def reopen(): sv.cmd({"do": "split", "action": "reopen", "window": 1}); time.sleep(1)
def closed_window(*pages):
    """A second window with these pages, closed."""
    n = len(windows("new")); time.sleep(0.4)
    for page in pages: open_in(n, page)
    windows("close", n=n); time.sleep(0.5)

t = sv.T()
try:
    sv.setup(); sv.launch()
    first = lights(1)
    counts, misplaced, dark = [], [], asleep()
    for i in range(20):
        n = len(windows("new")); time.sleep(0.4)
        if lights(n) != first: misplaced.append((i + 1, lights(n)))
        windows("close", n=n); time.sleep(0.3)
        counts.append(alive())
    # A window goes a moment after it closes, so any one count can be a little high.
    if dark or asleep(): print("  skip  closed windows are freed: the display is asleep, and frees none")
    else: t.ok("closed windows are freed: NSApp.windows stays flat", max(counts[-5:]) <= max(counts[:5]), counts)
    t.ok("every new window's lights where the first's are", first and not misplaced, (first, misplaced))
    # The closed windows' key monitors are gone; a window's own still answers.
    windows("new"); windows("front", n=1)
    sv.cmd({"do": "press", "window": 2, "code": 37, "chars": "l", "mods": ["cmd"]}); time.sleep(0.6)
    fields = [sv.cmd({"do": "probe", "window": n}).get("field") for n in (1, 2)]
    t.ok("⌘L in the window behind opens its own field, not the front one's", fields == [False, True], fields)

    # Past a quit.
    sv.quit(); sv.setup(); sv.launch()
    open_in(1, "stays")
    closed_window("a", "b"); closed_window("c")
    t.ok("two windows closed, both listed, newest first",
         [x.split(",")[0] for x in listed()] == ["Window with 1 Tab", "Window with 2 Tabs"], listed())
    text = json.dumps(file())
    t.ok("…and written, with no tab's own history", len(file() or []) == 2 and "keepsake" not in text, text[:300])
    sv.quit(); sv.launch(); time.sleep(0.5)
    t.ok("after a relaunch: one window open, both still listed, with when",
         rows() == [["stays"]] and [x.split(",")[0] for x in listed()] == ["Window with 1 Tab", "Window with 2 Tabs"]
         and all("Today" in x for x in listed()), (rows(), listed()))
    t.ok("…and ⇧⌘T's item says a window", sv.sp("state")["reopenTitle"] == "Reopen Closed Window", sv.sp("state")["reopenTitle"])
    windows("reopen-closed", n=2); time.sleep(0.6)
    t.ok("the older one picked in History: back with its tabs", rows() == [["a", "b"], ["stays"]], rows())
    reopen()
    t.ok("⇧⌘T: the other one back", rows() == [["a", "b"], ["c"], ["stays"]], rows())
    t.ok("nothing listed, and the file gone", listed() == [] and file() is None, (listed(), file()))

    # A tab closed after a window comes back before it, and after a crash
    # the window alone is there.
    closed_window("d")
    x = open_in(1, "x"); sv.cmd({"do": "split", "action": "close", "id": x, "window": 1}); time.sleep(0.4)
    reopen()
    t.ok("⇧⌘T: the tab closed last comes first", any("x" in w for w in rows()) and ["d"] not in rows(), rows())
    closed_window("e")
    for pid in sv.pids(): subprocess.run(["kill", "-9", pid])
    time.sleep(1); sv.launch(); time.sleep(0.5)
    t.ok("a crash right after a close: the closed ones listed, and none of them open",
         len(listed()) == 2 and ["d"] not in rows() and ["e"] not in rows(), (listed(), rows()))

    # Every window closed, one after another, then a quit.
    count = len(windows(None))
    for n in range(count, 0, -1): windows("close", n=n); time.sleep(0.4)
    last = rows()
    t.ok("the last window closed is kept, not listed", len(windows(None)) == 1 and len(listed()) == 2 + count - 1, (last, listed()))
    sv.quit(); sv.launch(); time.sleep(0.5)
    t.ok("…and comes back open after a quit, the others listed", rows() == last and len(listed()) == 2 + count - 1, (rows(), listed()))
    sv.cmd({"do": "history", "clear": "all"}); time.sleep(0.5)
    t.ok("Clear History: nothing listed, and the file gone", listed() == [] and file() is None, (listed(), file()))
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
