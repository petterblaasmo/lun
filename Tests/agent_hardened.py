#!/usr/bin/env python3
"""An agent's headless pages on the web run hardened (AgentHardening), in a
hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/agent_hardened.py`.
From macOS 26.5. The web is this script's own server, asked for as
`web.example` through a proxy only this script runs (as proxy_live.py does):
a host that is no site on this Mac.

The sign, and no timing: WebKit has a program of its own for hardened pages,
com.apple.WebKit.WebContent.EnhancedSecurity, which macOS doesn't let make
code as it runs. The bench says which process a page is in, and `ps` which
program that is.

Checked: a page opened on the web is hardened and says so; one on this Mac,
a live tab and a window a live tab opened are not. A tab that goes from the
web to this Mac and back changes with it, by an address, a redirect, and
back. On a hardened page the console and the network are recorded from the
first request, and evaluate, WebAssembly, storage, mocks, coverage, check and
a picture work. performance_trace and lighthouse load the page without it and
say so, with a real trace; the history is as it was; the page isn't loaded
again by a jump within it; it is hardened from the next address. Measured as
it is, the answer says it ran hardened. A window keeps its opener's mode, and
with it its opener. A hardened page closed while it spins is ended (Stuck).

`/usr/bin/python3 Tests/agent_hardened.py tools` runs all of
agent_devtools.py on hardened pages instead: the same checks, its pages asked
for on the web.
"""

import json
import os
import socket
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import unquote

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

TOOLS = "tools" in sys.argv[1:]
import agent_devtools as tools  # noqa: E402  (its world is put back below)
from agent_control import Client, agents, code, until  # noqa: E402
from agent_control import said as told  # noqa: E402

sv.use("agent-hardened" + ("-tools" if TOOLS else ""))
import agent_control as ac  # noqa: E402

AGENT_SOCK = ac.AGENT_SOCK = tools.AGENT_SOCK = f"{sv.SUPPORT}/Agent/agent.sock"
t = sv.T()
HARD = "com.apple.WebKit.WebContent.EnhancedSecurity"

WORK = """<!doctype html><html lang=en><title>work</title><link rel=stylesheet href="/style.css">
<main><h1 class=used>Work</h1><p id=out>working</p></main><script src="/app.js"></script><script>
  console.log('the first words');
  localStorage.setItem('kept', 'local value'); document.cookie = 'fromPage=1; path=/';
  fetch('/api/data').then(function (r) { return r.json(); }).then(function (j) { document.getElementById('out').textContent = 'done ' + j.items; });
</script></html>"""

# A small sign-in window that answers the page that opened it.
OPENS = """<!doctype html><html lang=en><title>opens</title><p id=heard>nothing yet</p>
<button onclick="window.open('%(to)s/answer', 'signin', 'width=500,height=600')">Sign in</button>
<a href="%(to)s/plain" target="_blank" rel="noopener">Elsewhere</a>
<script>addEventListener('message', function (e) { document.getElementById('heard').textContent = 'heard ' + e.data; });</script></html>"""
ANSWER = "<!doctype html><title>answer</title><p>answer</p><script>if (window.opener) window.opener.postMessage('a token', '*');</script>"

# Spins for good soon after it loads, as in stuck_process.py.
SPIN = "<!doctype html><title>spin</title><script>setTimeout(function(){for(;;){}},1500)</script>"

WASM = """(async () => {
  const bytes = new Uint8Array([0,97,115,109,1,0,0,0,1,7,1,96,2,127,127,1,127,3,2,1,0,7,7,1,3,97,100,100,0,0,10,9,1,7,0,32,0,32,1,106,11]);
  return (await WebAssembly.instantiate(bytes)).instance.exports.add(2, 40);
})()"""


