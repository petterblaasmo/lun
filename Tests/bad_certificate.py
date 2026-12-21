#!/usr/bin/env python3
"""A site with no working HTTPS, and one with a certificate nobody vouches for (#1653).

Build first (`./build.sh`), then `/usr/bin/python3 Tests/bad_certificate.py`.
It runs build/Lun.app (a dev build) hidden, in a world of its own with
split_view.py's harness, and quits it; the world is removed afterwards.

Nothing reaches the real network. The whole internet here is this script's
proxy (Settings › Privacy › Proxy, set in the world's settings):

  - plain.test has no HTTPS at all: its https:// port answers in plain
    HTTP, so the handshake fails outright (NSURLErrorSecureConnectionFailed),
    as a home server's does;
  - bad.test and link.test's link target, bad2.test, answer https:// with a
    certificate of their own made for this run, which this Mac doesn't trust;
  - captive.apple.com answers "Success", as on any open network.

Checks:
  1. plain.test typed with no scheme falls back to http:// and loads
  2. https://plain.test typed, or linked to, still says it isn't secure:
     only the field's own guess falls back; http:// typed loads as asked
  3. bad.test typed with no scheme is asked about, never sent over http://
  4. Go Back leaves the page before, with no failure up, and the address
     typed again asks again
  5. a link, and a redirect, to a site with a bad certificate are asked about
  6. Continue Anyway loads the page across that certificate
"""
import json
import shutil
import ssl
import subprocess
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("bad-certificate")
work = Path(tempfile.mkdtemp(prefix="lun-badcert-"))

seen = []            # (kind, host, path): what the proxy was asked
seen_lock = threading.Lock()


def note(kind, host, path=""):
    with seen_lock:
        seen.append((kind, host, path))


def asked(kind=None, host=None):
    with seen_lock:
        return [r for r in seen if (kind is None or r[0] == kind) and (host is None or r[1] == host)]


def certificate(name):
    key, crt = str(work / f"{name}.key"), str(work / f"{name}.crt")
    subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", key, "-out", crt,
                    "-days", "1", "-subj", f"/CN={name}", "-addext", f"subjectAltName=DNS:{name}"],
                   check=True, capture_output=True)
    tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    tls.load_cert_chain(crt, key)
    return tls


TLS = {name: certificate(name) for name in ("bad.test", "bad2.test", "bad3.test")}
SUCCESS = b"<HTML><HEAD><TITLE>Success</TITLE></HEAD><BODY>Success</BODY></HTML>"


def reply(out, status, body=b"", headers=()):
    head = f"HTTP/1.1 {status}\r\nContent-Length: {len(body)}\r\nConnection: close\r\n"
    head += "".join(f"{k}: {v}\r\n" for k, v in headers)
    out.write(head.encode() + b"\r\n" + body)
    out.flush()


def read_request(rfile):
    line = rfile.readline(65537).decode("latin-1").strip()
    while True:
        h = rfile.readline(65537)
        if not h or h in (b"\r\n", b"\n"):
            break
    return line.split(" ")[1] if line.count(" ") >= 2 else ""


def page(title, extra=""):
    return f"<!doctype html><title>{title}</title><p>{title}{extra}".encode()


