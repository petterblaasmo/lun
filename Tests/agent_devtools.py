#!/usr/bin/env python3
"""An agent's developer tools on its headless pages (AgentInspector), in a
hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/agent_devtools.py`.
A world of its own with "Let coding agents use Lun" on; the agent is the
app's own helper (Contents/Helpers/lun mcp), spoken to over stdio as Claude
Code would, and the window's question is answered through the bench.

Checked: a headless page's console from its first request, with format
strings filled in, values written as a console prints them, uncaught errors
with their stack, failed loads and navigations; levels, words and `since`.
Its requests from the document on: status, type, failures, what was posted,
headers and bodies, a long body saved to a file. Its storage: cookies,
local and session storage and IndexedDB, cleared and a cookie set. Mocks
answering fetches (JSON, a pattern, a failure, a delay, a number of uses),
marked in the list and cleared; latency and offline; a colour scheme,
reduced motion, print media, a size and a user agent, and devices by name
(open_tab, emulate, screenshots, list_tabs). Mocks and preferences
kept through a navigation to another site, which WebKit gives a process of
its own. A performance trace with a long task and the function that took
it, and the load's timing; coverage of a script and a stylesheet, used and
unused; Lighthouse on a page missing alt text, a button's name and its
language, as a snapshot, and a whole navigation run with its report saved.
None of it for a live tab.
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
from agent_control import Client, agents, code, until  # noqa: E402
from agent_control import said as told  # noqa: E402

sv.use("agent-devtools")
t = sv.T()
AGENT_SOCK = f"{sv.SUPPORT}/Agent/agent.sock"
BIG = "0123456789" * 5000

LOGS = """<!doctype html><title>logs</title><p id=out>working</p><script>
  console.log('hello %s, %d times', 'agent', 3);
  console.warn({a: 1, b: 'two'});
  console.info([1, 2, 3]);
  console.error('bad thing');
  setTimeout(function () { null.boom(); }, 0);
  fetch('/api/data').then(function (r) { return r.json(); }).then(function (j) {
    return fetch('/missing');
  }).then(function () {
    return fetch('/api/post', {method: 'POST', body: 'name=agent&n=1'});
  }).then(function () { document.getElementById('out').textContent = 'done'; });
</script><img src="/dot.png">"""

STORE = """<!doctype html><title>store</title><p id=out>working</p><script>
  localStorage.setItem('kept', 'local value');
  sessionStorage.setItem('passing', 'session value');
  document.cookie = 'fromPage=1; path=/';
  var open = indexedDB.open('agent-db', 1);
  open.onupgradeneeded = function () { open.result.createObjectStore('things'); };
  open.onsuccess = function () { document.getElementById('out').textContent = 'done'; };
