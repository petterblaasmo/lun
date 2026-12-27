#!/usr/bin/env python3
"""A form an agent's page sends without a submit button waits for you, in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/agent_ask_leaving.py
[PICTURES]`. A world of its own with coding agents on, an agent connected through `lun mcp`
as one is, and a made-up site on 127.0.0.1 where a link, a list and a script
send forms. No window is shown; with PICTURES, the question over the agent's
page is pictured there in light and dark from the window's own drawing. Beside Tests/agent_ask.py, which presses the
buttons Lun can tell will submit.

Checked, on a site chosen to be asked about: each of those is asked about and
nothing reaches the server before Submit, which sends it once; on a no, or
with the tab closed, the page gone on or the agent gone, nothing ever does; a
form to another site and one in a new window wait too, and one sent on by the
server is asked about once; one said yes to at its button isn't asked about
again; and yours, while you have the page, never is.
"""
import json
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("agent-leaving")
import agent_control as ac  # noqa: E402

sv.use("agent-leaving")
ac.AGENT_SOCK = f"{sv.SUPPORT}/Agent/agent.sock"
SITE = "127.0.0.1"
PICTURES = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else None
GOT = []

PAGE = """<!doctype html><title>order</title><h1>Order</h1>
<form id="f" action="{to}" method="post" {target}><label>Name <input name="name" value="Ada"></label>
<label>Password <input type="password" name="pw" value="made-up-3"></label><button>Send</button></form>
<a href="#" onclick="document.getElementById('f').submit()">Continue</a>
<label>Size <select onchange="document.getElementById('f').submit()"><option value="">Choose</option><option value="l">Large</option></select></label>
<a href="/elsewhere">Elsewhere</a>"""


class H(BaseHTTPRequestHandler):
    def out(self, code, body="", **more):
        body = body.encode()
        self.send_response(code)
        for name, value in more.items(): self.send_header(name, value)
        self.send_header("Content-Type", "text/html; charset=utf-8"); self.send_header("Content-Length", str(len(body)))
        self.end_headers(); self.wfile.write(body)

    def do_POST(self):
        self.rfile.read(int(self.headers.get("Content-Length") or 0)); GOT.append(self.path)
        if self.path == "/moved": return self.out(307, Location="/done")
        self.out(200, "<!doctype html><title>done</title><h1>Done</h1>")

    def do_GET(self):
        port = self.server.server_port
        shapes = {"/order": ("/done", ""), "/moved-on": ("/moved", ""), "/other-site": (f"http://localhost:{port}/done", ""),
                  "/window": ("/done", 'target="_blank"')}
        if self.path in shapes:
            to, target = shapes[self.path]
            return self.out(200, PAGE.format(to=to, target=target))
        self.out(200, f"<!doctype html><title>{self.path}</title><h1>{self.path}</h1>")

    def log_message(self, *a): pass


t = sv.T()


def picture(name):
    if PICTURES is None: return
    PICTURES.mkdir(parents=True, exist_ok=True)
    for look in ("light", "dark"):
        sv.cmd({"do": "ui", "look": look}); time.sleep(0.8)
        sv.cmd({"do": "pages", "on": True})
        try:
            time.sleep(0.5); sv.cmd({"do": "picture", "path": str(PICTURES / f"{name}-{look}.png")})
        finally:
            sv.cmd({"do": "pages", "on": False})
    sv.cmd({"do": "ui", "look": "light"})


def asked(): return ac.agents().get("ask", {}).get("questions", [])


