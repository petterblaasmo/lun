#!/usr/bin/env python3
"""Wi-Fi that wants a sign-in says so, in place of "can't prove who it is" (#508).

Build first (`./build.sh`), then `python3 Tests/captive_portal.py`. It runs a
copy of build/Lun.app under a bundle id of its own, hidden, in a world of its
own with split_view.py's harness; the copy, its WebKit folders and the world
are removed afterwards. CAPTIVE_APP=<path to Lun.app> runs another build
instead (the one before the change, to see the checks fail).

Nothing reaches the real network, and nothing about this Mac's network is
changed. The whole internet here is this script's proxy (Settings › Privacy ›
Proxy, set in the world's settings), playing a café's gateway:

  - signed out, it answers every https site itself, with a certificate of its
    own made for this run, and sends every plain http page, Apple's
    captive.apple.com check included, to its sign-in page;
  - signed in, captive.apple.com answers "Success" as it does on any open
    network, while https still meets the gateway's certificate: a site whose
    certificate really is wrong, which must still be asked about.

Checks, in order:
  1. signed out, an https site shows "This Wi-Fi wants you to sign in" with
     the gateway's sign-in page, and no certificate question is asked
  2. Lun asked captive.apple.com, and only that, to find out
  3. the page itself was never let through: no request crossed the bad
     certificate
  4. the sign-in page it offers opens
  5. signed in, a site with a wrong certificate is asked about as before
  Both the sign-in and the question also from a link's small window.
"""
import json
import os
import shutil
import socket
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

sv.use("captive-portal")
BUNDLE = "com.lunbrowser.lun.captiveportal"
work = Path(tempfile.mkdtemp(prefix="lun-captive-"))

state = {"signed_in": False}
seen = []            # (kind, host, path): what the gateway was asked
seen_lock = threading.Lock()


def note(kind, host, path=""):
    with seen_lock:
        seen.append((kind, host, path))


def asked(kind=None, host=None):
    with seen_lock:
        return [r for r in seen if (kind is None or r[0] == kind) and (host is None or r[1] == host)]


# The gateway's own certificate, made for this run, for a name of its own.
key, crt = str(work / "gateway.key"), str(work / "gateway.crt")
subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", key, "-out", crt,
                "-days", "1", "-subj", "/CN=gateway.test"], check=True, capture_output=True)
tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
tls.load_cert_chain(crt, key)

LOGIN = "http://gateway.test/login"
LOGIN_PAGE = b"<!doctype html><title>Wi-Fi sign-in</title><p>Sign in to Fjord Cafe Wi-Fi"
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


