#!/usr/bin/env python3
"""The accounts under a sign-in's name box narrow as you type, and a password
never leaves the page for it (#1566), in a hidden probe.

Build first (`./build.sh`), then
`/usr/bin/python3 Tests/accounts_narrow_typing.py`. The split suite's
harness: no window made or shown, everything removed afterwards.

Keys reach the page as real key events (bench `key`), so it takes them for a
person's, which a test of the script alone can't send. Made-up accounts are
kept for local pages on 127.0.0.1:8861 in this world's own keychain items,
and forgotten at the end.

The name box: only the accounts whose name starts with what is typed stay, ⌫
brings them back, and with none left nothing is drawn. Then every box a
password may be typed in: hidden, shown with its eye, a name step's box the
page makes the password step's (before, or on the very first letter), and one
in clear from the start. The bench's `typed` stays empty there. The passwords
use only q, z, j and 3, which no account's name has, so a single character
let through would show.

LUN_PICTURES keeps a picture of the list before and after typing, light and
dark. NARROW_BEFORE=1 takes only those, for a build without the narrowing.
"""
import os
import sys
import threading
import time
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("accounts-narrow")

PORT = 8861
BASE = f"http://127.0.0.1:{PORT}"
USERS = ["anna.berg@example.com", "Anton@example.com", "émile@example.com", "nora@example.com"]
SECRET = "qzj3qzj3"
PICTURES = os.environ.get("LUN_PICTURES")
BEFORE = os.environ.get("NARROW_BEFORE") == "1"


def step(box, script=""):
    return (f'<!doctype html><title>sign in</title><form action="/done" method="post">{box}<button>Sign in</button></form>'
            f"<script>var box = document.getElementById('box'); {script}</script>")


NAME = '<input id="box" name="identifier" type="text" autocomplete="username" placeholder="Email">'
PAGES = {
    "/login": """<!doctype html><title>Sign in</title><meta name="color-scheme" content="light dark">
<style>body{margin:0;font:14px -apple-system;background:light-dark(#f6f5f2,#1d1d1f);color:light-dark(#222,#eee)}
main{width:340px;margin:0 auto;padding-top:96px}h1{font-size:22px;margin:0 0 20px}label{display:block;margin:0 0 14px}
input{display:block;box-sizing:border-box;width:100%;height:38px;margin-top:6px;padding:0 10px;font:14px -apple-system;
border:1px solid light-dark(#ccc,#555);border-radius:8px;background:light-dark(#fff,#2a2a2c);color:inherit;outline:none}
button{width:100%;height:38px;margin-top:56px;border:0;border-radius:8px;background:light-dark(#222,#eee);color:light-dark(#fff,#222);font:600 14px -apple-system}</style>
<main><h1>Sign in to Fjord Mail</h1><form action="/done" method="post">
<label>Email<input id="box" name="email" type="email" autocomplete="username"></label>
<label>Password<input id="pass" name="password" type="password" autocomplete="current-password"></label>
<button>Sign in</button></form></main>""",
    "/step": step(NAME),
    "/clear": step('<input id="box" name="login_password" type="text" placeholder="Password">'),
    # The page's own listener, which runs after Lun's, makes the box the
    # password's as the first letter lands.
    "/late-type": step(NAME, "box.addEventListener('input', function () { box.type = 'password'; });"),
    "/late-dots": step(NAME, "box.addEventListener('input', function () { box.style.webkitTextSecurity = 'disc'; });"),
    # A sign-in in a frame of the page's own.
    "/portal": '<!doctype html><title>portal</title><iframe src="/step" width="500" height="300" style="margin:40px"></iframe>',
}


class H(BaseHTTPRequestHandler):
    def do_GET(self):
        body = PAGES.get(self.path, "<!doctype html><title>done</title>").encode()
        self.send_response(200); self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)

    def log_message(self, *a): pass


def acc(**f): return sv.cmd({"do": "accounts", **f})


def open_page(path):
    tab = sv.sp("open", url=f"{BASE}{path}")["resultID"]
    sv.sp("select", id=tab); time.sleep(1.2)
    return tab


def focus(tab, box, inside="document"):
    sv.ev(tab, f"{inside}.activeElement && {inside}.activeElement.blur(); true"); time.sleep(0.4)
    sv.ev(tab, f"{inside}.getElementById('{box}').focus(); true"); time.sleep(0.8)
    return acc()


def key(tab, text):
    sv.cmd({"do": "key", "id": tab, "text": text}); time.sleep(0.4)
    return acc()


def backspace(tab):
    sv.cmd({"do": "key", "id": tab, "text": "\x7f", "code": 51}); time.sleep(0.4)
    return acc()


def drawn(r): return sorted(r.get("drawn", []))


def quiet(t, what, r):
    """Nothing of the password said: no text, and either no list or every
    account still in it."""
    t.ok(f"{what}: nothing said", r.get("typed", "") == "", r)
    t.ok(f"{what}: nothing narrowed", not r.get("shown") or drawn(r) == sorted(USERS), r)