class Page(BaseHTTPRequestHandler):
    def do_GET(self):
        path, _, asked = self.path.partition("?")
        status, kind, extra = 200, "text/html; charset=utf-8", []
        if path == "/work":
            body = WORK
        elif path == "/app.js":
            body, kind = tools.APP, "text/javascript"
        elif path == "/style.css":
            body, kind = tools.STYLE, "text/css"
        elif path == "/api/data":
            body, kind = '{"items":[1,2,3]}', "application/json"
        elif path == "/to":
            body, status, extra = "", 302, [("Location", unquote(asked))]
        elif path == "/opens":
            body = OPENS % {"to": unquote(asked)}
        elif path == "/answer":
            body = ANSWER
        elif path == "/plain":
            body = "<!doctype html><title>plain</title><p>plain</p>"
        elif path == "/spin":
            body = SPIN
        else:
            body, status = "not here", 404
        data = body.encode()
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        for name, value in extra:
            self.send_header(name, value)
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *a):
        pass


class Proxy(BaseHTTPRequestHandler):
    """Every .example host is this script's server; nothing else is there.
    WebKit asks a proxy for http pages with CONNECT, as for https."""
    protocol_version = "HTTP/1.1"

    def do_CONNECT(self):
        host, _, port = self.path.rpartition(":")
        if not host.endswith(".example"):
            self.send_error(502)
            return
        try:
            up = socket.create_connection(("127.0.0.1", int(port)), timeout=5)
        except OSError:
            self.send_error(502)
            return
        up.settimeout(None)
        self.send_response(200, "Connection established")
        self.end_headers()
        self.wfile.flush()
        down = self.connection
        upward = threading.Thread(target=self.pipe, args=(down, up), daemon=True)
        upward.start()
        self.pipe(up, down)
        upward.join(timeout=2)
        up.close()
        self.close_connection = True

    @staticmethod
    def pipe(a, b):
        try:
            while data := a.recv(65536):
                b.sendall(data)
        except OSError:
            pass
        finally:
            try:
                b.shutdown(socket.SHUT_WR)
            except OSError:
                pass

    def log_message(self, *a):
        pass