class Gateway(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_CONNECT(self):
        host, _, port = self.path.rpartition(":")
        self.send_response(200, "Connection established")
        self.end_headers()
        self.wfile.flush()
        if port == "443":
            note("tls", host)
            # The gateway answers for every site, with its own certificate.
            try:
                inner = tls.wrap_socket(self.connection, server_side=True)
            except (ssl.SSLError, OSError):
                self.close_connection = True
                return
            rfile, wfile = inner.makefile("rb"), inner.makefile("wb")
            path = read_request(rfile)
            note("through-tls", host, path)
            reply(wfile, "302 Found", headers=[("Location", LOGIN)])
            inner.close()
        else:
            self.plain(host, read_request(self.rfile))
        self.close_connection = True

    def do_GET(self):
        # A plain page asked of the proxy in absolute form, not tunnelled.
        rest = self.path.partition("://")[2]
        authority, _, path = rest.partition("/")
        self.plain(authority.split(":")[0], "/" + path)
        self.close_connection = True

    def plain(self, host, path):
        note("http", host, path)
        if host == "captive.apple.com" and state["signed_in"]:
            reply(self.wfile, "200 OK", SUCCESS, [("Content-Type", "text/html")])
        elif host == "gateway.test":
            reply(self.wfile, "200 OK", LOGIN_PAGE, [("Content-Type", "text/html")])
        else:
            reply(self.wfile, "302 Found", headers=[("Location", LOGIN)])

    def log_message(self, *a):
        pass


gateway = ThreadingHTTPServer(("127.0.0.1", 0), Gateway)
threading.Thread(target=gateway.serve_forever, daemon=True).start()


def probe_copy():
    app = work / "Lun.app"
    source = os.environ.get("CAPTIVE_APP") or str(Path(sv.ROOT, "build", "Lun.app"))
    shutil.copytree(source, app, symlinks=True)
    subprocess.run(["/usr/libexec/PlistBuddy", "-c", f"Set :CFBundleIdentifier {BUNDLE}",
                    str(app / "Contents/Info.plist")], check=True)
    (app / "Contents/embedded.provisionprofile").unlink(missing_ok=True)
    subprocess.run(["codesign", "-f", "-s", "-", "--entitlements", str(Path(sv.ROOT, "Search.entitlements")),
                    "--deep", str(app)], check=True, capture_output=True)
    return str(app)


def use_gateway():
    value = {"mode": "http", "host": "127.0.0.1", "port": str(gateway.server_port), "username": ""}
    subprocess.run(["defaults", "write", sv.SUITE, "network.proxy", "-data", json.dumps(value).encode().hex()],
                   check=True)


def tab(id):
    return next(t for t in sv.cmd({"do": "tabs"})["tabs"] if t["id"] == id)


def until(check, seconds):
    end = time.time() + seconds
    while time.time() < end:
        got = check()
        if got:
            return got
        time.sleep(0.2)
    return check()


def front(url):
    id = sv.cmd({"do": "open", "url": url})["id"]
    sv.cmd({"do": "select", "id": id})
    return id


def dialogs():
    return sv.cmd({"do": "probe"})["dialogs"]


def main():
    t = sv.T()
    sv.APP = probe_copy()
    try:
        sv.setup(sidebar=True)
        use_gateway()
        sv.launch()

        # 1. Signed out: the sign-in, not the certificate question.
        id = front("https://news.test/")
        failed = until(lambda: tab(id) if tab(id)["failure"] else None, 15) or tab(id)
        t.ok("signed out, an https site doesn't load", failed["failure"] != "", failed)
        t.ok("and no certificate question is asked",
             not any("prove who it is" in d for d in dialogs()), dialogs())
        t.ok("it says the Wi-Fi wants a sign-in, at the gateway's page",
             failed.get("wifiSignIn") == LOGIN, failed.get("wifiSignIn"))

        # 2. What it asked to find out.
        t.ok("Lun asked captive.apple.com's check page",
             any(p == "/hotspot-detect.html" for _, _, p in asked("http", "captive.apple.com")), seen)
        t.ok("and nothing else over plain http",
             not [r for r in asked("http") if r[1] not in ("captive.apple.com", "gateway.test")], seen)

        # 3. The bad certificate was never let through.
        t.ok("no request crossed the gateway's certificate", not asked("through-tls"), asked("through-tls"))

        # 4. The sign-in page it offers opens.
        login = front(failed.get("wifiSignIn") or LOGIN)
        page = until(lambda: tab(login) if tab(login)["title"] == "Wi-Fi sign-in" else None, 10) or tab(login)
        t.ok("the sign-in page opens", page["title"] == "Wi-Fi sign-in", page)

        # The same site in a small window: the sign-in there too.
        little = lambda what: sv.cmd({"do": "little", "what": what})
        little("https://news.test/")
        got = until(lambda: little("state") if any(little("state")["signIns"]) else None, 15) or little("state")
        t.ok("in a small window too, it says the Wi-Fi wants a sign-in", got["signIns"] == [LOGIN], (got["signIns"], got["failures"]))
        little("close")

        # 5. Signed in: a wrong certificate is a wrong certificate again.
        state["signed_in"] = True
        # Past the moment one answer is shared between tabs failing together.
        time.sleep(3)
        before = len(dialogs())
        id = front("https://bad.test/")
        until(lambda: len(dialogs()) > before, 15)
        t.ok("signed in, a site with a wrong certificate is asked about as before",
             "bad.test can't prove who it is" in dialogs()[before:], dialogs())
        t.ok("and says nothing of a sign-in", not tab(id).get("wifiSignIn"), tab(id))
        t.ok("and nothing crossed its certificate", not asked("through-tls"), asked("through-tls"))
        # And in a small window, which failed as not secure with no way on.
        before = len(dialogs())
        little("https://bad-little.test/")
        until(lambda: len(dialogs()) > before, 15)
        t.ok("in a small window too, it is asked about", "bad-little.test can't prove who it is" in dialogs()[before:],
             (dialogs()[before:], little("state")["failures"]))
    finally:
        sv.finish()
        for kind in ("WebKit", "Caches", "HTTPStorages"):
            shutil.rmtree(Path.home() / "Library" / kind / BUNDLE, ignore_errors=True)
        subprocess.run(["defaults", "delete", sv.SUITE, "network.proxy"], capture_output=True)
        shutil.rmtree(work, ignore_errors=True)
    return t


if __name__ == "__main__":
    t = main()
    t.done()
    sys.exit(1 if t.failed else 0)
