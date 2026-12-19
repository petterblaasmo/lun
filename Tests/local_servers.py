#!/usr/bin/env python3
"""Reach Servers on This Mac (LocalServers.swift, #1656), in a hidden probe.

An https page (https://localhost, a certificate made for the run: loopback
is taken on trust) talks to an http server on 127.0.0.1, another origin, as
LangGraph Studio talks to its dev server. With the switch off WebKit
refuses it as mixed content; with it on, the page's fetch, XMLHttpRequest
and EventSource reach the server through Lun's lun-local: scheme: server-
sent events arrive as they are sent, CORS holds (a preflight Lun sends
itself, an answer without the site's origin refused), no cookies go or are
kept, a redirect to another server is refused, and a frame of another site
in the page can't use the scheme.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/local_servers.py`.
"""
import json
import socket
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

sv.use("local-servers")
SEEN = []  # (method, path, headers) the local server was asked


class Local(BaseHTTPRequestHandler):
    """The server on this Mac, plain http."""
    protocol_version = "HTTP/1.1"

    def log_message(self, *a): pass

    def cors(self):
        origin = self.headers.get("Origin")
        return [("Access-Control-Allow-Origin", origin)] if origin else []

    def out(self, code, body=b"", headers=()):
        self.send_response(code)
        for k, v in headers: self.send_header(k, v)
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)

    def seen(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode()
        SEEN.append((self.command, self.path, dict(self.headers), body))
        return body

    def do_GET(self):
        self.seen()
        path = self.path.split("?")[0]
        if path == "/info":
            return self.out(200, json.dumps({"ok": 1, "cookie": self.headers.get("Cookie")}).encode(),
                            [("Content-Type", "application/json"), *self.cors()])
        if path == "/nocors":
            return self.out(200, b'{"ok":1}', [("Content-Type", "application/json")])
        if path == "/setcookie":
            return self.out(200, b'{"ok":1}', [("Content-Type", "application/json"), ("Set-Cookie", "local=1; Path=/"), *self.cors()])
        if path == "/away":
            return self.out(302, b"", [("Location", f"http://127.0.0.1:{OTHER}/info"), *self.cors()])
        if path == "/near":
            return self.out(302, b"", [("Location", "/info?moved"), *self.cors()])
        if path == "/events":
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream"); self.send_header("Cache-Control", "no-cache")
            for k, v in self.cors(): self.send_header(k, v)
            self.send_header("Connection", "close"); self.end_headers()
            for n in range(1, 4):
                self.wfile.write(f"data: {n}\n\n".encode()); self.wfile.flush()
                time.sleep(1)
            self.close_connection = True
            return
        return self.out(404, b"", self.cors())

    def do_OPTIONS(self):
        self.seen()
        allowed = "GET, PUT" if self.path.startswith("/put") else "GET"
        return self.out(204, b"", [*self.cors(), ("Access-Control-Allow-Methods", allowed),
                                   ("Access-Control-Allow-Headers", "content-type, x-test")])

    def do_PUT(self):
        body = self.seen()
        return self.out(200, json.dumps({"put": body}).encode(), [("Content-Type", "application/json"), *self.cors()])


class Site(BaseHTTPRequestHandler):
    """The https site: the page, and a frame of another site (127.0.0.1)."""
    def log_message(self, *a): pass

    def do_GET(self):
        if self.path.startswith("/page"):
            body = PAGE.replace("PORT", str(LOCAL)).replace("V6", str(V6 or 0)).replace("FRAME", f"https://127.0.0.1:{SITE}/frame")
        elif self.path.startswith("/frame"):
            body = f"""<!doctype html><script>
fetch('lun-local://127.0.0.1:{LOCAL}/info?from=frame').then(() => parent.postMessage('frame:ok', '*'),
  () => parent.postMessage('frame:refused', '*'));
fetch('http://127.0.0.1:{LOCAL}/info?from=frame-http').then(() => parent.postMessage('framehttp:ok', '*'),
  () => parent.postMessage('framehttp:refused', '*'));
</script>"""
        else:
            body = "<!doctype html><title>other</title>"
        data = body.encode()
        self.send_response(200); self.send_header("Content-Type", "text/html"); self.send_header("Content-Length", str(len(data)))
        self.end_headers(); self.wfile.write(data)


PAGE = """<!doctype html><title>studio</title><script>
const base = 'http://127.0.0.1:PORT';
const out = {};
const settle = (name, p) => p.then(v => { out[name] = v; }, e => { out[name] = 'refused: ' + e; });
const json = r => r.ok ? r.json() : Promise.reject(r.status);
const frame = new Promise(done => {
  const got = {};
  addEventListener('message', e => { const [k, v] = String(e.data).split(':'); got[k] = v; if (got.frame && got.framehttp) done(got); });
  setTimeout(() => done(got), 6000);
});
const xhr = new Promise((ok, no) => {
  const x = new XMLHttpRequest(); x.open('GET', base + '/info?xhr');
  x.onload = () => ok(JSON.parse(x.responseText)); x.onerror = () => no('error'); x.send();
});
const events = new Promise(ok => {
  const s = new EventSource(base + '/events'), at = [], start = Date.now();
  s.onmessage = e => { at.push([e.data, Date.now() - start]); if (at.length === 3) { s.close(); ok(at); } };
  s.onerror = () => { s.close(); ok(at.length ? at : 'error'); };
});
Promise.all([
  settle('fetch', fetch(base + '/info?fetch').then(json)),
  settle('localhost', fetch('http://localhost:PORT/info?localhost').then(json)),
  settle('request', fetch(new Request(base + '/put?request', {method: 'PUT', body: 'r', headers: {'X-Test': '1'}})).then(json)),
  V6 ? settle('v6', fetch('http://[::1]:V6/info?v6').then(json)) : Promise.resolve(),
  settle('xhr', xhr),
  settle('events', events),
  settle('nocors', fetch(base + '/nocors').then(json)),
  settle('put', fetch(base + '/put', {method: 'PUT', headers: {'Content-Type': 'application/json', 'X-Test': '1'}, body: '{"a":1}'}).then(json)),
  settle('denied', fetch(base + '/denied', {method: 'PUT', body: 'no'}).then(json)),
  settle('away', fetch(base + '/away').then(json)),
  settle('near', fetch(base + '/near').then(json)),
  settle('cookie', fetch(base + '/setcookie').then(json)
    .then(() => fetch(base + '/info?after')).then(json)),
  settle('frame', frame),
]).then(() => { window.done = JSON.stringify(out); });
const f = document.createElement('iframe'); f.src = 'FRAME'; document.documentElement.appendChild(f);
</script>"""

folder = tempfile.mkdtemp()
key, crt = f"{folder}/k.pem", f"{folder}/c.pem"
subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", key, "-out", crt, "-days", "1",
                "-subj", "/CN=localhost", "-addext", "subjectAltName=DNS:localhost,IP:127.0.0.1"], check=True, capture_output=True)
