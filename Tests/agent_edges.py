#!/usr/bin/env python3
"""Edges between the agent features, each in a world of its own: Stop and
disconnect in the middle of a wait, a watch or a pick; a profile deleted
from under another connection; two agents at once; refusals on pages that
aren't http; input too long, too odd or of the wrong kind; corrupt
baselines; closed and private tabs; a page wider than any screen in the
watch window; the window closed while the person has it; and the MCP
helper's own error paths.

    /usr/bin/python3 Tests/agent_edges.py
"""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402
import agent_control as ac  # noqa: E402  (its Client and helpers; its world name is put back below)

sv.use("agent-edges")
ac.AGENT_SOCK = f"{sv.SUPPORT}/Agent/agent.sock"
from agent_control import Client, agents, code, until  # noqa: E402

HELPER = str(Path(sv.APP) / "Contents" / "Helpers" / "lun")
t = sv.T()

PAGE = b"""<!doctype html><html lang=en><title>edges</title><main><h1 id=top>Edges</h1>
<button id=go>Go</button><label>Password <input type=password id=pw></label>
<div id=tall style="height:6000px;background:linear-gradient(#fff,#ccc)">tall</div></main>"""


class Page(BaseHTTPRequestHandler):
    def do_GET(self):
        body, status = (PAGE, 200) if self.path.startswith("/edges") else (b"not here", 404)
        self.send_response(status)
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), Page)
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{srv.server_port}"


class Answerer:
    """Allows each question as it comes."""

    def __init__(self):
        self.stop = False
        threading.Thread(target=self.loop, daemon=True).start()

    def loop(self):
        while not self.stop:
            try:
                # Whichever agent is being asked, the first or a second.
                if agents().get("asking"):
                    agents("allow")
            except Exception:
                pass
            time.sleep(0.3)


def in_thread(call):
    """A tool call that waits, run aside: (thread, box)."""
    box = {}
    thread = threading.Thread(target=lambda: box.update(said=call()), daemon=True)
    thread.start()
    return thread, box


def timed(thread, within):
    started = time.time()
    thread.join(within)
    return not thread.is_alive(), time.time() - started


def connect():
    """A new connection after a Stop: Lun answers the first call in the
    next few seconds with not_now, by design, so wait it out."""
    time.sleep(6)
    c = Client("claude-code")
    said, err = c.tool("list_tabs")
    if err and code(said) == "not_now":
        time.sleep(4)
        c.tool("list_tabs")
    return c


