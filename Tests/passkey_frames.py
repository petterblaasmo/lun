#!/usr/bin/env python3
"""A passkey asked for from a frame of the page's own site (#679).

Build first (`./build.sh`), then `python3 Tests/passkey_frames.py`. It uses
the split suite's harness: started hidden, no window made or shown,
everything removed afterwards. A test run never shows the Mac's sheet; it
answers with a made-up credential after the same checks (Passkeys.perform).

Apple's sign-in is a frame from idmsa.apple.com in account.apple.com, the
same site. Search refused any frame whose host wasn't the page's, so Apple
said the browser needed updating. Which hosts are one site is checked in
Tests/RegistrableRegression (nothing on this Mac's loopback has a public
suffix); here, a frame of the page's own host on another port (another
origin, as Apple's frame is) and a frame from another site.

A frame from another site may ask when the page delegates it the feature
(allow="publickey-credentials-get"), as Meta's sign-in does (#375): only
for a click in that frame, every frame between it and the page delegating,
and for its own relying party. `tap` clicks it as a hand would.
"""
import subprocess
import sys
import threading
import time
from html import escape
from urllib.parse import parse_qs, urlencode, urlparse
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("bug-passkey-frames")

FRAME = """<!doctype html><body style="margin:0;height:100vh"><script>
function ask() {
  var rp = %(rp)s;
  navigator.credentials.get({ publicKey: { challenge: new Uint8Array(16), rpId: rp, timeout: 5000 } })
    .then(function (c) { top.postMessage({ from: location.hostname, got: c && c.type }, '*'); },
          function (e) { top.postMessage({ from: location.hostname, error: e.name + ': ' + e.message }, '*'); });
}
%(when)s
</script></body>"""


class Site(BaseHTTPRequestHandler):
    def do_GET(self):
        url = urlparse(self.path)
        q = {k: v[0] for k, v in parse_qs(url.query).items()}
        if url.path == "/top":
            # The frame is served from the other server: another origin.
            # Only what a frame says it got counts, not Search's own word to
            # a parent (see PasskeyRelay.bridge).
            inner = urlencode({k: v for k, v in q.items() if k not in ("f", "allow")})
            body = (f"<!doctype html><title>top</title><script>window.__r = [];"
                    f"addEventListener('message', function (e) {{ if (e.data && e.data.from) window.__r.push(e.data); }});</script>"
                    f"<iframe id=f style='width:400px;height:300px;border:0' allow='{escape(q.get('allow', ''))}'"
                    f" src='http://{q['f']}:{P}/frame?{inner}'></iframe>")
        elif "nest" in q:
            # A frame in a frame, filling it, so a click lands in the inner one.
            inner = urlencode({k: v for k, v in q.items() if k not in ("nest", "inner")})
            body = (f"<!doctype html><body style='margin:0'><iframe style='position:fixed;inset:0;width:100%;height:100%;border:0'"
                    f" allow='{escape(q.get('inner', ''))}' src='http://{q['nest']}:{P}/frame?{inner}'></iframe></body>")
        else:
            rp = "location.hostname" if q.get("rp") is None else repr(q["rp"])
            when = "addEventListener('click', ask, { once: true });" if q.get("on") == "click" else "ask();"
            body = FRAME % {"rp": rp, "when": when}
        data = body.encode()
        self.send_response(200); self.send_header("Content-Type", "text/html"); self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)

    def log_message(self, *a): pass


def answer(tid, within=8):
    end = time.time() + within
    while time.time() < end:
        got = sv.ev(tid, "JSON.stringify(window.__r || [])")
        if got and got != "[]":
            return got
        time.sleep(0.3)
    return sv.ev(tid, "JSON.stringify(window.__r || [])")


