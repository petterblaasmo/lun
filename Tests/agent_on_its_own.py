#!/usr/bin/env python3
"""A coding agent past a sign-in page without you (AgentSignIn).

Build first (`./build.sh`), then `python3 Tests/agent_on_its_own.py`. Started
hidden, in a world of its own. A made-up site answers with a sign-in page
unless its cookie is there. Signed in in the second space only, by a cookie
whose name says little, with the first space the likelier one: the agent's
tab comes to the sign-in page there and is opened in the second instead.
Signed in nowhere: told to use sign_in, which fills the password kept in this
world's own keychain items, and the password is in nothing the agent is
answered, also where the page writes it out. Never into a headless tab, or
for another host, and several accounts are asked about.
"""
import json
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, quote

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402
import agent_control as ac  # noqa: E402

sv.use("agent-on-its-own")
ac.AGENT_SOCK = f"{sv.SUPPORT}/Agent/agent.sock"
from agent_control import Client, agents, code, until  # noqa: E402

t = sv.T()
SECRET = "made-up pass/42"

LOGIN = """<!doctype html><title>Sign in</title><h1>Welcome back</h1>
<form method=post action="/enter"><label>Email <input name=email type=email autocomplete=username></label>
<label>Password <input id=pw name=password type=password autocomplete=current-password></label>
<button type=button onclick="document.getElementById('pw').type='text'">Show password</button>
<button>Sign in</button></form>"""
FIRST = """<!doctype html><title>Sign in</title><h1>Your email first</h1>
<form action="/app"><label>Email <input name=email type=email autocomplete=username></label><button>Next</button></form>"""


class Page(BaseHTTPRequestHandler):
    def give(self, body, status=200, **headers):
        data = body.encode()
        self.send_response(status)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        for name, value in headers.items():
            self.send_header(name.replace("_", "-"), value)
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        path = self.path.split("?")[0]
        if path == "/app":
            inside = "sess_x=" in (self.headers.get("Cookie") or "")
            return self.give("<!doctype html><title>Invoices</title><h1>Your invoices</h1>" if inside else LOGIN)
        if path == "/let-in":
            return self.give("<!doctype html><title>in</title>", Set_Cookie="sess_x=abcdefgh12345678; Path=/; Max-Age=86400; HttpOnly")
        if path == "/first":
            return self.give(FIRST)
        self.give("<!doctype html><title>page</title><p>nothing to sign in to</p>")

    def do_POST(self):
        sent = parse_qs(self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode())
        ok = sent.get("password") == [SECRET] and sent.get("email") == ["ada@example.com"]
        # Writes the password out, as no page should.
        self.give(f"<!doctype html><title>in</title><h1>{'Signed in' if ok else 'Wrong'}</h1><p>It was {SECRET}</p>"
                  f"<a href='/back?p={quote(SECRET, safe='')}'>Back</a>")

    def log_message(self, *a):
        pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), Page)
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{srv.server_port}"


def connect():
    c = Client("claude-code")
    threading.Thread(target=lambda: (until(lambda: agents().get("state") == "asking", 20), agents("allow")),
                     daemon=True).start()
    return c


def handle(out, *words):
    """The handle on the outline's line that holds the words."""
    text = out.get("outline") or out.get("changed") or ""
    line = next((li for li in text.splitlines() if all(w in li for w in words)), "")
    return next((w.strip("[]()") for w in line.replace("[", " [").split() if w.strip("[]()").startswith("p") and ".e" in w), "")


