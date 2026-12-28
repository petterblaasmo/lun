#!/usr/bin/env python3
"""A site that asks for a name and a password before it shows anything, and
its Remember (HTTPAuthentication.swift).

Build first (`./build.sh`), then `/usr/bin/python3 Tests/site_sign_in.py`.
It runs build/Lun.app (a dev build) hidden, in a world of its own with
split_view.py's harness, and quits it; the world is removed afterwards, and
what it kept in the keychain, under this world's own label, with it.

Nothing reaches the real network. One server here is every site: it answers
on this Mac's own names, and as the proxy for staging.test (Settings ›
Privacy › Proxy, set in the world's settings). The name and the password are
made up.

Checks:
  1. asked, typed and sent: the page loads, and the sign-in is kept
  2. after a relaunch the boxes are filled, and nothing is sent by itself
  3. Sign In alone sends what was filled
  4. a no to Touch ID leaves the password's box empty
  5. over plain http to another machine it says so, Remember unticked
  6. a picture from another server asks nothing and is sent nothing; a
     private tab asks, with nothing filled and no Remember
"""
import base64
import json
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("site-sign-in")
NAME, PASSWORD = "ada", "made-up-words"
WANTED = "Basic " + base64.b64encode(f"{NAME}:{PASSWORD}".encode()).decode()

sent = []            # (host, path, whether it was the right one): every sign-in sent
sent_lock = threading.Lock()


class Site(BaseHTTPRequestHandler):
    def do_CONNECT(self):
        # As a proxy: WebKit asks for a way through for plain http too. What
        # comes through it is asked of this same server.
        way = self.path == "staging.test:80"
        self.send_response(200 if way else 502)
        self.end_headers()
        self.close_connection = not way

    def do_GET(self):
        # Asked as a proxy, the address is whole; asked as a site, only its path.
        host, path = self.headers.get("Host", "").split(":")[0], self.path
        if "://" in path:
            path = "/" + path.partition("://")[2].partition("/")[2]
        given = self.headers.get("Authorization")
        if given is not None:
            with sent_lock:
                sent.append((host, path, given == WANTED))
        if path.startswith("/in") and given != WANTED:
            self.answer(401, b"", {"WWW-Authenticate": 'Basic realm="Fjord staging"'})
        elif path == "/picture":
            port = self.server.server_port
            self.answer(200, f"<!doctype html><title>picture</title><img src='http://localhost:{port}/in/a.png'>".encode())
        else:
            self.answer(200, f"<!doctype html><title>{path.strip('/')} page</title><p>made up".encode())

    def answer(self, status, body, headers=None):
        self.send_response(status)
        for name, value in {"Content-Type": "text/html", "Content-Length": str(len(body)), **(headers or {})}.items():
            self.send_header(name, value)
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


site = ThreadingHTTPServer(("127.0.0.1", 0), Site)
threading.Thread(target=site.serve_forever, daemon=True).start()
PORT = site.server_port


def use_proxy():
    value = {"mode": "http", "host": "127.0.0.1", "port": str(PORT), "username": ""}
    subprocess.run(["defaults", "write", sv.SUITE, "network.proxy", "-data", json.dumps(value).encode().hex()],
                   check=True)


def until(check, seconds=15):
    end = time.time() + seconds
    while time.time() < end:
        got = check()
        if got:
            return got
        time.sleep(0.2)
    return check()


def dialogs():
    return sv.cmd({"do": "probe"})["dialogs"]


def title(id):
    return next((t["title"] for t in sv.cmd({"do": "tabs"})["tabs"] if t["id"] == id), "")


def visit(url, wait=15, **more):
    """A tab of its own in front, and the question it put up, if it did."""
    before = len(dialogs())
    id = sv.cmd({"do": "open", "url": "about:blank", **more})["id"]
    sv.cmd({"do": "select", "id": id})
    sv.cmd({"do": "go", "id": id, "url": url})
    until(lambda: len(dialogs()) > before, wait)
    time.sleep(0.5)
    return id, dialogs()[before:], sv.cmd({"do": "question"}) if len(dialogs()) > before else {}