class Proxy(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_CONNECT(self):
        host, _, port = self.path.rpartition(":")
        self.send_response(200, "Connection established")
        self.end_headers()
        self.wfile.flush()
        if port != "443":
            self.plain(host, read_request(self.rfile), self.wfile)
        elif host in TLS:
            note("tls", host)
            try:
                inner = TLS[host].wrap_socket(self.connection, server_side=True)
            except (ssl.SSLError, OSError):
                self.close_connection = True
                return
            rfile, wfile = inner.makefile("rb"), inner.makefile("wb")
            path = read_request(rfile)
            note("through-tls", host, path)
            reply(wfile, "200 OK", page(f"{host} page"), [("Content-Type", "text/html")])
            inner.close()
        else:
            # No HTTPS here: the port speaks plain HTTP to a TLS hello.
            note("tls", host)
            try:
                self.connection.recv(4096)
                self.connection.sendall(b"HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
            except OSError:
                pass
        self.close_connection = True

    def do_GET(self):
        # A plain page asked of the proxy in absolute form, not tunnelled.
        rest = self.path.partition("://")[2]
        authority, _, path = rest.partition("/")
        self.plain(authority.split(":")[0], "/" + path, self.wfile)
        self.close_connection = True

    def plain(self, host, path, out):
        note("http", host, path)
        if host == "captive.apple.com":
            reply(out, "200 OK", SUCCESS, [("Content-Type", "text/html")])
        elif host == "link.test":
            reply(out, "200 OK", page("link page", "<a id=go href='https://bad2.test/'>go</a>"
                                      "<a id=plain href='https://plain.test/'>plain</a>"),
                  [("Content-Type", "text/html")])
        elif host == "hop.test":
            reply(out, "302 Found", headers=[("Location", "https://bad3.test/")])
        else:
            reply(out, "200 OK", page(f"{host} plain page"), [("Content-Type", "text/html")])

    def log_message(self, *a):
        pass


proxy = ThreadingHTTPServer(("127.0.0.1", 0), Proxy)
threading.Thread(target=proxy.serve_forever, daemon=True).start()


def use_proxy():
    value = {"mode": "http", "host": "127.0.0.1", "port": str(proxy.server_port), "username": ""}
    subprocess.run(["defaults", "write", sv.SUITE, "network.proxy", "-data", json.dumps(value).encode().hex()],
                   check=True)


def tabs():
    return sv.cmd({"do": "tabs"})["tabs"]


def tab(id):
    return next(t for t in tabs() if t["id"] == id)


def until(check, seconds):
    end = time.time() + seconds
    while time.time() < end:
        got = check()
        if got:
            return got
        time.sleep(0.2)
    return check()


def dialogs():
    return sv.cmd({"do": "probe"})["dialogs"]


def typed(text):
    """Typed into the field of a fresh tab and sent with Return; the tab it
    went to. Fresh, so nothing a check before left up is taken for its."""
    fresh = sv.cmd({"do": "open", "url": "http://link.test/"})["id"]
    sv.cmd({"do": "select", "id": fresh})
    settled(fresh)
    sv.cmd({"do": "field", "text": text, "go": True})
    time.sleep(0.5)
    return next(t["id"] for t in tabs() if t["active"])


def settled(id, seconds=15):
    return until(lambda: (lambda t: t if not t["loading"] and (t["failure"] or t["title"]) else None)(tab(id)),
                 seconds) or tab(id)


def main():
    t = sv.T()
    try:
        sv.setup(sidebar=True)
        use_proxy()
        sv.launch()
        start = sv.cmd({"do": "open", "url": "http://link.test/"})["id"]
        sv.cmd({"do": "select", "id": start})
        settled(start)

        # 1. No HTTPS at all, typed as a bare name: http:// instead.
        id = typed("plain.test")
        got = until(lambda: (lambda x: x if x["title"] == "plain.test plain page" else None)(tab(id)), 15) or tab(id)
        t.ok("plain.test typed bare falls back to http:// and loads",
             got["url"].startswith("http://plain.test") and not got["failure"], got)
        t.ok("https:// was tried first", asked("tls", "plain.test"), seen)

        # 2. Written with https://, taken at its word.
        id = typed("https://plain.test/")
        got = settled(id)
        t.ok("https://plain.test typed with its scheme says it isn't secure",
             got["failure"] == "The connection isn't secure." and got["url"].startswith("https://"),
             (got["failure"], got["failureCode"], got["url"]))

        # http:// written out is taken at its word, Try HTTPS first being off.
        id = typed("http://plain.test/")
        got = until(lambda: (lambda x: x if x["title"] == "plain.test plain page" else None)(tab(id)), 15) or tab(id)
        t.ok("http://plain.test typed with its scheme loads", got["url"].startswith("http://plain.test")
             and not got["failure"], got)

        # A link to https:// never falls back: only a typed guess does.
        id = typed("http://link.test/")
        settled(id)
        sv.cmd({"do": "eval", "id": id, "js": "document.getElementById('plain').click(); true"})
        got = until(lambda: (lambda x: x if x["failure"] else None)(tab(id)), 15) or tab(id)
        t.ok("a link to https://plain.test says it isn't secure, not over http://",
             got["failure"] == "The connection isn't secure." and got["url"].startswith("https://"),
             (got["failure"], got["url"]))

        # 3. A bad certificate typed bare: asked about, never http://.
        before = len(dialogs())
        id = typed("bad.test")
        until(lambda: len(dialogs()) > before, 15)
        time.sleep(1)
        got = tab(id)
        t.ok("bad.test typed bare is asked about", "bad.test can't prove who it is" in dialogs()[before:], dialogs())
        t.ok("and never sent over http://", not asked("http", "bad.test"), asked("http", "bad.test"))
        t.ok("and nothing crossed its certificate", not asked("through-tls", "bad.test"), seen)

        # 4. Go Back is a cancel: the tab stays on the page it was on, with
        # nothing put up, and the same address typed again asks again.
        t.ok("Go Back leaves the page before, with no failure", got["url"] == "http://link.test/" and not got["failure"],
             got)
        before = len(dialogs())
        sv.cmd({"do": "field", "text": "bad.test", "go": True})
        until(lambda: len(dialogs()) > before, 15)
        t.ok("typed again, it is asked again", "bad.test can't prove who it is" in dialogs()[before:],
             (dialogs()[before:], tab(id)))

        # 5. A link to a site with a bad certificate.
        start = typed("link.test")
        settled(start)
        before = len(dialogs())
        sv.cmd({"do": "eval", "id": start, "js": "document.getElementById('go').click(); true"})
        until(lambda: len(dialogs()) > before, 10)
        t.ok("a link to a bad certificate is asked about", "bad2.test can't prove who it is" in dialogs()[before:],
             (dialogs()[before:], tab(start)))

        # A redirect onto a site with a bad certificate.
        before = len(dialogs())
        id = typed("http://hop.test/")
        until(lambda: len(dialogs()) > before, 10)
        t.ok("a redirect to a bad certificate is asked about", "bad3.test can't prove who it is" in dialogs()[before:],
             (dialogs()[before:], tab(id)))

        # 6. Continue Anyway: the page, across its certificate.
        sv.cmd({"do": "agree", "title": "bad.test can't prove who it is"})
        id = typed("bad.test")
        got = until(lambda: (lambda x: x if x["title"] == "bad.test page" else None)(tab(id)), 15) or tab(id)
        t.ok("Continue Anyway loads the page", got["title"] == "bad.test page" and not got["failure"], got)
        t.ok("over https://, across its certificate", asked("through-tls", "bad.test") and got["url"].startswith("https://"),
             (asked("through-tls"), got["url"]))
    finally:
        sv.finish()
        subprocess.run(["defaults", "delete", sv.SUITE, "network.proxy"], capture_output=True)
        shutil.rmtree(work, ignore_errors=True)
    return t


if __name__ == "__main__":
    t = main()
    t.done()
    sys.exit(1 if t.failed else 0)