def main():
    a = None
    said = []
    try:
        sv.setup(agents=True, sidebar=True, **{"tabs.groups": False})
        sv.launch()
        other = BASE.replace("127.0.0.1", "localhost")
        sv.loaded(sv.sp("open", url=f"{other}/mine")["resultID"])
        first = sv.sp("state")["spaceID"]
        sv.cmd({"do": "space", "action": "new", "name": "Second", "fresh": True})
        time.sleep(1)
        opened = sv.sp("open", url=f"{BASE}/let-in")["resultID"]
        sv.loaded(opened)
        sv.ev(opened, f"location.href = '{other}/elsewhere'; 1")
        time.sleep(1)
        sv.sp("space", spaceAction="go", spaceID=first)
        time.sleep(1)
        # The first is likelier: open there, and with a cookie that says more.
        mine = sv.sp("open", url=f"{BASE}/app/x")["resultID"]
        sv.loaded(mine)
        sv.ev(mine, "document.cookie = 'user_token=abcdefgh12345678; path=/; max-age=86400'")

        a = connect()
        tool = a.tool

        def call(*args, **kw):
            out, err = tool(*args, **kw)
            said.append(json.dumps(out, ensure_ascii=False))
            return out, err

        known, _ = call("list_spaces", url=f"{BASE}/app")
        home = known["spaces"][0]["space"]
        t.ok("the space on screen is the likelier one", [s["space"] for s in known["spaces"] if s.get("likeliest")] == [home], known)
        got, err = call("open_tab", url=f"{BASE}/app", live=True, account="x@example.com")
        t.ok("a sign-in page there: opened in the space signed in to it", not err and got.get("space") == "Second"
             and "invoices" in json.dumps(got), got)
        t.ok("…said why, and not as a sign-in page", "sign-in page" in str(got.get("spaceWhy")) and "signIn" not in got, got)
        tabs, _ = call("list_tabs")
        t.ok("…the one that wanted a sign-in closed", sum("/app" in x["url"] for x in tabs.get("tabs", [])) == 1, tabs)
        call("close_tab", page=got.get("page", ""))

        got, err = call("open_tab", url=f"{BASE}/app", space=home)
        t.ok("a space it named is never left for another", not err and got.get("space") == home and got.get("signIn") is True, got)
        t.ok("…nothing saved: what to try, the person last", "show_tab" in str(got.get("signInHint")), got)
        page = got.get("page", "")
        out, err = call("sign_in", page=page)
        t.ok("sign_in with nothing saved: no_password", err and code(out) == "no_password", out)

        sv.cmd({"do": "accounts", "save": "127.0.0.1", "user": "ada@example.com", "password": SECRET})
        sv.cmd({"do": "accounts", "save": "example.com", "user": "eve@example.com", "password": "another one"})
        got, err = call("navigate", page=page, url=f"{BASE}/app")
        t.ok("one saved: told to use sign_in", "sign_in" in str(got.get("signInHint")), got)
        out, err = call("sign_in", page=page)
        t.ok("sign_in: name and password filled, and for which account", not err and out.get("account") == "ada@example.com"
             and out.get("filled") == "name and password", out)
        seen, _ = call("outline_page", page=page)
        show = handle(seen, "Show password")
        call("click", element=show)
        read, _ = call("read_page", page=page, full=True)
        t.ok("shown by the page's own button, it is still not read", SECRET not in json.dumps(read), read)
        seen, _ = call("outline_page", page=page)
        button = next((handle({"outline": li}, "Sign in") for li in seen.get("outline", "").splitlines()
                       if "button" in li and '"Sign in"' in li), "")
        out, err = call("click", element=button)
        t.ok("its own click signs in", not err and "Signed in" in json.dumps(out), (button, out))
        call("read_page", page=page, full=True)
        call("list_tabs")
        whole = "\n".join(said)
        t.ok("the password is in nothing it was answered", SECRET not in whole and quote(SECRET, safe="") not in whole
             and "••••" in whole, [s for s in said if SECRET in s or quote(SECRET, safe="") in s])

        call("navigate", page=page, url=f"{BASE}/first")
        out, err = call("sign_in", page=page)
        t.ok("a first step: the name alone, and to call again", not err and out.get("filled") == "name" and "again" in str(out.get("next")), out)
        call("navigate", page=page, url=f"{BASE}/plain")
        out, err = call("sign_in", page=page)
        t.ok("no sign-in on the page: said", err and code(out) == "no_sign_in", out)

        sv.cmd({"do": "accounts", "save": "127.0.0.1", "user": "grace@example.com", "password": "yet another"})
        call("navigate", page=page, url=f"{BASE}/app")
        out, err = call("sign_in", page=page)
        t.ok("two saved: asked which, by name, only this host's", err and code(out) == "which_account"
             and "grace@example.com" in str(out) and "eve" not in str(out), out)
        out, err = call("sign_in", page=page, account="ada")
        t.ok("…and the one it names", not err and out.get("account") == "ada@example.com", out)

        sv.cmd({"do": "accounts", "prove": True})
        sv.cmd({"do": "ui", "confirm": False})
        call("navigate", page=page, url=f"{BASE}/app")
        out, err = call("sign_in", page=page, account="ada")
        t.ok("Touch ID asked for and refused: nothing filled", err and code(out) == "declined", out)
        sv.cmd({"do": "accounts", "prove": False})

        got, err = call("open_tab", url=f"{BASE}/app")
        t.ok("headless: told to open it live", not err and "live: true" in str(got.get("signInHint")), got)
        out, err = call("sign_in", page=got.get("page", ""))
        t.ok("…and no password is filled there", err and code(out) == "not_live", out)
        got, err = call("open_tab", url=f"{other}/app", space=home)
        out, err = call("sign_in", page=got.get("page", ""))
        t.ok("nor on another address of this Mac", err and code(out) == "no_password", out)
        a.tool("disconnect")
        a.close()
        until(lambda: not agents().get("connected"), 10)

        # Remembered from before agents could use passwords: asked once more,
        # rather than let in and told there are none.
        _, launcher, requirement = ac.make_launcher()
        st = agents("trust", client="Claude Code", requirement=requirement, dev=True, old=True)
        if not st.get("usable"):
            print("  SKIP remembered from before: this build has nowhere safe to keep an agent")
            return
        time.sleep(11)
        a = Client("claude-code", via=launcher)
        a.send("tools/call", {"name": "list_tabs", "arguments": {}})
        t.ok("remembered from before: asked about once more", until(lambda: agents().get("state") == "asking", 10), agents())
        t.ok("…with the dev servers ticked as they were", agents().get("wantsDevServers") is True, agents())
        agents("allow")
    finally:
        try:
            sv.cmd({"do": "accounts", "forget": True})
        except Exception:
            pass
        if a:
            a.close()
        sv.finish()
        t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