def again():
    """Quit and started: WebKit keeps a sign-in for as long as the app runs."""
    sv.quit()
    sv.launch()
    sv.cmd({"do": "accounts", "proofAge": 0})
    with sent_lock:
        sent.clear()


def forget():
    try:
        sv.cmd({"do": "accounts", "forget": True})
    except Exception:
        pass
    # Were it to have gone before that: by this world's own label.
    for _ in range(20):
        if subprocess.run(["security", "delete-internet-password", "-l", f"Lun ({sv.W}) HTTP"], capture_output=True).returncode:
            break


def main():
    t = sv.T()
    mine = f"http://127.0.0.1:{PORT}/in"
    asks = "127.0.0.1 asks you to sign in"
    try:
        sv.setup(sidebar=True)
        use_proxy()
        sv.launch()
        # As it always is in Lun; a world of its own starts without.
        sv.cmd({"do": "accounts", "prove": True})
        sv.cmd({"do": "ui", "confirm": True})

        # 1. Typed once, and kept.
        sv.cmd({"do": "agree", "title": asks, "texts": [NAME, PASSWORD]})
        id, asked, question = visit(mine)
        t.ok("it asks", asked == [asks], asked)
        t.ok("Remember is there, and ticked", question.get("check") == "Remember this sign-in" and question.get("checked"), question)
        t.ok("this Mac's own server isn't called insecure", "on the way" not in question.get("detail", ""), question)
        t.ok("Sign In loads the page", until(lambda: title(id) == "in page"), title(id))
        t.ok("the sign-in is kept", sv.cmd({"do": "accounts"})["users"] == [NAME], sv.cmd({"do": "accounts"}))

        # 2. A new run: filled, and left to the person.
        again()
        sv.cmd({"do": "ui", "confirm": True})
        id, asked, question = visit(mine)
        t.ok("after a relaunch both boxes are filled", question.get("filled") == [True, True], question)
        t.ok("and nothing was sent", not sent, sent)
        t.ok("cancelled, the page stays shut", title(id) != "in page", title(id))

        # 3. Sign In, with nothing typed.
        sv.cmd({"do": "agree", "title": asks})
        id, asked, question = visit(mine)
        t.ok("Sign In sends what was filled", until(lambda: title(id) == "in page") and sent and all(right for _, _, right in sent), sent)
        t.ok("still one kept", sv.cmd({"do": "accounts"})["users"] == [NAME], sv.cmd({"do": "accounts"}))

        # 4. Touch ID says no.
        again()
        sv.cmd({"do": "ui", "confirm": False})
        _, _, question = visit(mine)
        t.ok("a no to Touch ID fills the name alone", question.get("filled") == [True, False], question)
        sv.cmd({"do": "ui", "confirm": True})

        # 5. Plain http, to another machine.
        _, asked, question = visit("http://staging.test/in")
        t.ok("staging.test asks", asked == ["staging.test asks you to sign in"], asked)
        t.ok("it says it can be read on the way", "can be read on the way" in question.get("detail", ""), question)
        t.ok("and Remember starts unticked", question.get("check") and question.get("checked") is False, question)

        # 6. Another server's picture, and a private tab.
        id, asked, _ = visit(f"http://127.0.0.1:{PORT}/picture", wait=2)
        t.ok("a picture from localhost asks nothing", title(id) == "picture" and not asked, asked)
        t.ok("and is sent nothing", not [s for s in sent if s[0] == "localhost"], sent)
        _, asked, question = visit(mine, private=True)
        t.ok("a private tab asks", asked == [asks], asked)
        t.ok("with nothing filled and no Remember there either",
             question.get("filled") == [False, False] and not question.get("check"), question)
    finally:
        forget()
        sv.finish()
        subprocess.run(["defaults", "delete", sv.SUITE, "network.proxy"], capture_output=True)
    return t


if __name__ == "__main__":
    t = main()
    t.done()
    sys.exit(1 if t.failed else 0)
