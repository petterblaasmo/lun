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
local and session storage and IndexedDB, cleared and a cookie set. None of
it for a live tab.
"""

import json
import os
import sys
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

        # ---- never for a live tab
        live, err = a.tool("open_tab", url=f"{BASE}/plain", live=True)
        for tool in ("console_messages", "network_requests", "storage"):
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
