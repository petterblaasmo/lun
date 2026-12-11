#!/usr/bin/env python3
"""A coding agent in your dev server tabs, end to end, in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/agent_dev_servers.py`.
A world of its own with "Let coding agents use Lun" on; the agent is the
app's own helper (Contents/Helpers/lun mcp, and lun context), started by an
ad-hoc signed launcher standing in for claude, and the window's question is
answered through the bench.

Checked: a tab of yours on 127.0.0.1 records its console, a failed request
and its headers before any agent connects (DevTabRecorder). `lun context`
says nothing, and asks nothing, for an agent nobody remembered. Allowed
with Use my dev servers: list_tabs gives your dev tab (dev, looking) and
never your tab elsewhere; console_messages and network_requests have what
happened before it connected; network_request hides your cookie and
authorization; dev_context sums it up; read_page and a click work in your
tab; open_tab on your dev server uses your tab, not a new one (localhost and
127.0.0.1 one server), taking it to another page of the site if asked,
while new, or a headless tab's size, opens one of its own; it can't take
your tab to another site, close it or mock it; and the Agent Lab never
comes up. Remembered with your dev servers, `lun context`
from the launcher prints your tab and what went wrong in it at once, with
no question and no session left; from anything else, or remembered without
them, it prints nothing. Let in again without asking, it has your dev tabs.
"""

import json
import os
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("agent-dev")
import agent_control as ac  # noqa: E402  (its Client, agents and launcher; its own world name is put back below)

sv.use("agent-dev")
ac.AGENT_SOCK = f"{sv.SUPPORT}/Agent/agent.sock"
HELPER = ac.HELPER
t = sv.T()

APP = """<!doctype html><title>Dev app</title>
<p id="out">waiting</p>
<button id="go" onclick="document.getElementById('out').textContent='clicked'">Go</button>
<script>
  console.error('chat config missing');
  fetch('/api/chat-config');
  fetch('/api/me', {headers: {Authorization: 'Bearer secret-token-123'}});
</script>
"""


class Page(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/app":
            body, status, extra = APP, 200, [("Set-Cookie", "sid=topsecret-cookie; Path=/")]
        elif self.path == "/api/me":
            body, status, extra = '{"name":"Ada"}', 200, []
        else:
            body, status, extra = "missing", 404, []
        data = body.encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json" if self.path.startswith("/api/") else "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        for k, v in extra:
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *a):
        pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), Page)
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{srv.server_port}"
ELSEWHERE = "http://not-a-dev-site.invalid/"


def context(via=None):
    run = subprocess.run(([via] if via else []) + [HELPER, "context", "--world", sv.W],
                         capture_output=True, text=True, timeout=15)
    return run.returncode, run.stdout


def never_asked(within=2.0):
    end = time.time() + within
    while time.time() < end:
        if ac.agents().get("state") == "asking":
            return False
        time.sleep(0.05)
    return True