srv = ThreadingHTTPServer(("127.0.0.1", 0), Site)
threading.Thread(target=srv.serve_forever, daemon=True).start()
P = srv.server_port
top = ThreadingHTTPServer(("127.0.0.1", 0), Site)
threading.Thread(target=top.serve_forever, daemon=True).start()
P2 = top.server_port
t = sv.T()
try:
    sv.setup()
    # Passkeys turned on under a build without the entitlement: an ad-hoc build
    # keeps them, an entitled one turns them on anyway (Preferences.init).
    subprocess.run(["defaults", "write", sv.SUITE, "passkeys", "-bool", "true"])
    subprocess.run(["defaults", "write", sv.SUITE, "passkeys.for", "-bool", "false"])
    sv.launch()
    before = sv.cmd({"do": "probe"}).get("passkeyAsks", 0)
    tid = sv.cmd({"do": "open", "url": f"http://localhost:{P2}/top?f=localhost"})["id"]
    got = answer(tid)
    probe = sv.cmd({"do": "probe"})
    last = probe.get("passkeyLast") or {}
    t.ok("a frame of the page's own site, another origin, gets a passkey", '"got":"public-key"' in (got or ""), got)
    t.ok("…named as asked from a frame, with the page it is in",
         last.get("crossOrigin") is True and last.get("topOrigin") == f"http://localhost:{P2}", last)
    t.ok("…and the request reached the Mac's side", probe.get("passkeyAsks", 0) == before + 1, probe.get("passkeyAsks"))

    tid = sv.cmd({"do": "open", "url": f"http://localhost:{P2}/top?f=other.localhost"})["id"]
    got = answer(tid)
    t.ok("a frame from another site is still refused", "NotAllowedError" in (got or "") and "public-key" not in (got or ""), got)
    t.ok("…before reaching the Mac's side", sv.cmd({"do": "probe"}).get("passkeyAsks", 0) == before + 1)

    GET = "publickey-credentials-get"
    OTHER = "other.localhost"

    def framed(tapped=True, **q):
        """The page with a frame from another site, asked from on a click in
        it (a real one, `tap`) or on load; what it got, and whether the
        request reached the Mac's side."""
        asks = sv.cmd({"do": "probe"}).get("passkeyAsks", 0)
        if tapped: q["on"] = "click"
        tid = sv.cmd({"do": "open", "url": f"http://localhost:{P2}/top?" + urlencode({"f": OTHER, **q})})["id"]
        time.sleep(2)
        if tapped: sv.cmd({"do": "tap", "id": tid, "selector": "#f"})
        got = answer(tid) or ""
        probe = sv.cmd({"do": "probe"})
        return got, probe.get("passkeyAsks", 0) - asks, probe.get("passkeyLast") or {}

    got, asked, last = framed(allow=GET)
    t.ok("a frame the page delegates to gets a passkey on a click in it", '"got":"public-key"' in got and asked == 1, got)
    t.ok("…for its own relying party, named as asked from the page it is in",
         last.get("rp") == OTHER and last.get("crossOrigin") is True and last.get("topOrigin") == f"http://localhost:{P2}", last)

    got, asked, _ = framed(tapped=False, allow=GET)
    t.ok("…but not with no click in it", "NotAllowedError" in got and asked == 0, got)

    got, asked, _ = framed()
    t.ok("a frame not delegated to is refused, clicked or not", "NotAllowedError" in got and asked == 0, got)

    got, asked, _ = framed(allow=f"{GET} http://localhost:{P}")
    t.ok("a frame delegated to another origin is refused", "NotAllowedError" in got and asked == 0, got)

    got, asked, _ = framed(allow=GET, rp="localhost")
    t.ok("a delegated frame naming the page's relying party is refused", "SecurityError" in got and asked == 0, got)

    got, asked, _ = framed(allow=f"{GET} *", nest="third.localhost")
    t.ok("a frame in a delegated frame that doesn't pass it on is refused", "NotAllowedError" in got and asked == 0, got)

    got, asked, _ = framed(allow=f"{GET} *", nest="third.localhost", inner=f"{GET} *")
    t.ok("…and gets one when it does", '"got":"public-key"' in got and asked == 1, got)
finally:
    sv.finish()
t.done()
sys.exit(1 if t.failed else 0)