def main():
    srv = ThreadingHTTPServer(("127.0.0.1", 0), H)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    base = f"http://127.0.0.1:{srv.server_port}"
    clients = []

    def go(client, page, path):
        GOT.clear()
        client.tool("navigate", page=page, url=base + path)
        return client.tool("read_page", page=page)[0]

    def held(client, tool, **args):
        """The step taken, and what is asked about it while it waits."""
        n = client.send("tools/call", {"name": tool, "arguments": args})
        ac.until(asked, 6)
        time.sleep(0.4)
        return n, asked(), list(GOT)

    def said(client, tool, n): return ac.said(tool, {}, client.answer(n))

    try:
        sv.setup(agents=True)
        sv.launch()
        a = ac.Client("claude-code"); clients.append(a)
        n = a.send("tools/call", {"name": "open_tab", "arguments": {"url": f"{base}/order"}})
        ac.until(lambda: ac.agents().get("state") == "asking")
        ac.agents("allow")
        opened, err = ac.said("open_tab", {}, a.answer(n))
        tab = ac.agents().get("workingOn")
        answer = lambda yes, id=None: ac.agents("lineask", id=id or tab, allow=yes)

        read = go(a, "p1", "/order")
        link = lambda read, name="Continue": ac.node(read, "link", name)["element"]
        out, err = a.tool("click", element=link(read))
        t.ok("a site not chosen: a link's script sends its form unasked", not err and GOT == ["/done"], (out, GOT))

        ac.agents("asksite", site=SITE, on=True, patience=30)
        read = go(a, "p1", "/order")
        if PICTURES: ac.agents("look", page="p1")
        n, qs, got = held(a, "click", element=link(read))
        picture("agent-form-held")
        t.ok("chosen: it waits, and nothing is sent", len(qs) == 1 and qs[0]["what"] == "a form" and got == [], (qs, got))
        t.ok("the card has its fields, and only says the password is there",
             qs and qs[0].get("fields") == [["Name", "Ada"], ["Password", "Filled in, hidden"]] and "made-up-3" not in json.dumps(ac.agents()), qs)
        answer(True)
        out, err = said(a, "click", n)
        t.ok("Submit: sent, once, and the agent told of the page it led to", not err and GOT == ["/done"] and "/done" in out.get("url", ""), (out, GOT))

        read = go(a, "p1", "/order")
        n, qs, got = held(a, "select_option", element=ac.node(read, "combobox", "Size")["element"], value="Large")
        t.ok("a list whose script sends it waits too", len(qs) == 1 and got == [], (qs, got))
        answer(False)
        out, err = said(a, "select_option", n)
        time.sleep(0.5)
        t.ok("Don't: nothing is sent", asked() == [] and GOT == [], (out, GOT))
        n, qs, got = held(a, "click", element=link(a.tool("read_page", page="p1")[0]))
        answer(False)
        out, err = said(a, "click", n)
        t.ok("and a click's agent is told no, its page as it was", err and ac.code(out) == "declined" and GOT == [], (out, GOT))

        # Asked at its button: the form that sends goes by that yes.
        read = a.tool("read_page", page="p1")[0]
        n, qs, got = held(a, "click", element=ac.node(read, "button", "Send")["element"])
        t.ok("a submit button is asked about before it is pressed", len(qs) == 1 and qs[0]["what"] == "button “Send”", qs)
        answer(True)
        out, err = said(a, "click", n)
        t.ok("and its form isn't asked about again", not err and GOT == ["/done"] and asked() == [], (out, GOT, asked()))

        # Not answered in time: the agent is told, and Submit still sends it.
        ac.agents("asksite", site=SITE, on=True, patience=1.5)
        read = go(a, "p1", "/order")
        out, err = a.tool("click", element=link(read))
        t.ok("not answered in time: told you're being asked", err and ac.code(out) == "waiting_for_person" and GOT == [], (out, GOT))
        answer(True); time.sleep(1)
        t.ok("Submit then sends it by itself", GOT == ["/done"], GOT)
        ac.agents("asksite", site=SITE, on=True, patience=30)

        # A script of the agent's own; then the page goes on without it.
        go(a, "p1", "/order")
        a.tool("evaluate", page="p1", js="document.getElementById('f').submit()")
        ac.until(asked, 4)
        t.ok("a script of the agent's own waits", len(asked()) == 1 and GOT == [], (asked(), GOT))
        a.tool("navigate", page="p1", url=f"{base}/elsewhere")
        t.ok("its page gone on: nothing asked, nothing sent", asked() == [] and GOT == [], (asked(), GOT))

        for path, where in (("/other-site", "localhost"), ("/window", None)):
            read = go(a, "p1", path)
            n, qs, got = held(a, "click", element=link(read))
            t.ok(f"{path}: waits" + (f", and says it goes to {where}" if where else ""),
                 len(qs) == 1 and got == [] and (not where or f"to {where}" in qs[0].get("said", "")), (qs, got))
            answer(True); said(a, "click", n); time.sleep(0.6)
            t.ok(f"{path}: Submit sends it once", GOT == ["/done"] and asked() == [], (GOT, asked()))
        read = go(a, "p1", "/moved-on")
        n, qs, got = held(a, "click", element=link(read))
        answer(True); said(a, "click", n)
        t.ok("sent on by the server: asked about once", GOT == ["/moved", "/done"] and asked() == [], (GOT, asked()))

        # Yours, with the page taken over: your own click on the link.
        go(a, "p1", "/order")
        a.tool("show_tab", page="p1", take_over=True)
        ac.agents("look", page="p1"); time.sleep(0.5)
        x, y = a.tool("evaluate", page="p1", js="(r => [r.x + r.width / 2, r.y + r.height / 2])"
                                                "(document.querySelector('a').getBoundingClientRect())")[0]["value"]
        ac.agents("watch", do2="take")
        ac.until(lambda: ac.agents().get("watch", {}).get("held") is True)
        GOT.clear()
        ac.agents("watch", do2="click", x=x, y=y); ac.until(lambda: GOT, 3); time.sleep(0.5)
        t.ok("yours, while you have the page, goes unasked", GOT == ["/done"] and asked() == [], (GOT, asked(), ac.agents().get("watch")))
        ac.agents("watch", do2="back")

        # The tab closed, and the agent gone, with a form waiting.
        out, _ = a.tool("open_tab", url=f"{base}/order")
        GOT.clear()
        n, qs, got = held(a, "evaluate", page=out["page"], js="document.getElementById('f').submit()"); said(a, "evaluate", n)
        t.ok("a second tab's waits", len(qs) == 1, qs)
        a.tool("close_tab", page=out["page"])
        t.ok("closed: nothing asked, nothing sent", asked() == [] and GOT == [], (asked(), GOT))
        out, _ = a.tool("open_tab", url=f"{base}/order")
        n, qs, got = held(a, "evaluate", page=out["page"], js="document.getElementById('f').submit()"); said(a, "evaluate", n)
        a.close(); ac.until(lambda: not asked(), 5); time.sleep(0.8)
        t.ok("the agent gone: nothing asked, nothing sent, and Lun still there", len(qs) == 1 and asked() == [] and GOT == [], (qs, asked(), GOT))
    finally:
        for c in clients: c.close()
        srv.shutdown(); srv.server_close()
        t.done(); sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
