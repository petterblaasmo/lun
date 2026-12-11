#!/usr/bin/env python3
"""A page an agent left sleeps as a tab out of sight does, and what a page
holds is weighed, in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/agent_left_sleeps.py`.
A world of its own with coding agents on and tabs sleeping after six
seconds (`sleep.after`), an agent connected through `lun mcp` as one is. No
window is shown.

Checked: a page holding 300 MB weighs that much more than a small one, and
the line for heavy is a twelfth of this Mac, never under a gigabyte; an
agent's live page stays awake past the wait while the agent is here; left
under Done, it sleeps once the wait is over; picked under Done, it wakes
on the stage and stays awake while it is there; left again, it sleeps
again; Done's × closes it asleep.
"""

import re
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("agent-left-sleeps")
import agent_control as ac  # noqa: E402  (its Client and helpers; its world name is put back below)

sv.use("agent-left-sleeps")
ac.AGENT_SOCK = f"{sv.SUPPORT}/Agent/agent.sock"
WAIT = 6
t = sv.T()


class Page(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path.startswith("/heavy"):
            # 300 MB written to, so the process really holds it.
            body = """<!doctype html><title>heavy</title><p id=out>filling</p><script>
              var keep = [];
              for (var i = 0; i < 3; i++) { var a = new Uint8Array(100 << 20); a.fill(1); keep.push(a); }
              document.getElementById('out').textContent = 'filled';</script>"""
        else:
            # A number of its own each time it loads: the same one, the
            # page never went away.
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


def done():
    return ac.agents().get("done", [])


def born(a, page):
    read, _ = a.tool("read_page", page=page)
    found = re.search(r"born=(\d+)", str(read))
    return found.group(1) if found else None


def main():
    a = None
    try:
        sv.setup(agents=True)
        subprocess.run(["defaults", "write", sv.SUITE, "sleep.after", "-float", str(WAIT)])
        sv.launch()

        small = sv.sp("open", url=f"{BASE}/small")["resultID"]
        heavy = sv.sp("open", url=f"{BASE}/heavy")["resultID"]
        ac.until(lambda: sv.ev(heavy, "(document.getElementById('out') || {}).textContent") == "filled", within=WAIT - 2)
        little, much = sv.cmd({"do": "weigh", "id": small}), sv.cmd({"do": "weigh", "id": heavy})
        mb = 1 << 20
        t.ok("a small page is weighed", 5 * mb < little["weight"] < 500 * mb, little)
        t.ok("one holding 300 MB weighs that much more", much["weight"] - little["weight"] > 250 * mb,
             (little["weight"] / mb, much["weight"] / mb))
        memory = int(subprocess.run(["sysctl", "-n", "hw.memsize"], capture_output=True, text=True).stdout)
        t.ok("heavy is a twelfth of this Mac, never under a gigabyte", much["line"] == max(1 << 30, memory // 12),
             (much["line"], memory))
        sv.sp("close", id=heavy)

        a = ac.Client("claude-code")
        call = {"name": "open_tab", "arguments": {"url": f"{BASE}/live", "live": True, "new": True}}
        n = a.send("tools/call", call)
        ac.until(lambda: ac.agents().get("state") == "asking")
        ac.agents("allow")
        live, err = ac.said("open_tab", {}, a.answer(n))
        t.ok("a live page of its own", not err and live.get("page") and not live.get("headless"), live)
        first = born(a, live["page"])
        time.sleep(WAIT * 2 + 2)
        t.ok("awake past the wait while its agent is here", first and born(a, live["page"]) == first,
             (first, born(a, live["page"])))

        a.close()
        a = None
        ac.until(lambda: done() != [])
        d = done()
        t.ok("left under Done, awake at first", len(d) == 1 and len(d[0]["left"]) == 1 and d[0]["asleep"] == [], d)
        page = d[0]["left"][0]
        began = time.time()
        slept = ac.until(lambda: done()[0]["asleep"] == [page], within=WAIT * 4)
        t.ok(f"asleep once the wait is over ({time.time() - began:.0f} s)", slept and time.time() - began >= WAIT - 1,
             (done(), time.time() - began))
        t.ok("still under Done, still a page of its own", done()[0]["left"] == [page] and ac.agents().get("pages") == 1,
             (done(), ac.agents().get("pages")))

        ac.agents("look", id=page)
        t.ok("picked under Done: on the stage, awake",
             ac.until(lambda: ac.agents()["stage"]["watching"] == page and done()[0]["asleep"] == [], within=5),
             (ac.agents().get("stage"), done()))
        time.sleep(WAIT * 2 + 2)
        t.ok("awake while it is on the stage", done()[0]["asleep"] == [] and ac.agents()["stage"]["watching"] == page,
             (ac.agents().get("stage"), done()))

        ac.agents("leave")
        t.ok("left again: asleep again", ac.until(lambda: done()[0]["asleep"] == [page], within=WAIT * 4), done())
        ac.agents("done", press="close")
        t.ok("Done's ×: closed asleep", done() == [] and ac.agents().get("pages") == 0, (done(), ac.agents().get("pages")))
    finally:
        if a:
            a.close()
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