site = ThreadingHTTPServer(("127.0.0.1", 0), Site)
ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); ctx.load_cert_chain(crt, key)
site.socket = ctx.wrap_socket(site.socket, server_side=True)
threading.Thread(target=site.serve_forever, daemon=True).start()
SITE = site.server_port
local = ThreadingHTTPServer(("127.0.0.1", 0), Local)
threading.Thread(target=local.serve_forever, daemon=True).start()
LOCAL = local.server_port
# Another server, where /away points: never to be asked.
other = ThreadingHTTPServer(("127.0.0.1", 0), Local)
threading.Thread(target=other.serve_forever, daemon=True).start()
OTHER = other.server_port


class Six(ThreadingHTTPServer):
    address_family = socket.AF_INET6


try:
    six = Six(("::1", 0), Local)
    threading.Thread(target=six.serve_forever, daemon=True).start()
    V6 = six.server_port
except OSError:
    V6 = None


def wait(id, js, within=25):
    until = time.time() + within
    while time.time() < until:
        try: got = sv.ev(id, js)
        except RuntimeError: got = None
        if got: return got
        time.sleep(0.25)
    return None


def asked(path):
    return [s for s in SEEN if s[1].split("?")[0] == path or s[1] == path]


t = sv.T()
try:
    # Off: WebKit's own answer, mixed content.
    sv.setup(**{"developer.local": True})
    sv.launch()
    id = sv.cmd({"do": "open", "url": f"https://localhost:{SITE}/page"})["id"]
    off = json.loads(wait(id, "window.done") or "{}")
    t.ok("off: the page can't reach http on this Mac", str(off.get("fetch", "")).startswith("refused"), off.get("fetch"))
    t.ok("off: nor by EventSource", off.get("events") == "error", off.get("events"))
    sv.quit()

    SEEN.clear()
    sv.setup(**{"developer.local": True, "localservers.localhost": True})
    sv.launch()
    id = sv.cmd({"do": "open", "url": f"https://localhost:{SITE}/page"})["id"]
    on = json.loads(wait(id, "window.done") or "{}")
    print("  ..   page saw:", json.dumps(on))
    t.ok("fetch reaches 127.0.0.1", on.get("fetch", {}).get("ok") == 1, on.get("fetch"))
    t.ok("fetch reaches localhost", on.get("localhost", {}).get("ok") == 1, on.get("localhost"))
    if V6: t.ok("fetch reaches [::1]", on.get("v6", {}).get("ok") == 1, on.get("v6"))
    t.ok("a Request with a body keeps it", on.get("request") == {"put": "r"}, on.get("request"))
    t.ok("XMLHttpRequest reaches it", on.get("xhr", {}).get("ok") == 1, on.get("xhr"))
    ev = on.get("events")
    t.ok("EventSource gets all three events", isinstance(ev, list) and [e[0] for e in ev] == ["1", "2", "3"], ev)
    t.ok("…as they are sent, not at the end", isinstance(ev, list) and len(ev) == 3 and ev[2][1] - ev[0][1] > 1500, ev)
    first = next((s for s in SEEN if s[1] == "/info?fetch"), None)
    t.ok("the server is told the site's origin", first and first[2].get("Origin") == f"https://localhost:{SITE}",
         first and first[2].get("Origin"))
    t.ok("no answer without the site's origin is read", str(on.get("nocors", "")).startswith("refused"), on.get("nocors"))
    puts = [s for s in SEEN if s[1] == "/put"]
    t.ok("a PUT the server allows is asked first, then sent with its body",
         [s[0] for s in puts][-2:] == ["OPTIONS", "PUT"] and puts[-1][3] == '{"a":1}' and on.get("put") == {"put": '{"a":1}'},
         [(s[0], s[3]) for s in puts])
    pre = next((s for s in puts if s[0] == "OPTIONS"), None)
    t.ok("the preflight names the method and headers",
         pre and pre[2].get("Access-Control-Request-Method") == "PUT" and pre[2].get("Access-Control-Request-Headers") == "content-type,x-test",
         pre and pre[2])
    print(f"  ..   OPTIONS for /put: {sum(1 for s in puts if s[0] == 'OPTIONS')} (more than one: WebKit preflights too)")
    denied = [s[0] for s in SEEN if s[1] == "/denied"]
    t.ok("a PUT the server doesn't allow is refused, never sent", str(on.get("denied", "")).startswith("refused") and denied == ["OPTIONS"],
         (on.get("denied"), denied))
    t.ok("a redirect to another server is refused", str(on.get("away", "")).startswith("refused"), on.get("away"))
    t.ok("…and that server never asked", not any(s for s in SEEN if s[1] == "/info" and s[2].get("Host", "").endswith(str(OTHER))))
    t.ok("a redirect on the same server is followed", on.get("near", {}).get("ok") == 1, on.get("near"))
    after = next((s for s in SEEN if s[1] == "/info?after"), None)
    t.ok("no cookie is kept or sent", on.get("cookie", {}).get("cookie") is None and after and "Cookie" not in after[2],
         (on.get("cookie"), after and after[2]))
    t.ok("a frame of another site can't use the scheme", on.get("frame", {}).get("frame") == "refused", on.get("frame"))
    t.ok("…nor reach http", on.get("frame", {}).get("framehttp") == "refused", on.get("frame"))
    t.ok("…and the server never heard from it", not any("from=frame" in s[1] for s in SEEN), [s[1] for s in SEEN if "frame" in s[1]])
    if first: print("  ..   headers the server got:", sorted(first[2]))
    es = next((s for s in SEEN if s[1] == "/events"), None)
    if es: print("  ..   EventSource's headers:", es[2])
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
