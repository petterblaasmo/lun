#!/usr/bin/env python3
"""⌘F with a peek up looks in the peek, in a hidden probe.

Build first (`./build.sh debug`), then `python3 Tests/peek_find.py`. It uses
the split suite's harness in a world of its own (peek-find): started hidden,
everything removed afterwards.

The words are counted in the peek and not in the page under it. Escape closes
the find bar first and the peek next; a peek put away gives the search back
to the page; one kept goes on where it was.
"""
import http.server
import sys
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("peek-find")
t = sv.T()

WORDS = {"/page": 1, "/peek": 3}


class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        body = ("<!doctype html><title>orchids</title><p>" + "orchid " * WORDS.get(self.path, 0)).encode()
        self.send_response(200); self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)

    def log_message(self, *a): pass


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
threading.Thread(target=server.serve_forever, daemon=True).start()
BASE = f"http://localhost:{server.server_port}"


def until(check, seconds=4):
    for _ in range(int(seconds * 10)):
        if check(): return True
        time.sleep(0.1)
    return False


def shown(): return sv.cmd({"do": "probe"})["peekShown"]
def state(): return sv.sp("state")
def says(what): return until(lambda: state().get("findStatus") == what)
def press(code, chars, *mods): sv.cmd({"do": "press", "code": code, "chars": chars, "mods": list(mods)}); time.sleep(0.4)
def esc(): press(53, "\x1b")


def peek():
    sv.cmd({"do": "peek", "url": f"{BASE}/peek"})
    return until(lambda: shown() and sv.cmd({"do": "peek", "js": "document.readyState"}).get("value") == "complete")


try:
    sv.setup(); sv.launch()
    under = sv.cmd({"do": "open", "url": f"{BASE}/page"})["id"]; time.sleep(1)
    sv.cmd({"do": "select", "id": under}); time.sleep(0.4)

    t.ok("a peek over the page", peek())
    # Twice: the page has ⌘F first, and WebKit never hands it back unused in
    # a window that is hidden (PressAgain).
    press(3, "f", "cmd")
    if not state().get("finding"): press(3, "f", "cmd")
    t.ok("⌘F opens the find bar", state().get("finding") is True)
    t.ok("the words are counted in the peek", sv.cmd({"do": "find", "text": "orchid"}).get("status") == "1 of 3", state().get("findStatus"))
    esc()
    t.ok("Escape closes the find bar", state().get("finding") is False)
    t.ok("…and leaves the peek", shown())
    esc()
    t.ok("Escape again puts the peek away", until(lambda: not shown()))

    t.ok("find on the page itself", sv.cmd({"do": "find", "text": "orchid"}).get("status") == "1 of 1")
    t.ok("a peek over it", peek())
    t.ok("the words are looked for in the peek once it is in", says("1 of 3"), state().get("findStatus"))
    sv.cmd({"do": "peek", "url": "close"})
    t.ok("put away, they are the page's again", says("1 of 1"), state().get("findStatus"))

    t.ok("a peek to keep", peek() and says("1 of 3"))
    t.ok("its second match", sv.cmd({"do": "find", "text": "orchid", "next": 1}).get("status") == "2 of 3")
    press(31, "o", "cmd")
    t.ok("⌘O keeps it", until(lambda: not shown()))
    time.sleep(0.6)
    t.ok("…at the match it was on", state().get("findStatus") == "2 of 3" and state().get("finding") is True, state().get("findStatus"))
finally:
    t.done(); sv.finish(); server.shutdown()
sys.exit(1 if t.failed else 0)