</script>"""

HEAVY = """<!doctype html><html lang=en><title>heavy</title><link rel=stylesheet href="/style.css">
<h1 class=used>Heavy</h1><script src="/app.js"></script>"""

APP = """function busyWork() { const end = performance.now() + 150; let n = 0; while (performance.now() < end) n++; return n; }
function neverCalled() { const list = []; for (let i = 0; i < 10; i++) list.push(i * 2); return list.join(','); }
function alsoNever() { return [1, 2, 3].map(function (x) { return x * x; }).reduce(function (a, b) { return a + b; }); }
busyWork();
"""

STYLE = """.used { color: #222; } .unused-one { color: red; padding: 4px; } .unused-two { margin: 10px; border: 1px solid; }
h1:hover { color: blue; }"""

POOR = """<!doctype html><title>poor</title><img src="/dot.png"><button></button><p>Words</p>"""

BROKEN = """<!doctype html><html lang=en><title>broken</title><main><h1>Broken</h1>
<img src="/missing.png" alt="gone"><div id=wide style="width:3000px;height:10px"></div>
<script>fetch('/api/missing'); console.error('boom from the page');</script></main>"""

TIDY = """<!doctype html><html lang=en><title>tidy</title><main><h1>Tidy</h1><img src="/dot.png" alt="A dot"></main>"""

THEMED = """<!doctype html><html lang=en><title>themed</title><style>
body { background: #fff; color: #000; margin: 0 } main { padding: 24px }
@media (prefers-color-scheme: dark) { body { background: #111; color: #eee } }
@media (max-width: 600px) { h1 { font-size: 14px } }
</style><main><h1>Themed</h1><p>Light and dark.</p></main>"""

FLOW = """<!doctype html><html lang=en><title>flow</title><main>
<label>Item <input id=item></label> <label>Password <input type=password id=pw></label>
<select id=size aria-label="Size"><option value=s>Small</option><option value=l>Large</option></select>
<button id=add>Add</button> <button data-testid="clear">Clear all</button>
<ul id=list></ul><p id=said></p>
<script>
add.onclick = () => {
  const li = document.createElement('li'); li.textContent = item.value + ' (' + size.value + ')'; list.append(li);
  fetch('/api/items', {method: 'POST', body: item.value}).then(r => r.json()).then(j => said.textContent = 'saved ' + j.saved);
};
document.querySelector('[data-testid=clear]').onclick = () => {
  if (confirm('Clear the list?')) { list.replaceChildren(); said.textContent = 'cleared'; }
};
</script></main>"""

DRAGS = """<!doctype html><html lang=en><title>drags</title><main>
<div id=track style="position:relative;width:400px;height:20px;background:#ddd;margin:40px">
<div id=knob role=slider aria-label="Volume" tabindex=0 style="position:absolute;left:0;top:0;width:20px;height:20px;background:#333"></div></div>
<p id=level>0</p>
<ul><li id=apples tabindex=0 draggable=true>Apples</li><li id=pears tabindex=0 draggable=true>Pears</li></ul>
<div id=bin role=region aria-label="Bin" tabindex=0 style="width:200px;height:80px;border:1px solid">Bin</div><p id=binned></p>
<script>
let held = false;
const knob = document.getElementById('knob'), track = document.getElementById('track');
knob.addEventListener('mousedown', (e) => { held = true; e.preventDefault(); });
addEventListener('mousemove', (e) => {
  if (!held) return;
  const r = track.getBoundingClientRect(), x = Math.max(0, Math.min(380, e.clientX - r.left - 10));
  knob.style.left = x + 'px'; document.getElementById('level').textContent = String(Math.round(x / 380 * 100));
});
addEventListener('mouseup', () => { held = false; });
for (const li of document.querySelectorAll('li')) li.addEventListener('dragstart', (e) => e.dataTransfer.setData('text/plain', li.id));
const bin = document.getElementById('bin');
bin.addEventListener('dragover', (e) => e.preventDefault());
bin.addEventListener('drop', (e) => { e.preventDefault(); document.getElementById('binned').textContent = e.dataTransfer.getData('text/plain'); });
</script></main>"""

CLIPPED = """<!doctype html><html lang=en><title>clipped</title><style>body { overflow-x: hidden }</style>
<main><h1>Clipped</h1><div id=wide style="width:3000px;height:10px"></div></main>"""

DOT = bytes.fromhex("89504e470d0a1a0a0000000d4948445200000001000000010806000000"
                    "1f15c4890000000d49444154789c63f8cfc0f01f0005000201a5b3d0c30000000049454e44ae426082")


class Page(BaseHTTPRequestHandler):
    def reply(self, status, kind, data, extra=()):
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        for name, value in extra:
            self.send_header(name, value)
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path == "/logs":
            self.reply(200, "text/html; charset=utf-8", LOGS.encode())
        elif self.path == "/store":
            self.reply(200, "text/html; charset=utf-8", STORE.encode(), [("Set-Cookie", "fromServer=yes; Path=/")])
        elif self.path == "/api/data":
            self.reply(200, "application/json", b'{"items":[1,2,3]}', [("X-Test", "yes")])
        elif self.path == "/dot.png":
            self.reply(200, "image/png", DOT)
        elif self.path == "/big":
            self.reply(200, "text/plain", BIG.encode())
        elif self.path == "/heavy":
            self.reply(200, "text/html", HEAVY.encode())
        elif self.path == "/app.js":
            self.reply(200, "text/javascript", APP.encode())
        elif self.path == "/style.css":
            self.reply(200, "text/css", STYLE.encode())
        elif self.path == "/poor":
            self.reply(200, "text/html", POOR.encode())
        elif self.path == "/broken":
            self.reply(200, "text/html", BROKEN.encode())
        elif self.path == "/tidy":
            self.reply(200, "text/html", TIDY.encode())
        elif self.path == "/drags":
            self.reply(200, "text/html", DRAGS.encode())
        elif self.path == "/flow":
            self.reply(200, "text/html", FLOW.encode())
        elif self.path == "/themed":
            self.reply(200, "text/html", THEMED.encode())
        elif self.path == "/clipped":
            self.reply(200, "text/html", CLIPPED.encode())
        elif self.path == "/early":
            # What a page asks for as it loads, written into it.
            self.reply(200, "text/html", b"<!doctype html><title>early</title><p id=out>waiting</p><script>"
                       b"fetch('/api/data').then(r => r.text()).then(t => document.getElementById('out').textContent = t)</script>")
        elif self.path == "/clicky":
            self.reply(200, "text/html", b"<!doctype html><title>clicky</title><button id=b>Go</button><script>"
                       b"document.getElementById('b').onclick = () => { fetch('/after-click'); notDefined(); };</script>")
        elif self.path == "/plain":
            self.reply(200, "text/html", b"<!doctype html><title>plain</title><p>plain</p>")
        else:
            self.reply(404, "text/plain", b"not here")

    def do_POST(self):
        length = int(self.headers.get("Content-Length", "0"))
        self.rfile.read(length)
        self.reply(200, "application/json", b'{"posted":true}')

    def log_message(self, *a):
        pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), Page)
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{srv.server_port}"


def texts(said):
    return [m["text"] for m in said.get("messages", [])]


def main():
    clients = []
    try:
        sv.setup(agents=True)
        sv.launch()
        t.ok("the socket is there", until(lambda: os.path.exists(AGENT_SOCK), 30))
        a = Client("claude-code")
        clients.append(a)
        n = a.send("tools/call", {"name": "open_tab", "arguments": {"url": f"{BASE}/logs"}})
        t.ok("asked", until(lambda: agents().get("state") == "asking", 20), agents())
        agents("allow")
        opened, err = told("open_tab", {}, a.answer(n))
        t.ok("a headless tab", not err and opened.get("headless") is True, opened)
        page = opened.get("page", "p1")
        done, err = a.tool("wait_for", page=page, text="done", timeout=10)
        t.ok("the page finished its work", not err, done)

        # ---- the console, from its first request
        logged, err = a.tool("console_messages", page=page)
        words = texts(logged)
        t.ok("console_messages answers", not err and logged.get("page") == page, logged)
        t.ok("a format string filled in", "hello agent, 3 times" in words, words)
        t.ok("an object as a console prints it", any("a: 1" in w and '"two"' in w for w in words), words)
        t.ok("an array too", "[1, 2, 3]" in words, words)
        error = next((m for m in logged.get("messages", []) if m["text"] == "bad thing"), {})
        t.ok("console.error at its level", error.get("level") == "error", error)
        thrown = next((m for m in logged.get("messages", []) if "boom" in m["text"]), {})
        t.ok("an uncaught error, with where it was thrown", thrown.get("level") == "error" and thrown.get("source") == "javascript"
             and thrown.get("url", "").endswith("/logs") and thrown.get("line"), thrown)
        t.ok("a failed load", any("404" in w for w in words), words)
        t.ok("and the navigation", any(w.startswith("Navigated to") and w.endswith("/logs") for w in words), words)
        errors, err = a.tool("console_messages", page=page, level="error")
        t.ok("level: error gives errors only", not err and errors["messages"]
             and all(m["level"] == "error" for m in errors["messages"]), errors)
        seek, err = a.tool("console_messages", page=page, text="BAD THING")
        t.ok("text finds words in any case", not err and texts(seek) == ["bad thing"], seek)
        after, err = a.tool("console_messages", page=page, since=logged.get("last", 0))
        t.ok("since: nothing new", not err and after.get("messages") == [], after)
        few, err = a.tool("console_messages", page=page, max=2)
        t.ok("max: the newest", not err and len(few["messages"]) == 2 and few["omitted"] > 0
             and few["messages"][-1] == logged["messages"][-1], few)

        # ---- the network, from the document on
        listed, err = a.tool("network_requests", page=page)
        requests = listed.get("requests", [])
        t.ok("network_requests answers", not err and requests, listed)
        first = requests[0] if requests else {}
        t.ok("recorded from the document itself", first.get("url", "").endswith("/logs") and first.get("type") == "Document"
             and first.get("status") == 200 and first.get("state") == "done", first)
        data = next((r for r in requests if r["url"].endswith("/api/data")), {})
        t.ok("a fetch, with its status, type and size", data.get("status") == 200 and data.get("type") == "Fetch"
             and data.get("mimeType") == "application/json" and data.get("size", 0) > 0 and "ms" in data, data)
        t.ok("an image", any(r["url"].endswith("/dot.png") and r.get("type") == "Image" for r in requests), requests)
        failed, err = a.tool("network_requests", page=page, failed=True)
        t.ok("failed: only the 404", not err and [r["url"].rsplit("/", 1)[-1] for r in failed["requests"]] == ["missing"], failed)
        typed, err = a.tool("network_requests", page=page, type="fetch")
        t.ok("type: fetches only", not err and typed["requests"] and all(r["type"] == "Fetch" for r in typed["requests"]), typed)
        detail, err = a.tool("network_request", page=page, request=data.get("id", ""))
        t.ok("a body, as the site sent it", not err and json.loads(detail.get("body", "null")) == {"items": [1, 2, 3]}, detail)
        headers = {k.lower(): v for k, v in detail.get("responseHeaders", {}).items()}
        t.ok("and the response's headers", headers.get("x-test") == "yes", detail)
        post = next((r for r in requests if r["url"].endswith("/api/post")), {})
        posted, err = a.tool("network_request", page=page, request=post.get("id", ""), body=False)
        t.ok("what was posted, no body when not asked", not err and posted.get("post") == "name=agent&n=1"
             and posted.get("method") == "POST" and "body" not in posted, posted)
        gone, err = a.tool("network_request", page=page, request="r99999")
        t.ok("a request not kept is an error", err and code(gone) == "stale_request", gone)

        # ---- a long body goes to a file
        big, err = a.tool("open_tab", url=f"{BASE}/big")
        big_page = big.get("page", "")
        listed, err = a.tool("network_requests", page=big_page)
        doc = next((r for r in listed.get("requests", []) if r["url"].endswith("/big")), {})
        saved, err = a.tool("network_request", page=big_page, request=doc.get("id", ""))
        path = saved.get("bodyFile", "")
        t.ok("a long body is saved to a file", not err and "body" not in saved and path.endswith(".txt")
             and os.path.exists(path) and open(path).read() == BIG and saved.get("bodyBytes") == len(BIG), (big, listed, saved))
        if path and os.path.exists(path):
            os.remove(path)

        # ---- storage
        store, err = a.tool("open_tab", url=f"{BASE}/store")
        store_page = store.get("page", "")
        a.tool("wait_for", page=store_page, text="done", timeout=10)
        kept, err = a.tool("storage", page=store_page)
        cookies = {c["name"]: c for c in kept.get("cookies", [])}
        t.ok("local and session storage", not err and kept.get("local") == {"kept": "local value"}
             and kept.get("session") == {"passing": "session value"}, kept)
        t.ok("IndexedDB's databases", kept.get("indexedDB") == ["agent-db"], kept)
        t.ok("cookies, the page's and the server's", "fromPage" in cookies and cookies.get("fromServer", {}).get("value") == "yes", kept)
        cleared, err = a.tool("storage", page=store_page, clear=["cookies"],
                              cookie={"name": "session", "value": "abc", "httpOnly": True})
        names = [c["name"] for c in cleared.get("cookies", [])]
        t.ok("cleared, then a cookie set", not err and names == ["session"] and cleared["cookies"][0]["httpOnly"] is True
             and cleared.get("cleared") == ["cookies"], cleared)
        wrong, err = a.tool("storage", page=store_page, clear="everything")
        t.ok("an unknown kind is refused", err and code(wrong) == "bad_request", wrong)

        # ---- mocks
        mocked, err = a.tool("mock_request", page=page, url="/api/data", json={"items": ["mocked"]}, headers={"X-Mock": "1"})
        t.ok("a mock", not err and mocked.get("mock", {}).get("id") == "m1" and mocked["mock"].get("status") == 200, mocked)
        failing, err = a.tool("mock_request", page=page, url="/\\/fail$/", fail=True)
        t.ok("a failing mock, by a pattern", not err and failing.get("mock", {}).get("fail") == "General", failing)
        slow, err = a.tool("mock_request", page=page, url="/slow", status=503, body="busy", delay=400, times=1)
        t.ok("a slow one, used once", not err and slow.get("mock", {}).get("times") == 1, slow)
        bad, err = a.tool("mock_request", page=page, url="/(/")
        t.ok("a pattern that isn't one is refused", err and code(bad) == "bad_request", bad)
        got, err = a.tool("evaluate", page=page, js="""(async () => {
            const first = await fetch('/api/data');
            const data = await first.json();
            let failed = 'no';
            try { await fetch('/fail'); } catch (e) { failed = e.name; }
            const started = performance.now();
            const slow = await fetch('/slow');
            const ms = performance.now() - started;
            const again = await fetch('/slow');
            return {data, header: first.headers.get('x-mock'), type: first.headers.get('content-type'), failed,
                    slow: slow.status, said: await slow.text(), ms, again: again.status};
        })()""")
        v = got.get("value", {}) if not err else {}
        t.ok("a fetch gets the mock's JSON and headers", v.get("data") == {"items": ["mocked"]} and v.get("header") == "1"
             and v.get("type") == "application/json", got)
        t.ok("a failing mock fails the fetch", v.get("failed") == "TypeError", got)
        t.ok("a slow mock, after its delay", v.get("slow") == 503 and v.get("said") == "busy" and v.get("ms", 0) >= 380, got)
        t.ok("used up, the network answers", v.get("again") == 404, got)
        listed, err = a.tool("network_requests", page=page, text="/api/data", since=logged.get("last", 0))
        t.ok("the list marks what a mock answered", not err and listed["requests"]
             and listed["requests"][-1].get("mocked") == "m1", listed)
        cleared, err = a.tool("clear_mocks", page=page)
        t.ok("clear_mocks removes them all", not err and cleared.get("removed") == 3 and cleared.get("mocks") == [], cleared)
        real, err = a.tool("evaluate", page=page, js="fetch('/api/data').then(r => r.json())")
        t.ok("and the network answers again", not err and real.get("value") == {"items": [1, 2, 3]}, real)

        # ---- throttling
        held, err = a.tool("throttle", page=page, latency=500)
        t.ok("latency", not err and held.get("throttle") == {"latency": 500, "offline": False}, held)
        timed = "(async () => { const s = performance.now(); await fetch('/api/data'); return performance.now() - s; })()"
        slowed, err = a.tool("evaluate", page=page, js=timed)
        t.ok("holds each request that long", not err and 480 <= slowed.get("value", 0) < 1500, slowed)
        a.tool("throttle", page=page, offline=True)
        cut, err = a.tool("evaluate", page=page, js="fetch('/api/data').then(() => 'answered', e => e.name)")
        t.ok("offline fails it", not err and cut.get("value") == "TypeError", cut)
        a.tool("throttle", page=page)
        quick, err = a.tool("evaluate", page=page, js=timed)
        t.ok("and back", not err and quick.get("value", 9999) < 300, quick)

        # ---- emulation
        shown, err = a.tool("emulate", page=page, color_scheme="dark", reduced_motion="reduce", media="print",
                            width=500, height=400, user_agent="LunProbe/1.0")
        t.ok("emulate says what it emulates", not err and shown.get("color_scheme") == "dark" and shown.get("reduced_motion") == "reduce"
             and shown.get("media") == "print" and shown.get("width") == 500 and shown.get("user_agent") == "LunProbe/1.0", shown)
        media = """({dark: matchMedia('(prefers-color-scheme: dark)').matches,
                     reduce: matchMedia('(prefers-reduced-motion: reduce)').matches,
                     print: matchMedia('print').matches, size: innerWidth + 'x' + innerHeight, agent: navigator.userAgent})"""
        seen, err = a.tool("evaluate", page=page, js=media)
        v = seen.get("value", {}) if not err else {}
        # Printed, a page is light whatever it prefers: dark is seen on screen.
        t.ok("the page sees them", v.get("reduce") is True and v.get("print") is True and v.get("size") == "500x400", seen)
        a.tool("emulate", page=page, media="none")
        seen, err = a.tool("evaluate", page=page, js=media)
        t.ok("dark, on screen", not err and seen["value"].get("dark") is True and seen["value"].get("print") is False, seen)

        # ---- kept on another site's page, in a process of its own
        a.tool("mock_request", page=page, url="/api/data", json={"moved": True})
        other = BASE.replace("127.0.0.1", "localhost")
        moved, err = a.tool("navigate", page=page, url=f"{other}/early")
        t.ok("to another site", not err and moved.get("url", "").startswith(other), moved)
        early, err = a.tool("wait_for", page=page, text="moved", timeout=5)
        t.ok("a mock answers what its page asks for as it loads", not err, early)
        seen, err = a.tool("evaluate", page=page, js=media)
        v = seen.get("value", {}) if not err else {}
        t.ok("the preferences come along", v.get("dark") is True and v.get("reduce") is True, seen)
        t.ok("the user agent from the next load", v.get("agent") == "LunProbe/1.0", seen)
        still, err = a.tool("evaluate", page=page, js="fetch('/api/data').then(r => r.json())")
        t.ok("and the mocks", not err and still.get("value") == {"moved": True}, still)
        back, err = a.tool("emulate", page=page, color_scheme="none", reduced_motion="none", media="none", user_agent="")
        seen, err = a.tool("evaluate", page=page, js=media)
        v = seen.get("value", {}) if not err else {}
        t.ok("none puts them back", back.get("color_scheme") == "none" and v.get("reduce") is False and v.get("print") is False
             and "user_agent" not in back, (back, seen))
        a.tool("clear_mocks", page=page)

        # ---- a performance trace
        heavy, err = a.tool("open_tab", url=f"{BASE}/heavy")
        heavy_page = heavy.get("page", "")
        traced, err = a.tool("performance_trace", page=heavy_page)
        tasks = traced.get("longTasks", [])
        t.ok("a trace, reloading", not err and traced.get("reloaded") is True and traced.get("totals", {}).get("scripting", 0) >= 100, traced)
        t.ok("the long task, as long as it was", any(task["ms"] >= 140 for task in tasks), tasks)
        t.ok("the function that took it", any(f["name"] == "busyWork" and f["url"].endswith("/app.js") and f["percent"] >= 50
                                              for f in traced.get("functions", [])), traced.get("functions"))
        t.ok("and the load's timing", (traced.get("load") or {}).get("fcp") is not None
             and traced["load"].get("load") is not None, traced.get("load"))
        still, err = a.tool("performance_trace", page=heavy_page, reload=False, seconds=1)
        t.ok("a trace as it is, quiet", not err and still.get("reloaded") is False and not still.get("longTasks"), still)

        # ---- coverage
        covered, err = a.tool("coverage", page=heavy_page)
        files = {f["url"].rsplit("/", 1)[-1]: f for f in covered.get("files", [])}
        js, css = files.get("app.js", {}), files.get("style.css", {})
        t.ok("a script's unused part", not err and js.get("type") == "js" and 0 < js.get("unused", 0) < js.get("total", 0), covered)
        t.ok("a stylesheet's unused rules", css.get("type") == "css" and 0 < css.get("unused", 0) < css.get("total", 0), covered)
        t.ok("and totals", "js" in covered.get("totals", {}) and "css" in covered["totals"], covered.get("totals"))

        # ---- Lighthouse
        poor, err = a.tool("open_tab", url=f"{BASE}/poor")
        poor_page = poor.get("page", "")
        audit, err = a.tool("lighthouse", page=poor_page, categories=["accessibility"], mode="snapshot")
        failing = {f["id"] for f in audit.get("failing", [])}
        t.ok("Lighthouse: an accessibility score", not err and isinstance(audit.get("scores", {}).get("accessibility"), int)
             and audit["scores"]["accessibility"] < 100, audit.get("scores"))
        t.ok("what fails: alt text, a button's name, the page's language",
             {"image-alt", "button-name", "html-has-lang"} <= failing, failing)
        alt = next((f for f in audit.get("failing", []) if f["id"] == "image-alt"), {})
        t.ok("with the element it found", any("img" in i.get("snippet", "") for i in alt.get("items", [])), alt)
        report = audit.get("reportFile", "")
        t.ok("the report saved as Lighthouse's JSON", report and os.path.exists(report)
             and "categories" in json.load(open(report)), report)
        whole, err = a.tool("lighthouse", page=heavy_page, form_factor="mobile")
        scores = whole.get("scores", {})
        t.ok("a navigation run: every category scored", not err and all(isinstance(scores.get(c), int) for c in
             ("performance", "accessibility", "best-practices", "seo")), whole)
        t.ok("with its load metrics", "first-contentful-paint" in whole.get("metrics", {}), whole.get("metrics"))
        size, err = a.tool("evaluate", page=heavy_page, js="innerWidth")
        t.ok("and the page back at its size", not err and size.get("value") == 1280, size)
        for path in (report, whole.get("reportFile", "")):
            if path and os.path.exists(path):
                os.remove(path)
        wrong, err = a.tool("lighthouse", page=poor_page, categories=["speed"])
        t.ok("a category Lighthouse hasn't is refused", err and code(wrong) == "bad_request", wrong)

        # ---- check: what's wrong, in one call
        broken, err = a.tool("open_tab", url=f"{BASE}/broken")
        broken_page = broken.get("page", "")
        found, err = a.tool("check", page=broken_page)
        said = " ".join(m.get("text", "") for m in found.get("consoleErrors", []))
        failed_urls = " ".join(r.get("url", "") for r in found.get("failedRequests", []))
        t.ok("check: the page's console error", not err and "boom from the page" in said, found)
        t.ok("its failed requests", "/api/missing" in failed_urls and "/missing.png" in failed_urls, found.get("failedRequests"))
        t.ok("the image that didn't load", any(i.get("src", "").endswith("/missing.png") for i in found.get("brokenImages", [])),
             found.get("brokenImages"))
        wide = found.get("overflow") or {}
        t.ok("what sticks out past the page's side", wide.get("hidden") is False and wide.get("pageWidth", 0) > 2000
             and any("#wide" in e.get("selector", "") for e in wide.get("elements", [])), wide)
        t.ok("an accessibility score", isinstance(found.get("accessibility", {}).get("score"), int), found.get("accessibility"))
        t.ok("not ok, with the count", found.get("ok") is False and found.get("problems", 0) >= 5 and found.get("reloaded") is True,
             {k: found.get(k) for k in ("ok", "problems", "reloaded")})
        tidy, err = a.tool("open_tab", url=f"{BASE}/tidy")
        clean, err = a.tool("check", page=tidy.get("page", ""))
        t.ok("a tidy page is ok", not err and clean.get("ok") is True and clean.get("problems") == 0, clean)
        clipped, err = a.tool("open_tab", url=f"{BASE}/clipped")
        cut, err = a.tool("check", page=clipped.get("page", ""), accessibility=False)
        t.ok("overflow the page clips is said, not counted", not err and (cut.get("overflow") or {}).get("hidden") is True
             and cut.get("problems") == 0 and "accessibility" not in cut, cut)

        # ---- screenshots at several widths and schemes, and a baseline
        themed, err = a.tool("open_tab", url=f"{BASE}/themed")
        themed_page = themed.get("page", "")
        many, err = a.tool("screenshots", page=themed_page, widths=[375, 1280])
        listed = json.loads(many[-1]["text"]) if isinstance(many, list) and many and many[-1].get("type") == "text" else {}
        shots = listed.get("shots", [])
        t.ok("screenshots: each width in light and dark", not err and [(x["width"], x["color_scheme"]) for x in shots]
             == [(375, "light"), (375, "dark"), (1280, "light"), (1280, "dark")], listed)
        t.ok("sent, and saved", sum(1 for c in many if c.get("type") == "image") == 4
             and all(os.path.exists(x["file"]) for x in shots), [x.get("file") for x in shots])
        across = [int(x["pixels"].split("x")[0]) for x in shots]
        t.ok("laid out at each width", len(across) == 4 and abs(across[2] / across[0] - 1280 / 375) < 0.05, across)
        back, err = a.tool("emulate", page=themed_page)
        t.ok("and put back as it was", back.get("width") == 1280 and back.get("color_scheme") == "none", back)

        # ---- devices: a size and a user agent by name
        phone_shots, err = a.tool("screenshots", page=themed_page, widths=["iPhone", 1280], color_schemes=["light"])
        named = json.loads(phone_shots[-1]["text"]).get("shots", []) if isinstance(phone_shots, list) else []
        t.ok("screenshots: a device's name for a width", not err and [(x.get("device"), x["width"]) for x in named]
             == [("iPhone", 393), (None, 1280)] and "-iphone-light" in named[0]["file"], named)
        back, err = a.tool("emulate", page=themed_page)
        t.ok("and put back with no device", back.get("width") == 1280 and "device" not in back and "user_agent" not in back, back)
        phone, err = a.tool("open_tab", url=f"{BASE}/themed", device="iPhone SE")
        phone_page = phone.get("page", "")
        t.ok("open_tab as a device", not err and phone.get("device") == "iPhone SE", phone)
        sized = "({size: innerWidth + 'x' + innerHeight, agent: navigator.userAgent})"
        seen, err = a.tool("evaluate", page=phone_page, js=sized)
        v = seen.get("value", {}) if not err else {}
        t.ok("laid out at its size, sending an iPhone's user agent from the first load", v.get("size") == "375x667"
             and "iPhone OS" in v.get("agent", "") and "Mobile/" in v.get("agent", ""), seen)
        listed_tabs, err = a.tool("list_tabs")
        mine = next((x for x in listed_tabs.get("tabs", []) if x.get("page") == phone_page), {})
        t.ok("list_tabs names the device", mine.get("device") == "iPhone SE", mine)
        tablet, err = a.tool("emulate", page=phone_page, device="ipad", height=700)
        t.ok("emulate a device, a height given too", not err and tablet.get("device") == "iPad" and tablet.get("width") == 820
             and tablet.get("height") == 700 and "iPad" in tablet.get("user_agent", ""), tablet)
        wider, err = a.tool("emulate", page=phone_page, width=900)
        t.ok("a size of its own is no device", not err and "device" not in wider and "iPad" in wider.get("user_agent", ""), wider)
        unknown, err = a.tool("emulate", page=phone_page, device="Nokia")
        t.ok("an unknown device is refused, naming them", err and "iPhone SE" in str(unknown), unknown)
        none, err = a.tool("emulate", page=phone_page, device="none")
        t.ok("none: Lun's own at a laptop's size", not err and none.get("width") == 1280 and none.get("height") == 800
             and "user_agent" not in none and "device" not in none, none)
        a.tool("close_tab", page=phone_page)
        folder = tempfile.mkdtemp(prefix="lun-baselines-")
        base = os.path.join(folder, "visual", "themed-375.png")
        first, err = a.tool("compare_screenshot", page=themed_page, file=base, width=375, color_scheme="light")
        t.ok("compare_screenshot: saved the first time", not err and first.get("created") is True and os.path.exists(base), first)
        again, err = a.tool("compare_screenshot", page=themed_page, file=base, width=375, color_scheme="light")
        t.ok("the same page is the same", not err and again.get("same") is True and again.get("changedPercent") == 0
             and "diffFile" not in again, again)
        dark, err = a.tool("compare_screenshot", page=themed_page, file=base, width=375, color_scheme="dark")
        told_dark = json.loads(dark[-1]["text"]) if isinstance(dark, list) else dark
        t.ok("dark is a change: how much, where, and a picture of it", not err and told_dark.get("same") is False
             and told_dark.get("changedPercent", 0) > 50 and os.path.exists(told_dark.get("diffFile", ""))
             and told_dark.get("changedBox", {}).get("width", 0) > 0
             and isinstance(dark, list) and dark[0].get("type") == "image", told_dark)
        updated, err = a.tool("compare_screenshot", page=themed_page, file=base, width=375, color_scheme="dark", update=True)
        t.ok("update saves it as the baseline", not err and updated.get("updated") is True, updated)
        wrong_file, err = a.tool("compare_screenshot", page=themed_page, file=os.path.join(folder, "x.jpg"))
        t.ok("a baseline is a .png", err and code(wrong_file) == "bad_request", wrong_file)
        shutil.rmtree(folder, ignore_errors=True)
        for x in shots + [told_dark]:
            for key in ("file", "diffFile", "actualFile"):
                if key in x and x[key].startswith(tempfile.gettempdir()) and os.path.exists(x[key]):
                    os.remove(x[key])

        # ---- dragging, and a page as a PDF
        drags, err = a.tool("open_tab", url=f"{BASE}/drags")
        drags_page = drags.get("page", "")
        nodes = a.tool("read_page", page=drags_page)[0].get("nodes", [])
        def named(role, name):
            return next((n["element"] for n in nodes if n["role"] == role and n["name"] == name), "")
        slid, err = a.tool("drag", element=named("slider", "Volume"), dx=190, dy=0)
        level = a.tool("evaluate", page=drags_page, js="document.getElementById('level').textContent")[0].get("value", "0")
        t.ok("drag: a pointer's drag moves a slider", not err and slid.get("how") == "pointer" and 40 <= int(level) <= 60, (slid, level))
        apples = next((n["element"] for n in nodes if n.get("name") == "Apples"), "")
        dropped, err = a.tool("drag", element=apples, to=named("region", "Bin"))
        binned = a.tool("evaluate", page=drags_page, js="document.getElementById('binned').textContent")[0].get("value")
        t.ok("an HTML drag gets the page's drag events, and drops", not err and dropped.get("how") == "html"
             and dropped.get("dropped") is True and binned == "apples", (dropped, binned))
        nowhere, err = a.tool("drag", element=apples)
        t.ok("drag needs somewhere to go", err and code(nowhere) == "bad_request", nowhere)
        folder_pdf = tempfile.mkdtemp(prefix="lun-pdf-")
        made, err = a.tool("pdf", page=drags_page, file=os.path.join(folder_pdf, "out", "drags.pdf"))
        t.ok("pdf: the page as a PDF, saved where asked", not err and made.get("bytes", 0) > 500
             and open(made.get("file", "/dev/null"), "rb").read(5) == b"%PDF-", made)
        wrong, err = a.tool("pdf", page=drags_page, file=os.path.join(folder_pdf, "drags.png"))
        t.ok("a PDF's file ends .pdf", err and code(wrong) == "bad_request", wrong)
        shutil.rmtree(folder_pdf, ignore_errors=True)
        # The drags exported, and run in Playwright's WebKit when it's there.
        fresh_drags, err = a.tool("open_tab", url=f"{BASE}/drags")
        fd = fresh_drags.get("page", "")
        nodes = a.tool("read_page", page=fd)[0].get("nodes", [])
        a.tool("drag", element=named("slider", "Volume"), dx=190, dy=0)
        a.tool("wait_for", page=fd, text="50", timeout=3)
        a.tool("drag", element=next((n["element"] for n in nodes if n.get("name") == "Apples"), ""), to=named("region", "Bin"))
        a.tool("wait_for", page=fd, text="apples", timeout=3)
        dragged_code = a.tool("export_test", page=fd, name="drags")[0].get("code", "")
        t.ok("drags exported: dragTo, and the mouse for a drag by distance",
             ".dragTo(page.getByRole(\"region\", { name: \"Bin\", exact: true }))" in dragged_code
             and "await page.mouse.move(" in dragged_code, dragged_code)
        runner = os.environ.get("PLAYWRIGHT_DIR")
        if runner:
            drag_folder = tempfile.mkdtemp(prefix="lun-drag-export-")
            open(os.path.join(drag_folder, "drags.spec.ts"), "w").write(dragged_code)
            config = os.path.join(drag_folder, "playwright.config.mjs")
            open(config, "w").write("export default { testDir: '.', use: { browserName: 'webkit' }, reporter: 'line' };\n")
            ran = subprocess.run([os.path.join(runner, "node_modules", ".bin", "playwright"), "test", "--config", config],
                                 cwd=runner, capture_output=True, text=True, timeout=180,
                                 env={**os.environ, "NODE_PATH": os.path.join(runner, "node_modules")})
            t.ok("and the drags pass in Playwright's WebKit", ran.returncode == 0 and "1 passed" in ran.stdout,
                 (ran.stdout[-1500:], ran.stderr[-600:]))
            shutil.rmtree(drag_folder, ignore_errors=True)

        # ---- what was done, as a Playwright test
        flow, err = a.tool("open_tab", url=f"{BASE}/flow", width=1024, height=700)
        flow_page = flow.get("page", "")
        a.tool("mock_request", page=flow_page, url="/api/items", json={"saved": 1})
        a.tool("check", page=flow_page, accessibility=False)
        nodes = a.tool("read_page", page=flow_page)[0].get("nodes", [])
        def handle(role, name):
            return next((n["element"] for n in nodes if n["role"] == role and n["name"] == name), "")
        a.tool("type", element=handle("textbox", "Item"), text="milk")
        a.tool("type", element=handle("textbox", "Password"), text="hunter2")
        a.tool("select_option", element=handle("combobox", "Size"), value="Large")
        a.tool("click", element=handle("button", "Add"))
        a.tool("wait_for", page=flow_page, text="saved 1")
        a.tool("click", element=handle("button", "Clear all"))
        a.tool("handle_dialog", page=flow_page, accept=True)
        a.tool("wait_for", page=flow_page, text="cleared")
        folder = tempfile.mkdtemp(prefix="lun-export-")
        spec = os.path.join(folder, "flow.spec.ts")
        exported, err = a.tool("export_test", page=flow_page, file=spec, name="adds and clears")
        code_ = exported.get("code", "")
        t.ok("export_test: the steps as a Playwright test", not err and exported.get("steps", 0) >= 10
             and "import { test, expect } from '@playwright/test';" in code_ and 'test("adds and clears"' in code_, exported)
        t.ok("each element as Playwright finds it",
             all(x in code_ for x in ('page.getByRole("textbox", { name: "Item", exact: true }).fill("milk")',
                                      'page.getByRole("combobox", { name: "Size", exact: true }).selectOption("Large")',
                                      'page.getByRole("button", { name: "Add", exact: true }).click()',
                                      'page.getByTestId("clear").click()')), code_)
        t.ok("a password never kept", "hunter2" not in code_ and "LUN_SECRET_1" in code_
             and 'page.getByLabel("Password", { exact: true })' in code_, code_)
        lines = [line.strip() for line in code_.splitlines()]
        handler = next((i for i, line in enumerate(lines) if line.startswith("page.once('dialog'")), -1)
        t.ok("the dialog answered, set up before the click that opened it",
             handler >= 0 and "getByTestId(\"clear\").click()" in lines[handler + 1], code_)
        t.ok("waits as expect, the mock as page.route, the viewport set, check's load again",
             'await expect(page.getByText("saved 1").first()).toBeVisible();' in code_
             and 'await page.route((url) => url.href.includes("/api/items")' in code_
             and "await page.setViewportSize({ width: 1024, height: 700 });" in code_
             and "await page.reload();" in code_, code_)
        t.ok("written to file", exported.get("file") and open(spec).read() == code_, exported.get("file"))
        again, err = a.tool("export_test", page=flow_page, file=spec)
        t.ok("never over a file already there", err and code(again) == "file_exists", again)
        # The test run for real, when PLAYWRIGHT_DIR names a folder with
        # @playwright/test and its WebKit installed.
        runner = os.environ.get("PLAYWRIGHT_DIR")
        if runner:
            config = os.path.join(folder, "playwright.config.mjs")
            open(config, "w").write("export default { testDir: '.', use: { browserName: 'webkit' }, reporter: 'line' };\n")
            ran = subprocess.run([os.path.join(runner, "node_modules", ".bin", "playwright"), "test", "--config", config],
                                 cwd=runner, capture_output=True, text=True, timeout=180,
                                 env={**os.environ, "LUN_SECRET_1": "hunter2", "NODE_PATH": os.path.join(runner, "node_modules")})
            t.ok("and it passes in Playwright's WebKit", ran.returncode == 0 and "1 passed" in ran.stdout,
                 (ran.stdout[-1500:], ran.stderr[-800:]))
        else:
            print("  skip  running the exported test: set PLAYWRIGHT_DIR")
        shutil.rmtree(folder, ignore_errors=True)
        fresh, err = a.tool("open_tab", url=f"{BASE}/plain")
        a.tool("close_tab", page=fresh.get("page", ""))
        gone_, err = a.tool("export_test", page=fresh.get("page", ""))
        t.ok("a closed tab has nothing to export", err, gone_)

        # ---- read straight after a click, on a page left alone a while:
        # WebKit slows its hidden inspector page, and what the click logged
        # and asked for is still caught up with before the answer
        clicky, err = a.tool("open_tab", url=f"{BASE}/clicky")
        clicky_page = clicky.get("page", "")
        button = next((n["element"] for n in a.tool("read_page", page=clicky_page)[0].get("nodes", [])
                       if n["role"] == "button"), "")
        time.sleep(20)
        a.tool("click", element=button)
        right_after, err = a.tool("console_messages", page=clicky_page, level="error")
        t.ok("a click's error, read straight after it", any("notDefined" in m["text"] for m in right_after.get("messages", [])),
             right_after)
        asked, err = a.tool("network_requests", page=clicky_page, text="/after-click")
        t.ok("and its request", len(asked.get("requests", [])) == 1, asked)
        as_is, err = a.tool("check", page=clicky_page, reload=False, accessibility=False)
        t.ok("check as it is: since its load, the click's error and request",
             not err and as_is.get("reloaded") is False
             and any("notDefined" in m.get("text", "") for m in as_is.get("consoleErrors", []))
             and any(r.get("url", "").endswith("/after-click") for r in as_is.get("failedRequests", [])), as_is)

        # ---- never for a live tab
        live, err = a.tool("open_tab", url=f"{BASE}/plain", live=True)
        for tool in ("console_messages", "network_requests", "storage", "throttle", "emulate", "lighthouse", "check",
                     "screenshots"):
            out, err = a.tool(tool, page=live.get("page", ""))
            t.ok(f"{tool} refused in a live tab", err and code(out) == "not_headless", out)
        a.tool("disconnect")
    finally:
        for c in clients:
            c.close()
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