def value(tab, box): return sv.ev(tab, f"document.getElementById('{box}').value")


def picture(name):
    for look in ("light", "dark"):
        sv.cmd({"do": "ui", "look": look}); time.sleep(0.8)
        sv.cmd({"do": "layershot", "path": f"{PICTURES}/{name}-{look}", "frames": 1, "wide": True, "stage": True})


def pictures():
    os.makedirs(PICTURES, exist_ok=True)
    sv.cmd({"do": "resize", "width": 900, "height": 600, "steps": 1})
    tab = open_page("/login")
    focus(tab, "box"); picture("empty")
    key(tab, "an"); picture("typed")


def names(t):
    a = open_page("/login")
    r = focus(a, "box")
    t.ok("the name box: every account", drawn(r) == sorted(USERS), r)
    r = key(a, "an")
    t.ok("'an': the two that start with it, whatever the case", r.get("typed") == "an" and drawn(r) == sorted(USERS[:2]), r)
    r = key(a, "t")
    t.ok("'ant': one", drawn(r) == ["Anton@example.com"], r)
    r = key(a, "x")
    t.ok("'antx': none, and nothing drawn", r.get("shown") and r.get("drawn") == [], r)
    r = backspace(a)
    t.ok("⌫: back", drawn(r) == ["Anton@example.com"], r)
    for _ in range(3): r = backspace(a)
    t.ok("emptied: every account again", r.get("typed") == "" and drawn(r) == sorted(USERS), r)
    r = key(a, "emi")
    t.ok("'emi': émile, whatever the accents", drawn(r) == ["émile@example.com"], r)
    r = acc(pick=r["rows"].index({"login": "émile@example.com"})); time.sleep(0.6)
    t.ok("picked: the form filled with that account",
         value(a, "box") == "émile@example.com" and value(a, "pass") == "made-up", value(a, "box"))

    p = open_page("/portal")
    r = focus(p, "box", "document.querySelector('iframe').contentDocument")
    t.ok("in the page's own frame: every account", drawn(r) == sorted(USERS), r)
    r = key(p, "no")
    t.ok("in the page's own frame: 'no' leaves nora", drawn(r) == ["nora@example.com"], r)


def secrets(t):
    a = open_page("/login")
    r = focus(a, "pass")
    t.ok("the password box: every account", drawn(r) == sorted(USERS), r)
    quiet(t, "the password box, typed in", key(a, SECRET))
    t.ok("the keys did reach it", value(a, "pass") == SECRET, value(a, "pass"))
    sv.ev(a, "document.getElementById('pass').type = 'text'; true"); time.sleep(0.3)
    quiet(t, "shown with its eye, typed in", key(a, "qz"))
    focus(a, "pass")
    quiet(t, "shown, the caret back in it, typed in", key(a, "j3"))

    b = open_page("/step")
    focus(b, "box")
    r = key(b, "an")
    t.ok("the name step narrows", r.get("typed") == "an" and drawn(r) == sorted(USERS[:2]), r)
    sv.ev(b, "box.value = ''; box.type = 'password'; true"); time.sleep(0.3)
    quiet(t, "the same box, now the password step's, typed in", key(b, SECRET))
    t.ok("the keys did reach that too", value(b, "box") == SECRET, value(b, "box"))
    sv.ev(b, "box.type = 'text'; true"); time.sleep(0.3)
    quiet(t, "the same box, shown, typed in", key(b, "qz"))

    for path, what in [("/clear", "a password box in clear from the start"),
                       ("/late-type", "a box made a password's on the first letter"),
                       ("/late-dots", "a box dotted on the first letter")]:
        c = open_page(path)
        focus(c, "box")
        quiet(t, f"{what}, typed in", key(c, SECRET))
        t.ok(f"{what}: the keys reached it", value(c, "box") == SECRET, value(c, "box"))


def main():
    t = sv.T()
    srv = ThreadingHTTPServer(("127.0.0.1", PORT), H)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    csv = f"{sv.SUPPORT}-seed.csv"
    try:
        sv.setup(); sv.launch()
        with open(csv, "w") as f:
            f.write("url,username,password\n" + "".join(f"{BASE}/,{user},made-up\n" for user in USERS))
        r = sv.cmd({"do": "import-file", "path": csv})
        t.ok("made-up accounts in this world's keychain items", r.get("kept") == len(USERS), r)
        if PICTURES: pictures()
        if not BEFORE:
            names(t)
            secrets(t)
    finally:
        if os.path.exists(csv): os.remove(csv)
        try:
            t.ok("the made-up accounts forgotten", acc(forget=True).get("kept") == 0)
        except (OSError, RuntimeError) as e:
            t.ok("the made-up accounts forgotten", False, e)
        srv.shutdown(); srv.server_close()
        t.done(); sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
