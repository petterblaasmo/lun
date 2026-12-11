#!/usr/bin/env python3
"""An agent back on the address of a live tab it left works in that tab
again, in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/agent_take_back.py`.
A world of its own with coding agents on, agents connected through `lun
mcp` as they are. No window is shown.

Checked: the agent gone, its live tab is left under Done; the same agent
back, open_tab with live on that address answers with the tab it left, as
it was (never loaded again), says so, and Done goes with nothing left;
new: true opens another; an agent of another name gets a tab of its own;
and a left tab you are looking at on the stage is not taken from you.
"""

import re
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("agent-take-back")
import agent_control as ac  # noqa: E402  (its Client and helpers; its world name is put back below)

sv.use("agent-take-back")
ac.AGENT_SOCK = f"{sv.SUPPORT}/Agent/agent.sock"
t = sv.T()


class Page(BaseHTTPRequestHandler):
    def do_GET(self):
        # A number of its own each time it loads: the same one, the page
        # was never loaded again.
        body = """<!doctype html><title>born</title><p id=out></p><script>
          document.getElementById('out').textContent = 'born=' + Math.floor(Math.random() * 1e9);</script>"""
        data = body.encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *a):
        pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), Page)
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{srv.server_port}"
FILE = f"{BASE}/file?node=1"


def done():
    return ac.agents().get("done", [])


def pages():
    return ac.agents().get("pages")


def born(a, page):
    read, _ = a.tool("read_page", page=page)
    found = re.search(r"born=(\d+)", str(read))
    return found.group(1) if found else None


def arrive(name, **args):
    """An agent let in, its first call open_tab with live."""
    a = ac.Client(name)
    n = a.send("tools/call", {"name": "open_tab", "arguments": {"live": True, **args}})
    ac.until(lambda: ac.agents().get("state") == "asking")
    ac.agents("allow")
    out, err = ac.said("open_tab", {}, a.answer(n))
    return a, out, err


def leave(a):
    """Gone. After a disconnect, Lun asks no one for ten seconds
    (AgentControl.quiet)."""
    a.close()
    ac.until(lambda: ac.agents().get("connected") is False)
    time.sleep(11)


def main():
    a = None
    try:
        sv.setup(agents=True)
        sv.launch()

        a, first, err = arrive("claude-code", url=FILE)
        t.ok("a live tab of its own", not err and first.get("page") and "note" not in first, first)
        was = born(a, first["page"])
        leave(a)
        a = None
        t.ok("gone, its tab is left under Done", len(done()) == 1 and len(done()[0]["left"]) == 1 and pages() == 1,
             (done(), pages()))
        left = done()[0]["left"][0]

        a, again, err = arrive("claude-code", url=FILE)
        t.ok("back on the address: the tab it left, and it says so",
             not err and "The tab you left" in again.get("note", "") and pages() == 1, (again, pages()))
        t.ok("as it was, never loaded again", was and born(a, again["page"]) == was, (was, born(a, again["page"])))
        t.ok("Done goes with nothing left", done() == [], done())
        listed = [p["id"] for p in ac.agents().get("listed", [])]
        t.ok("under its card again", listed == [left], (listed, left))

        other, err = a.tool("open_tab", url=FILE, live=True, new=True)
        t.ok("new: true opens another", not err and "note" not in other and pages() == 2
             and born(a, other["page"]) != was, (other, pages()))
        leave(a)
        a = None
        t.ok("gone again, both left", len(done()) == 1 and len(done()[0]["left"]) == 2, done())

        a, theirs, err = arrive("codex", url=FILE)
        t.ok("an agent of another name gets a tab of its own", not err and "note" not in theirs and pages() == 3,
             (theirs, pages()))
        a.tool("close_tab", page=theirs["page"])
        leave(a)
        a = None

        mine = next(d for d in done() if len(d["left"]) == 2)["left"]
        ac.agents("look", id=mine[1])
        ac.until(lambda: ac.agents()["stage"]["watching"] == mine[1], within=5)
        a, taken, err = arrive("claude-code", url=FILE)
        listed = [p["id"] for p in ac.agents().get("listed", [])]
        t.ok("the one you are looking at is not taken: the other is",
             not err and "note" in taken and listed == [mine[0]] and ac.agents()["stage"]["watching"] == mine[1],
             (taken, listed, mine, ac.agents().get("stage")))
    finally:
        if a:
            a.close()
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
