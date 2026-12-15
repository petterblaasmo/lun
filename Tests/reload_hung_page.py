#!/usr/bin/env python3
"""Reload brings back a page that has stopped answering (#1512).

Build first (`./build.sh debug`), then `python3 Tests/reload_hung_page.py`.
It uses the split suite's harness in a world of its own: started hidden, no
window shown, everything removed afterwards.

The page goes into an endless loop. WebKit's own timer (the one behind
Safari's "This webpage is not responding") starts with the first thing asked
of the page, so the first ⌘R is a message it never reads, as any was before,
and one a few seconds later ends the process and loads the page in a new one.
"""
import json
import socket
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("reload-hung-page")
t = sv.T()


left = []


def answers(id, js, within=3):
    """The page's answer, or None when it gives none in time. A question left
    unanswered keeps its socket: the bench answers it as the page's process
    ends, and writing to one closed would end the copy under test."""
    c = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    c.settimeout(within)
    data = b""
    try:
        c.connect(sv.SOCK); c.sendall(json.dumps({"do": "eval", "id": id, "js": js}).encode() + b"\n")
        while b"\n" not in data:
            ch = c.recv(65536)
            if not ch: break
            data += ch
    except socket.timeout:
        left.append(c)
        return None
    c.close()
    return json.loads(data.split(b"\n", 1)[0] or b"{}").get("value")


def process(id): return next(x for x in sv.cmd({"do": "tabs"})["tabs"] if x["id"] == id)["process"]
def failure(id): return next(x for x in sv.cmd({"do": "tabs"})["tabs"] if x["id"] == id)["failure"]
def reload():
    sv.cmd({"do": "press", "code": 15, "chars": "r", "mods": ["cmd"]})


def until(check, seconds):
    end = time.time() + seconds
    while time.time() < end:
        if check(): return True
        time.sleep(0.2)
    return check()


try:
    sv.setup(sidebar=True); sv.launch()
    page = sv.page("stuck")
    t.ok("the page answers", answers(page, "document.title") == "stuck")
    first = process(page)
    reload(); time.sleep(1)
    t.ok("a page that answers keeps its process", process(page) == first, (first, process(page)))

    for round in (1, 2, 3):
        before = process(page)
        sv.ev(page, "setTimeout(() => { for (;;) {} }, 50); 1"); time.sleep(0.5)
        t.ok(f"{round}: the page has stopped answering", answers(page, "1") is None)
        reload(); time.sleep(5)
        reload()
        t.ok(f"{round}: reloaded, it answers again", until(lambda: answers(page, "document.title", 1) == "stuck", 10))
        t.ok(f"{round}: in a new process", process(page) not in (0, before), (before, process(page)))
        t.ok(f"{round}: with no error over it", failure(page) == "")
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