def main():
    clients = []
    answerer = None
    folder = tempfile.mkdtemp(prefix="lun-edges-")
    try:
        sv.setup(agents=True)
        sv.launch()
        answerer = Answerer()
        a = Client("claude-code")
        clients.append(a)

        # ---- refusals on what isn't an http page
        blank, err = a.tool("open_tab", url="about:blank")
        t.ok("about:blank isn't an address an agent opens", err and code(blank) == "refused_address", blank)
        opened, err = a.tool("open_tab", url=f"{BASE}/edges")
        page = opened.get("page", "")
        # The page itself goes to about:blank (WebKit lets no script open a data: page).
        a.tool("evaluate", page=page, js="location.href = 'about:blank'")
        time.sleep(1)
        checked, err = a.tool("check", page=page)
        t.ok("check refuses a page that isn't http", err and code(checked) == "bad_request", checked)
        lit, err = a.tool("lighthouse", page=page, mode="snapshot")
        t.ok("and so does lighthouse", err and code(lit) in ("bad_request", "lighthouse"), lit)
        a.tool("navigate", page=page, url=f"{BASE}/edges")

        # ---- input too long, too odd, or of the wrong kind
        long_ask = "x" * 1000 + "\u0007\u001b"
        shown, err = a.tool("show_tab", page=page, ask=long_ask)
        t.ok("show_tab: a long ask, with control characters, is cut and cleaned", not err and shown.get("shown") is True, shown)
        a.tool("hide_tab", page=page)
        odd, err = a.tool("open_tab", url=f"{BASE}/edges", profile="Jobb – Åse")
        t.ok("a profile name with a dash that isn't one: refused", err and code(odd) == "bad_request", odd)
        fine, err = a.tool("open_tab", url=f"{BASE}/edges", profile="Jobb Åse")
        t.ok("letters of any language are fine", not err and fine.get("profile") == "Jobb Åse", fine)
        many, err = a.tool("screenshots", page=page, widths=[320, 400, 500, 600, 700, 800, 900])
        t.ok("screenshots: seven widths are too many", err and code(many) == "bad_request", many)
        narrow, err = a.tool("screenshots", page=page, widths=[100], color_schemes=["light"], inline=False)
        shots = narrow.get("shots", []) if isinstance(narrow, dict) else json.loads(narrow[-1]["text"]).get("shots", [])
        t.ok("a width under 320 is laid out at 320", not err and shots and int(shots[0]["pixels"].split("x")[0]) in (320, 640), narrow)
        # A number past what an integer holds stopped the helper, and with it
        # every tool; "nan" is read as no number.
        for width in (1e20, -1e20, 1.7e308):
            huge, err = a.tool("screenshots", page=page, widths=[width], color_schemes=["light"], inline=False)
            laid = 320 if width < 0 else 3840
            t.ok(f"a width of {width} is laid out at {laid}", not err and huge["shots"][0]["width"] == laid, huge)
        nan, err = a.tool("screenshots", page=page, widths=["nan"], color_schemes=["light"], inline=False)
        t.ok("a width of nan is refused", err and code(nan) is not None, nan)
        for dy in (1e20, -1e20, 1e21, 1.7e308):
            scrolled, err = a.tool("scroll", page=page, dy=dy)
            t.ok(f"scrolling by {dy} leaves Lun open", not err, scrolled)
        went, err = a.tool("navigate", page=page, url=f"{BASE}/edges", timeout=1e20)
        t.ok("navigate with a timeout of 1e20 is answered", not err, went)
        for timeout in (-1e20, 1e20, "nan"):
            found, err = a.tool("wait_for", page=page, text="Edges", timeout=timeout)
            t.ok(f"wait_for with a timeout of {timeout} is answered", not err or code(found) in ("timeout", "no_answer"), found)
        strings, err = a.tool("open_tab", url=f"{BASE}/edges", width="wide")
        t.ok("a width that isn't a number is the default", not err and a.tool("evaluate", page=strings.get("page", ""),
             js="innerWidth")[0].get("value") == 1280, strings)
        corrupt = os.path.join(folder, "corrupt.png")
        open(corrupt, "wb").write(b"not a picture at all")
        bad, err = a.tool("compare_screenshot", page=page, file=corrupt)
        t.ok("compare_screenshot: a baseline that isn't a picture", err and code(bad) == "bad_picture", bad)
        a.tool("read_page", page=page)
        stale_read = a.tool("read_page", page=page)[0].get("nodes", [])
        for _ in range(5):
            a.tool("read_page", page=page, text=False)
        dragged, err = a.tool("drag", element=f"{page}.s1.e0", dx=10, dy=0)
        t.ok("drag with a handle from long ago", err and code(dragged) == "stale_element", dragged)
        stale_read = a.tool("read_page", page=page)[0].get("nodes", [])

        # ---- a secret typed with real keys is never in the exported test
        pw = next((n["element"] for n in stale_read if n.get("redacted")), "")
        a.tool("type", element=pw, text="hunter2", keys=True)
        exported, err = a.tool("export_test", page=page)
        t.ok("export_test: a password typed with keys isn't kept", not err and "hunter2" not in exported.get("code", "")
             and "LUN_SECRET_1" in exported.get("code", ""), exported.get("code", "")[-600:])

        # ---- a long page as a PDF
        made, err = a.tool("pdf", page=page, file=os.path.join(folder, "long.pdf"))
        t.ok("pdf of a page 6000 px tall", not err and made.get("bytes", 0) > 1000, made)

        # ---- a page wider than any screen, watched and put back
        wide, err = a.tool("open_tab", url=f"{BASE}/edges", width=3000, height=900)
        wide_page = wide.get("page", "")
        a.tool("show_tab", page=wide_page)
        agents("look", page=wide_page)
        agents("leave")
        a.tool("hide_tab", page=wide_page)
        t.ok("watched smaller than the screen, then back at 3000 wide",
             a.tool("evaluate", page=wide_page, js="innerWidth")[0].get("value") == 3000)

        # ---- back to your tab while the person has it: still theirs
        thread, box = in_thread(lambda: a.tool("show_tab", page=wide_page, take_over=True, wait=20))
        until(lambda: agents().get("watch", {}).get("offered") is True, 10)
        agents("watch", do2="take")
        until(lambda: agents().get("watch", {}).get("held") is True, 10)
        agents("look", page=wide_page)
        agents("watch", do2="close")
        time.sleep(0.5)
        t.ok("back to your tab while the person has it: still theirs, the agent waiting",
             agents().get("watch", {}).get("held") is True and thread.is_alive(), agents().get("watch"))
        agents("watch", do2="back")
        done, took = timed(thread, 10)
        said = box.get("said", ({}, True))
        t.ok("handed back: the wait ends", done and said[0].get("handedBack") is True, said)
        t.ok("and the agent has the tab again", a.tool("read_page", page=wide_page)[1] is False)

        # ---- close_tab while its window is shown
        a.tool("show_tab", page=wide_page)
        a.tool("close_tab", page=wide_page)
        t.ok("close_tab takes its watch with it", until(lambda: agents().get("watch", {}).get("shown") is False, 5),
             agents().get("watch"))
        gone, err = a.tool("show_tab", page=wide_page)
        t.ok("and that page is gone", err and code(gone) == "stale_page", gone)

        # ---- two agents at once
        b = Client("codex")
        clients.append(b)
        live_a, err = a.tool("open_tab", url=f"{BASE}/edges", live=True)
        live_b, err = b.tool("open_tab", url=f"{BASE}/edges", live=True)
        t.ok("a second agent may open a tab signed in as you while one has", not err and live_b.get("page"), live_b)
        theirs, err = b.tool("open_tab", url=f"{BASE}/edges", profile="Jobb Åse")
        t.ok("and works headless beside it, in a profile too", not err and theirs.get("profile") == "Jobb Åse", theirs)
        yours = sv.cmd({"do": "open", "url": f"{BASE}/edges"})
        time.sleep(1.5)
        box_ = json.loads(sv.cmd({"do": "eval", "id": yours["id"], "js":
                                  "JSON.stringify(Object.values(document.querySelector('#top').getBoundingClientRect().toJSON()))"}).get("value"))
        menu = sv.cmd({"do": "linkmenu", "id": yours["id"], "x": box_[0] + 10, "y": box_[1] + box_[3] / 2, "pick": "none"}).get("menu", [])
        t.ok("two agents: Send and Pick are submenus naming both", any(m.startswith("Send to Agent ›") and "Claude Code" in m
             and "Codex" in m for m in menu) and any(m.startswith("Pick for Agent ›") for m in menu), menu)

        # ---- a profile deleted from under another connection
        agents("deleteProfile", name="Jobb Åse")
        until(lambda: "Jobb Åse" not in agents().get("profiles", []), 10)
        after, err = b.tool("read_page", page=theirs.get("page", ""))
        t.ok("deleted from under the other agent: its page is gone", err and code(after) == "stale_page", after)
        b.tool("disconnect")
        b.close()
        clients.remove(b)

        # ---- Stop in the middle of things
        thread, box = in_thread(lambda: a.tool("get_selection", wait=60))
        time.sleep(1)
        agents("stop")
        done, took = timed(thread, 10)
        said = box.get("said", ({}, False))
        t.ok("Stop ends a get_selection wait at once", done and took < 6 and code(said[0]) == "stopped", (took, said))
        a.close()
        clients.remove(a)

        a = connect()
        clients.append(a)
        watched, err = a.tool("open_tab", url=f"{BASE}/edges")
        thread, box = in_thread(lambda: a.tool("show_tab", page=watched.get("page", ""), take_over=True, wait=60))
        until(lambda: agents().get("watch", {}).get("offered") is True, 10)
        agents("stop")
        done, took = timed(thread, 10)
        t.ok("Stop ends a show_tab wait, and its window goes", done and took < 6
             and agents().get("watch", {}).get("shown") is False, (took, box.get("said"), agents().get("watch")))
        a.close()
        clients.remove(a)

        a = connect()
        clients.append(a)
        sv.cmd({"do": "select", "id": yours["id"]})
        thread, box = in_thread(lambda: a.tool("get_selection", pick=True, wait=60))
        state = lambda: sv.cmd({"do": "eval", "id": yours["id"], "world": "search", "js": "window.__lunPickerState || ''"}).get("value")
        until(lambda: state() == "picking", 10)
        a.tool  # the call is waiting in its thread
        agents("stop")
        done, took = timed(thread, 10)
        t.ok("Stop ends a pick, and the picker leaves your page", done and took < 6
             and until(lambda: state() != "picking", 5), (took, state(), box.get("said")))
        a.close()
        clients.remove(a)

        # ---- a pick where the front tab is private
        a = connect()
        clients.append(a)
        shy_tab = sv.cmd({"do": "open", "url": f"{BASE}/edges", "private": True})
        time.sleep(1)
        sv.cmd({"do": "select", "id": shy_tab["id"]})
        shy, err = a.tool("get_selection", pick=True, wait=2)
        t.ok("no picking in a private tab in front", err and code(shy) in ("private", "no_tab"), shy)

        # ---- agents turned off with a window shown
        headless, err = a.tool("open_tab", url=f"{BASE}/edges")
        a.tool("show_tab", page=headless.get("page", ""))
        agents("off")
        t.ok("agents off: the watch window goes with everything else",
             until(lambda: agents().get("watch", {}).get("shown") is False and agents().get("connected") is False, 10),
             agents())
        a.close()
        clients.remove(a)
    finally:
        if answerer:
            answerer.stop = True
        for c in clients:
            try:
                c.close()
            except Exception:
                pass
        shutil.rmtree(folder, ignore_errors=True)
        sv.finish()

    # ---- the helper's own error paths, no Lun needed
    p = subprocess.Popen([HELPER, "mcp", "--world", sv.W], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                         stderr=subprocess.DEVNULL, text=True, start_new_session=True)
    def send(line):
        p.stdin.write(line + "\n")
        p.stdin.flush()
        return json.loads(p.stdout.readline())
    t.ok("mcp: a line that isn't JSON: -32700", send("{not json").get("error", {}).get("code") == -32700)
    send(json.dumps({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-11-25",
                     "capabilities": {}, "clientInfo": {"name": "edge"}}}))
    t.ok("an unknown method: -32601", send(json.dumps({"jsonrpc": "2.0", "id": 2, "method": "nope"})).get("error", {}).get("code") == -32601)
    unknown = send(json.dumps({"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "no_such_tool", "arguments": {}}}))
    t.ok("an unknown tool: an error result, not a crash", unknown.get("result", {}).get("isError") is True
         and "no_tool" in unknown["result"]["content"][0]["text"], unknown)
    p.stdin.close()
    p.wait(5)
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