def main():
    clients = []
    folder, launcher, requirement = ac.make_launcher()
    try:
        sv.setup(agents=True)
        sv.launch()
        t.ok("the socket is there", ac.until(lambda: os.path.exists(ac.AGENT_SOCK)))
        # Your tabs, as you'd open them: one elsewhere, then your dev server, in front.
        sv.sp("open", url=ELSEWHERE)
        sv.sp("open", url=f"{BASE}/app")
        time.sleep(3)

        # ---- nobody remembered: lun context says nothing and asks nothing
        code, out = context(via=launcher)
        t.ok("context: nothing for an agent nobody remembered", code == 0 and out == "", (code, out))
        t.ok("context: and no question", never_asked())
        t.ok("context: and nothing left connected", ac.until(lambda: ac.agents().get("sessions") == 0, 5), ac.agents())

        # ---- the first agent, allowed with your dev servers
        a = ac.Client("claude-code", via=launcher); clients.append(a)
        n = a.send("tools/call", {"name": "list_tabs", "arguments": {}})
        t.ok("asked first", ac.until(lambda: ac.agents().get("state") == "asking"), ac.agents())
        t.ok("Use my dev servers is off to begin with", ac.agents().get("wantsDevServers") is False, ac.agents())
        time.sleep(0.7)
        ac.agents("allow", dev=True)
        listed, err = ac.said("list_tabs", {}, a.answer(n))
        tabs = listed.get("tabs", []) if not err else []
        dev = next((x for x in tabs if x.get("url", "").endswith("/app")), None)
        t.ok("allowed with your dev servers", ac.agents().get("devServers") is True, ac.agents())
        t.ok("list_tabs: your dev tab, marked dev, and that you look at it",
             dev is not None and dev.get("dev") is True and dev.get("looking") is True and dev.get("mine") is False, listed)
        t.ok("list_tabs: never your tab elsewhere", not any("invalid" in x.get("url", "") for x in tabs), tabs)
        page = dev["page"] if dev else "p0"

        logs, err = a.tool("console_messages", page=page)
        t.ok("console: what it logged before the agent came",
             not err and any("chat config missing" in m.get("text", "") for m in logs.get("messages", [])), logs)
        reqs, err = a.tool("network_requests", page=page)
        rows = reqs.get("requests", []) if not err else []
        t.ok("network: the document itself, from its first request", any(r["url"].endswith("/app") for r in rows), rows)
        missing = next((r for r in rows if r["url"].endswith("/api/chat-config")), None)
        t.ok("network: the failed request", missing and missing.get("status") == 404, rows)
        me = next((r for r in rows if r["url"].endswith("/api/me")), None)
        doc = next((r for r in rows if r["url"].endswith("/app")), None)
        detail, err = a.tool("network_request", page=page, request=me["id"] if me else "r0")
        sent = {k.lower(): v for k, v in (detail.get("requestHeaders") or {}).items()} if not err else {}
        t.ok("network_request: your authorization hidden", sent.get("authorization") == "(hidden)"
             and "secret-token-123" not in json.dumps(detail), detail)
        detail, err = a.tool("network_request", page=page, request=doc["id"] if doc else "r0", body=False)
        got = {k.lower(): v for k, v in (detail.get("responseHeaders") or {}).items()} if not err else {}
        t.ok("network_request: your cookie hidden", got.get("set-cookie") == "(hidden)"
             and "topsecret-cookie" not in json.dumps(detail), detail)

        summed, err = a.tool("dev_context")
        rows = summed.get("devTabs", []) if not err else []
        t.ok("dev_context: your dev tab first, with a handle, looking", rows and rows[0].get("page") == page
             and rows[0].get("looking") is True, summed)
        t.ok("dev_context: its error and its failed request", rows
             and any("chat config missing" in e.get("text", "") for e in rows[0].get("errors", []))
             and any(f.get("url", "").endswith("/api/chat-config") and f.get("status") == 404 for f in rows[0].get("failed", [])),
             summed)

        read, err = a.tool("read_page", page=page)
        go = ac.node(read, "button", "Go") if not err else None
        x, err = a.tool("click", element=go["element"]) if go else ({}, True)
        again, err2 = a.tool("read_page", page=page)
        t.ok("click: works in your own tab", not err and not err2 and "clicked" in json.dumps(again), (x, again))
        t.ok("and nothing came up on your stage for it", ac.agents()["stage"]["open"] is False, ac.agents()["stage"])

        # open_tab on your dev server: your tab, not a copy of its own.
        x, err = a.tool("open_tab", url=f"{BASE}/app")
        t.ok("open_tab on your dev tab's page: your tab", not err and x.get("page") == page and x.get("dev") is True, x)
        x, err = a.tool("open_tab", url=f"http://localhost:{srv.server_port}/app#top")
        t.ok("open_tab: localhost and 127.0.0.1 are one server", not err and x.get("page") == page
             and "127.0.0.1" in x.get("url", ""), x)
        x, err = a.tool("open_tab", url=f"{BASE}/other")
        t.ok("open_tab on another page of it: your tab, taken there", not err and x.get("page") == page
             and x.get("url", "").endswith("/other"), x)
        a.tool("navigate", page=page, url=f"{BASE}/app")
        listed, err = a.tool("list_tabs")
        t.ok("open_tab: no tab of its own opened for any of that",
             not err and not any(x.get("mine") for x in listed.get("tabs", [])), listed)
        for ask in ({"new": True}, {"width": 390}):
            x, err = a.tool("open_tab", url=f"{BASE}/app", **ask)
            t.ok(f"open_tab with {ask}: a headless tab of its own", not err and x.get("page") != page
                 and x.get("headless") is True and not x.get("dev"), x)
            if not err:
                a.tool("close_tab", page=x["page"])

        x, err = a.tool("navigate", page=page, url="https://example.com/")
        t.ok("never takes your tab to another site", err and ac.code(x) == "refused_address", x)
        x, err = a.tool("close_tab", page=page)
        t.ok("never closes your tab", err and ac.code(x) == "not_yours", x)
        x, err = a.tool("mock_request", page=page, url="/api/chat-config", status=200, body="{}")
        t.ok("never mocks in your tab", err and ac.code(x) == "not_headless", x)
        a.close()
        t.ok("disconnected", ac.until(lambda: ac.agents().get("sessions") == 0, 10), ac.agents())

        # ---- remembered with your dev servers: lun context, before each prompt
        if not ac.agents().get("usable"):
            # Everything below keeps an agent in this world's keychain
            # item, which only a build with Lun's profile has: no dev build.
            print("  SKIP remembered: this build has nowhere safe to keep an agent")
            sys.exit(1 if t.failed else 0)
        st = ac.agents("trust", client="Claude Code", requirement=requirement, dev=True)
        t.ok("remembered in this world's keychain", st.get("usable") is True and len(st.get("trusted", [])) == 1, st)
        start = time.time()
        code, out = context(via=launcher)
        took = time.time() - start
        t.ok("context: your dev tab, at once", code == 0 and f"{BASE}/app" in out and "they are looking at it" in out, out)
        t.ok("context: its error and failed request", "chat config missing" in out and "/api/chat-config → 404" in out, out)
        t.ok("context: never your tab elsewhere", "invalid" not in out, out)
        t.ok(f"context: quick ({took:.2f} s)", took < 2.5, took)
        t.ok("context: no question", never_asked(1.0))
        t.ok("context: nothing left connected", ac.until(lambda: ac.agents().get("sessions") == 0, 5), ac.agents())
        t.ok("context: nothing on your stage", ac.agents()["stage"]["open"] is False)
        code, out = context()
        t.ok("context: from Python, not the launcher, nothing", code == 0 and out == "", out)

        # ---- let in again without asking: with your dev servers
        b = ac.Client("claude-code", via=launcher); clients.append(b)
        listed, err = b.tool("list_tabs")
        st = ac.agents()
        t.ok("let in without asking, with your dev servers", not err and st.get("auto") is True and st.get("devServers") is True, st)
        t.ok("and your dev tab is there", any(x.get("dev") and x["url"].endswith("/app") for x in listed.get("tabs", [])), listed)
        b.close()
        ac.until(lambda: ac.agents().get("sessions") == 0, 10)

        # ---- remembered without them: lun context says nothing
        ac.agents("forget")
        ac.agents("trust", client="Claude Code", requirement=requirement, dev=False)
        code, out = context(via=launcher)
        t.ok("context: remembered without your dev servers, nothing", code == 0 and out == "", out)
        t.ok("context: and still no question", never_asked(1.0))
    finally:
        try:
            ac.agents("forget")
        except Exception:
            pass
        for c in clients:
            c.close()
        subprocess.run(["rm", "-rf", folder])
        t.done()
        sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