def serve(handler):
    server = ThreadingHTTPServer(("127.0.0.1", 0), handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server.server_port


PROXY = serve(Proxy)


def through_the_proxy():
    """As Settings › Privacy › Proxy would write it, before Lun reads it."""
    value = json.dumps({"mode": "http", "host": "127.0.0.1", "port": str(PROXY), "username": ""}).encode()
    subprocess.run(["defaults", "write", sv.SUITE, "network.proxy", "-data", value.hex()], check=True)


def program(pid):
    out = subprocess.run(["ps", "-p", str(pid), "-o", "comm="], capture_output=True, text=True).stdout.strip()
    return out.rsplit("/", 1)[-1]


def process(address):
    """The program an agent's page runs in, by its address: as Lun says and
    as `ps` does. A Lun that doesn't say (before this) has none."""
    for page in agents().get("processes", []):
        if page["url"].startswith(address):
            real = program(page["process"])
            return real if real == page["program"] else f"said {page['program']}, is {real}"
    return ""


def tab(client, handle):
    return next((x for x in client.tool("list_tabs")[0].get("tabs", []) if x.get("page") == handle), {})


def element(client, handle, role, name):
    nodes = client.tool("read_page", page=handle)[0].get("nodes", [])
    return next((n["element"] for n in nodes if n["role"] == role and n["name"] == name), "")


def heard(client, handle):
    client.tool("wait_for", page=handle, text="heard", timeout=5)
    return client.tool("evaluate", page=handle, js="document.getElementById('heard').textContent")[0].get("value")


def main():
    port = serve(Page)
    web, here = f"http://web.example:{port}", f"http://127.0.0.1:{port}"
    clients = []
    try:
        sv.setup(agents=True)
        through_the_proxy()
        sv.launch()
        t.ok("the socket is there", until(lambda: os.path.exists(AGENT_SOCK), 30))
        a = Client("claude-code")
        clients.append(a)
        n = a.send("tools/call", {"name": "open_tab", "arguments": {"url": f"{web}/work?1"}})
        t.ok("asked", until(lambda: agents().get("state") == "asking", 20), agents())
        agents("allow")
        opened, err = told("open_tab", {}, a.answer(n))
        page = opened.get("page", "p1")
        t.ok("a page on the web, headless", not err and opened.get("headless") is True and opened.get("url", "").startswith(web), opened)

        # ---- hardened, or not
        t.ok("open_tab says it is hardened", opened.get("hardened") is True, opened)
        t.ok("and it runs in WebKit's hardened program", process(web) == HARD, agents().get("processes"))
        local, err = a.tool("open_tab", url=f"{here}/work")
        local_page = local.get("page", "")
        t.ok("a page on this Mac isn't", not err and "hardened" not in local and process(here) == "com.apple.WebKit.WebContent",
             (local, agents().get("processes")))
        live, err = a.tool("open_tab", url=f"{web}/opens?{web}", live=True)
        live_page = live.get("page", "")
        t.ok("nor a live tab", not err and "hardened" not in live and process(f"{web}/opens") == "com.apple.WebKit.WebContent",
             (live, agents().get("processes")))
        a.tool("click", element=element(a, live_page, "button", "Sign in"))
        until(lambda: process(f"{web}/answer") != "", 5)
        t.ok("nor a window it opened", process(f"{web}/answer") == "com.apple.WebKit.WebContent", agents().get("processes"))
        window = next((x for x in a.tool("list_tabs")[0].get("tabs", []) if x["url"].startswith(f"{web}/answer")), {})
        refused, err = a.tool("evaluate", page=window.get("page", ""), js="document.cookie")
        t.ok("which is signed in as you, too: no script of the agent's", err and code(refused) == "not_headless", (window, refused))
        for each in (window.get("page", ""), live_page):
            a.tool("close_tab", page=each)

        # ---- everything still works on a hardened page
        a.tool("wait_for", page=page, text="done", timeout=10)
        logged, err = a.tool("console_messages", page=page)
        t.ok("its console from the first words", not err and "the first words" in [m["text"] for m in logged["messages"]], logged)
        listed, err = a.tool("network_requests", page=page)
        requests = listed.get("requests", [])
        t.ok("its requests from the document on", not err and requests and requests[0].get("type") == "Document"
             and requests[0].get("status") == 200 and any(r["url"].endswith("/api/data") and r.get("status") == 200 for r in requests), listed)
        body, err = a.tool("network_request", page=page, request=next((r["id"] for r in requests if r["url"].endswith("/api/data")), ""))
        t.ok("and a body", not err and json.loads(body.get("body", "null")) == {"items": [1, 2, 3]}, body)
        got, err = a.tool("evaluate", page=page, js="document.title + ' ' + [1, 2].map((x) => x * 2)")
        t.ok("evaluate", not err and got.get("value") == "work 2,4", got)
        got, err = a.tool("evaluate", page=page, js=WASM)
        t.ok("WebAssembly", not err and got.get("value") == 42, got)
        kept, err = a.tool("storage", page=page)
        t.ok("storage", not err and kept.get("local") == {"kept": "local value"}
             and "fromPage" in [c["name"] for c in kept.get("cookies", [])], kept)
        covered, err = a.tool("coverage", page=page)
        files = {f["url"].rsplit("/", 1)[-1]: f for f in covered.get("files", [])}
        t.ok("coverage", not err and 0 < files.get("app.js", {}).get("unused", 0) < files.get("app.js", {}).get("total", 0)
             and files.get("style.css", {}).get("unused", 0) > 0, covered)
        found, err = a.tool("check", page=page)
        t.ok("check", not err and found.get("ok") is True and found.get("reloaded") is True, found)
        shot, err = a.tool("screenshot", page=page)
        t.ok("a picture", not err and isinstance(shot, list) and any(c.get("type") == "image" for c in shot), str(shot)[:300])
        a.tool("mock_request", page=page, url="/api/data", json={"items": ["mocked"]})

        # ---- to this Mac and back
        moved, err = a.tool("navigate", page=page, url=f"{here}/work?2")
        t.ok("gone to a page on this Mac, no longer", not err and "hardened" not in moved
             and process(f"{here}/work?2") == "com.apple.WebKit.WebContent", (moved, agents().get("processes")))
        early, err = a.tool("wait_for", page=page, text="done mocked", timeout=5)
        t.ok("its mock came along, for what it asks for as it loads", not err, early)
        moved, err = a.tool("navigate", page=page, url=f"{web}/work?3")
        t.ok("and back on the web, hardened", not err and moved.get("hardened") is True and process(f"{web}/work?3") == HARD,
             (moved, agents().get("processes")))
        early, err = a.tool("wait_for", page=page, text="done mocked", timeout=5)
        t.ok("with its mock", not err, early)
        a.tool("clear_mocks", page=page)
        logged, err = a.tool("console_messages", page=page, max=2)
        t.ok("and its first words", "the first words" in [m["text"] for m in logged.get("messages", [])], logged)
        moved, err = a.tool("navigate", page=page, url=f"{web}/to?{here}/work?4")
        t.ok("by a redirect, too: from the web to this Mac", not err and moved.get("url", "").startswith(f"{here}/work?4")
             and "hardened" not in moved and process(f"{here}/work?4") == "com.apple.WebKit.WebContent", (moved, agents().get("processes")))
        moved, err = a.tool("navigate", page=page, url=f"{here}/to?{web}/work?5")
        t.ok("and from this Mac to the web", not err and moved.get("url", "").startswith(f"{web}/work?5")
             and moved.get("hardened") is True and process(f"{web}/work?5") == HARD, (moved, agents().get("processes")))
        moved, err = a.tool("back", page=page)
        t.ok("back to this Mac", not err and moved.get("url", "").startswith(f"{here}/work?4") and "hardened" not in moved, moved)
        moved, err = a.tool("back", page=page)
        t.ok("back to the web, hardened", not err and moved.get("url", "").startswith(f"{web}/work?3") and moved.get("hardened") is True
             and process(f"{web}/work?3") == HARD, (moved, agents().get("processes")))

        # ---- measured as a person's tab would run it
        a.tool("navigate", page=page, url=f"{web}/work?6")
        before = a.tool("evaluate", page=page, js="history.length")[0].get("value")
        traced, err = a.tool("performance_trace", page=page)
        t.ok("performance_trace, not hardened, and it says so", not err and traced.get("hardened") is False and "note" not in traced
             and process(f"{web}/work?6") == "com.apple.WebKit.WebContent", (traced, agents().get("processes")))
        t.ok("a real trace, with the function that took the time", traced.get("reloaded") is True
             and any(x["ms"] >= 140 for x in traced.get("longTasks", []))
             and any(f["name"] == "busyWork" and f["percent"] >= 50 for f in traced.get("functions", [])), traced)
        t.ok("and the load's timing", (traced.get("load") or {}).get("load") is not None, traced.get("load"))
        t.ok("list_tabs doesn't call it hardened", "hardened" not in tab(a, page), tab(a, page))
        after = a.tool("evaluate", page=page, js="(() => { window.marked = 'here'; location.hash = 'further'; return history.length; })()")[0].get("value")
        t.ok("nothing added to its history", before is not None and after == before + 1, (before, after))
        time.sleep(0.5)
        got, err = a.tool("evaluate", page=page, js="window.marked + location.hash")
        t.ok("a jump within the page doesn't load it again", got.get("value") == "here#further", got)
        covered, err = a.tool("coverage", page=page)
        t.ok("coverage after it", not err and any(f["url"].endswith("/app.js") and f.get("unused", 0) > 0 for f in covered.get("files", [])), covered)
        again, err = a.tool("performance_trace", page=page)
        t.ok("a second trace", not err and again.get("hardened") is False and any(f["name"] == "busyWork" for f in again.get("functions", [])), again)
        moved, err = a.tool("navigate", page=page, url=f"{web}/work?7")
        t.ok("hardened again from the next address", not err and moved.get("hardened") is True and process(f"{web}/work?7") == HARD,
             (moved, agents().get("processes")))
        logged, err = a.tool("console_messages", page=page, max=2)
        t.ok("recorded from its first words", "the first words" in [m["text"] for m in logged.get("messages", [])], logged)
        as_is, err = a.tool("performance_trace", page=page, reload=False, seconds=1)
        t.ok("traced as it is, it ran hardened, and the answer says what that means", not err and as_is.get("hardened") is True
             and "compiler" in as_is.get("note", ""), as_is)
        audit, err = a.tool("lighthouse", page=page, mode="snapshot")
        t.ok("Lighthouse's snapshot too", not err and audit.get("hardened") is True and "compiler" in audit.get("note", ""), audit)
        whole, err = a.tool("lighthouse", page=page)
        t.ok("a whole Lighthouse run, not hardened", not err and whole.get("hardened") is False and "note" not in whole
             and isinstance(whole.get("scores", {}).get("performance"), int)
             and "first-contentful-paint" in whole.get("metrics", {}), whole)
        t.ok("and it answered 200", "http-status-code" not in [f["id"] for f in whole.get("failing", [])], whole.get("failing"))
        for report in (audit.get("reportFile", ""), whole.get("reportFile", "")):
            if report and os.path.exists(report):
                os.remove(report)
        moved, err = a.tool("navigate", page=page, url=f"{web}/work?8")
        t.ok("and hardened again after it", not err and moved.get("hardened") is True, moved)
        traced, err = a.tool("performance_trace", page=local_page)
        t.ok("a page on this Mac traced as ever", not err and traced.get("hardened") is False
             and any(f["name"] == "busyWork" for f in traced.get("functions", [])), traced)

        # ---- closed while it spins; looked at again at the end
        spins, err = a.tool("open_tab", url=f"{web}/spin")
        stuck = next((x["process"] for x in agents().get("processes", []) if x["url"].startswith(f"{web}/spin")), 0)
        time.sleep(3)
        a.tool("close_tab", page=spins.get("page", ""))
        closed = time.time()
        time.sleep(2)
        t.ok("a page closed while it spins leaves its process", program(stuck) == HARD, (spins, stuck, program(stuck)))

        # ---- windows a page opens
        for name, home, to, hard in (("from the web to this Mac", web, here, True), ("from this Mac to the web", here, web, False)):
            opens, err = a.tool("open_tab", url=f"{home}/opens?{to}")
            handle = opens.get("page", "")
            a.tool("click", element=element(a, handle, "button", "Sign in"))
            t.ok(f"a sign-in window {name} answers the page that opened it", heard(a, handle) == "heard a token", tab(a, handle))
            window = next((x for x in a.tool("list_tabs")[0].get("tabs", []) if x["url"].startswith(f"{to}/answer")), {})
            t.ok("in its opener's mode, and it says which", window and (window.get("hardened") is True) == hard
                 and (process(f"{to}/answer") == HARD) == hard, (window, agents().get("processes")))
            a.tool("close_tab", page=window.get("page", ""))
            a.tool("click", element=element(a, handle, "link", "Elsewhere"))
            until(lambda: process(f"{to}/plain") != "", 5)
            time.sleep(0.5)
            t.ok("and a link that leaves no opener goes by its own address", (process(f"{to}/plain") == HARD) == (to == web), agents().get("processes"))
            for x in a.tool("list_tabs")[0].get("tabs", []):
                if x["url"].startswith(f"{to}/plain") or x.get("page") == handle:
                    a.tool("close_tab", page=x["page"])
        until(lambda: program(stuck) != HARD, max(1, closed + 20 - time.time()))
        t.ok("and that is ended", stuck and program(stuck) != HARD, (stuck, program(stuck)))
        a.tool("disconnect")
    finally:
        for c in clients:
            c.close()
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


def all_the_tools():
    """agent_devtools.py, its server asked for as a host on the web. Its
    other site is its own with localhost for 127.0.0.1: here two hosts."""
    tools.BASE = f"http://127.0.0.1.example:{tools.srv.server_port}"
    launch, finish, tool = sv.launch, sv.finish, Client.tool
    opened = []

    def proxied(**more):
        through_the_proxy()
        launch(**more)

    def noted(self, which, /, **args):
        out, err = tool(self, which, **args)
        if which == "open_tab" and not err and not args.get("live"):
            opened.append((out.get("url"), out.get("hardened")))
        return out, err

    def finished():
        tools.t.ok("and every page it opened was hardened", opened and all(hard is True for _, hard in opened), opened)
        finish()

    sv.launch, sv.finish, Client.tool = proxied, finished, noted
    tools.main()


if __name__ == "__main__":
    all_the_tools() if TOOLS else main()
