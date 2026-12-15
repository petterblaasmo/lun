#!/usr/bin/env python3
"""A page that crashes in a peek comes back (#1561).

Build first (`./build.sh debug`), then `python3 Tests/peek_crash.py`. It uses
the split suite's harness in a world of its own: started hidden, no window
shown, everything removed afterwards.

The peek's WebKit process is killed outright, as a crash ends it: twice it
loads again by itself, the third time in a minute it says so, as a tab does.
Out of sight behind another tab (Peek stays with its tab) it waits until it
is in front again.
"""
import os
import signal
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("peek-crash")
t = sv.T()


def in_peek(js): return sv.cmd({"do": "peek", "js": js}).get("value")
def look(): return sv.cmd({"do": "peek", "look": True})


def until(check, seconds=8):
    end = time.time() + seconds
    while time.time() < end:
        try:
            if check(): return True
        except Exception: pass
        time.sleep(0.2)
    return False


def open_peek(under):
    sv.cmd({"do": "select", "id": under}); time.sleep(0.3)
    sv.cmd({"do": "peek", "url": f"{sv.BASE}/peeked"})
    return until(lambda: in_peek("document.title") == "peeked")


def kill():
    pid = look()["process"]
    os.kill(pid, signal.SIGKILL)
    return pid


try:
    sv.setup(**{"links.peek.stays": True}); sv.launch()
    under, other = sv.page("under"), sv.page("other")
    t.ok("a peek opens", open_peek(under), look())
    # Hidden first: what dies out of sight waits.
    sv.cmd({"do": "select", "id": other}); time.sleep(0.5)
    kill(); time.sleep(2)
    t.ok("hidden, it isn't loaded again", look()["process"] == 0 or in_peek("document.title") != "peeked", look())
    sv.cmd({"do": "select", "id": under})
    t.ok("in front again, it loads", until(lambda: in_peek("document.title") == "peeked"), look())
    sv.cmd({"do": "peek", "url": "close"}); time.sleep(0.5)

    t.ok("another peek opens", open_peek(under), look())
    for round in (1, 2):
        before = kill()
        t.ok(f"death {round}: it loads again by itself",
             until(lambda: look()["process"] not in (0, before) and in_peek("document.title") == "peeked"), look())
    kill()
    t.ok("the third says so, with Try again", until(lambda: look()["failure"] == "This page kept crashing."), look())
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
