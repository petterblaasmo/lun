#!/usr/bin/env python3
"""A sign-in in a frame of another origin on the page's own site (#1364), in
a hidden probe: App Store Connect's page puts Apple's sign-in from
idmsa.apple.com in a frame. Here the page is https://127.0.0.1:A and the
frame https://127.0.0.1:B (same host, another port: another origin, the same
site), with a certificate made for the run (loopback is taken on trust).

A made-up password is kept for 127.0.0.1 in this world's own keychain items
(its label, never the real browser's) and forgotten at the end. The caret
put in the frame's password box hangs the list from it, placed on the page;
a pick fills the frame's box, which says what it holds to the page by
postMessage. The list is read and picked through the bench's `accounts`; no
window is made or shown.

Build first (`./build.sh`), then hold the shared probe lock (keychain):
`lockf -t 900 /private/tmp/claude-501/search-probe.lock /usr/bin/python3 Tests/sign_in_frame.py`.
"""
import json
import ssl
import subprocess
import sys
import tempfile
import threading
import time
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("sign-in-frame")

GOOD = "FRAMEPW7"

LOGIN = """<!doctype html><title>login</title>
<form id="f"><input id="user" name="user" autocomplete="username">
<input id="pw" name="password" type="password" autocomplete="current-password">
<button type="submit">Sign in</button></form>
<script>
document.getElementById('f').addEventListener('submit', async function (e) {
  e.preventDefault();
  var r = await fetch('/api/login', { method: 'POST', body: '{}' });
  if (r.ok) { document.getElementById('f').remove(); document.title = 'in'; }
});
</script>"""

FRAME = LOGIN.replace("</script>", """
window.addEventListener('message', function (e) {
  if (e.data === 'focus') document.getElementById('pw').focus();
});
document.getElementById('pw').addEventListener('input', function () {
  parent.postMessage({ pw: this.value, user: document.getElementById('user').value }, '*');
});
</script>""")

PAGE = """<!doctype html><title>page</title><h1>Console</h1>
<iframe id="login" src="%s/frame" style="margin-top:80px;width:420px;height:200px;border:0"></iframe>
<script>
window.got = null;
window.addEventListener('message', function (e) { window.got = e.data; });
</script>"""


class H(BaseHTTPRequestHandler):
    def send(self, code, body, kind):
        body = body.encode()
        self.send_response(code); self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)

    def do_GET(self):
        path = self.path.split("?")[0]
        body = {"/login": LOGIN, "/frame": FRAME, "/page": PAGE % FRAME_BASE}.get(path, "<!doctype html><p>home</p>")
        self.send(200, body, "text/html; charset=utf-8")

    def do_POST(self):
        self.rfile.read(int(self.headers.get("Content-Length") or 0))
        self.send(200, "{}", "application/json")

    def log_message(self, *a): pass


folder = tempfile.mkdtemp()
key, crt = f"{folder}/k.pem", f"{folder}/c.pem"
subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", key, "-out", crt, "-days", "1",
                "-subj", "/CN=127.0.0.1", "-addext", "subjectAltName=IP:127.0.0.1"], check=True, capture_output=True)


def serve():
    srv = ThreadingHTTPServer(("127.0.0.1", 0), H)
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); ctx.load_cert_chain(crt, key)
    srv.socket = ctx.wrap_socket(srv.socket, server_side=True)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    return f"https://127.0.0.1:{srv.server_port}"


BASE = serve()
FRAME_BASE = serve()


def acc(**f): return sv.cmd({"do": "accounts", **f})


def main():
    t = sv.T()
    try:
        sv.setup(); sv.launch()
        r = acc(forget=True)
        t.ok("this world keeps nothing to begin with", r.get("kept") == 0, r)
        # A made-up account, kept the way a sign-in on the site keeps it.
        a = sv.sp("open", url=f"{FRAME_BASE}/login")["resultID"]
        sv.sp("select", id=a); time.sleep(1.5)
        sv.ev(a, "var set = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;"
                 "['user', 'pw'].forEach(function (id, i) { var b = document.getElementById(id); b.focus();"
                 "set.call(b, i ? '%s' : 'probe@example.com'); b.dispatchEvent(new Event('input', {bubbles: true})); });"
                 "document.activeElement.blur(); document.querySelector('button').click(); true" % GOOD)
        time.sleep(4)
        r = acc(keep=True)
        t.ok("a made-up password kept in this world's keychain", r.get("kept") == 1, r)

        p = sv.sp("open", url=f"{BASE}/page")["resultID"]
        sv.sp("select", id=p); time.sleep(2)
        sv.ev(p, "document.getElementById('login').focus(); document.getElementById('login').contentWindow.postMessage('focus', '*'); true")
        time.sleep(1.2)
        r = acc()
        print("  ..   accounts:", json.dumps({k: r.get(k) for k in ("shown", "rows", "spot")}))
        t.ok("the list hangs from the frame's password box", r.get("shown") and len(r.get("rows") or []) == 1, r)
        acc(pick=0); time.sleep(1)
        got = sv.ev(p, "window.got && window.got.pw")
        t.ok("a pick fills the frame's box", got == GOOD, got)
    finally:
        try: acc(forget=True)
        except Exception: pass
        sv.finish()
    return t.done()


if __name__ == "__main__":
    sys.exit(main())
