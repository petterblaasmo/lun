#!/usr/bin/env python3
"""A saved login moves to the top of the list only once it was filled in, in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/accounts_used_first.py`. A
local sign-in on 127.0.0.1:8857 with three made-up accounts: a pick from a
list whose form the page has just hidden fills nothing and leaves the order
alone; a pick that fills puts that account first on the next visit, with its
password as it was; and an account forgotten stays forgotten. No window is
made or shown, and the accounts, in this world's own keychain items, are
forgotten at the end.
"""
import os
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("accounts-used")

PORT = 8857
USERS = ["one@example.test", "two@example.test", "three@example.test"]
PAGE = ('<!doctype html><title>Sign in</title><form id="f" action="/login" method="post">'
        '<label for="u">Email</label><input id="u" name="email" type="email">'
        '<label for="p">Password</label><input id="p" name="password" type="password"><button>Login</button></form>')


class H(BaseHTTPRequestHandler):
    def do_GET(self):
        body = PAGE.encode()
        self.send_response(200); self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)

    def log_message(self, *a): pass


def acc(**f): return sv.cmd({"do": "accounts", **f})


def main():
    t = sv.T()
    srv = ThreadingHTTPServer(("127.0.0.1", PORT), H)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    base = f"http://127.0.0.1:{PORT}"
    csv = f"{sv.SUPPORT}-seed.csv"
    try:
        sv.setup(); sv.launch()
        with open(csv, "w") as f:
            f.write("url,username,password\n" + "".join(f"{base}/,{u},made-up-{i}\n" for i, u in enumerate(USERS)))
        r = sv.cmd({"do": "import-file", "path": csv})
        t.ok("three made-up accounts in this world's keychain items", r.get("kept") == 3, r)
        acc(prove=False)

        def visit():
            tab = sv.sp("open", url=f"{base}/login")["resultID"]
            sv.sp("select", id=tab); time.sleep(1.2)
            sv.ev(tab, "document.getElementById('u').focus(); true"); time.sleep(1.0)
            return tab, acc()

        tab, r = visit()
        order = r.get("drawn", [])
        t.ok("all three under the box", sorted(order) == sorted(USERS), r)
        sv.ev(tab, "document.getElementById('f').style.display = 'none'; true")
        acc(pick=1); time.sleep(0.6)
        t.ok("a form the page has hidden takes nothing", sv.ev(tab, "!document.getElementById('p').value"))
        tab, r = visit()
        t.ok("and the order stays", r.get("drawn") == order, r)

        acc(pick=1); time.sleep(0.6)
        name = sv.ev(tab, "document.getElementById('u').value")
        right = f"made-up-{USERS.index(order[1])}"
        t.ok("a form there takes the pick", name == order[1] and sv.ev(tab, f"document.getElementById('p').value === '{right}'"), name)
        tab, r = visit()
        t.ok("and that account is first from then on", r.get("drawn", [])[:1] == [order[1]], r)
        acc(pick=0); time.sleep(0.6)
        t.ok("with its password as it was", sv.ev(tab, f"document.getElementById('p').value === '{right}'"))

        acc(forget=order[1])
        _, r = visit()
        t.ok("forgotten, it stays forgotten", sorted(r.get("drawn", [])) == sorted(u for u in USERS if u != order[1]), r)
    finally:
        try:
            t.ok("this world's made-up accounts forgotten", acc(forget=True).get("kept") == 0)
        except Exception as e:
            t.ok("this world's made-up accounts forgotten", False, e)
        if os.path.exists(csv): os.remove(csv)
        srv.shutdown(); srv.server_close()
        t.done(); sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
