#!/usr/bin/env python3
"""Refuse cookie banners (Autoconsent.swift), on local stand-ins for three
consent platforms, in a hidden probe of the built app: the script and the
rules it runs are the ones build.sh put in it.

Build first (`./build.sh`), then `python3 Tests/auto_consent.py`. It runs in
a world of its own (bld-consent-<checkout>) with split_view.py's harness:
started hidden, everything removed afterwards.

Complianz's banner is answered by a click on its own Deny button; Didomi's,
with no button to say no, through Didomi's own setUserDisagreeToAll(), which
the script asks Lun to call in the page's world. Sourcepoint's is in a frame
of another site that is 0 by 0 until it has loaded, and one that comes into
a frame which held an ad before it is answered too. A banner no rule knows
is left alone, Accept and all. Off, nothing is touched.
"""
import sys
import threading
import time
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("bld-consent")

# Each page says what it was told: window.__choice, in the page's world.
COMPLIANZ = """<!doctype html><title>complianz</title><p>A shop.</p>
<div id="cmplz-cookiebanner-container"><div class="cmplz-cookiebanner" style="position:fixed;bottom:0;left:0;right:0;height:120px;background:#eee">
We use cookies. <button class="cmplz-accept" onclick="answer('accept')">Accept</button>
<button class="cmplz-deny" onclick="answer('deny')">Deny</button></div></div>
<script>function answer(a) { window.__choice = a; document.querySelector('.cmplz-cookiebanner').style.display = 'none'; }</script>"""

DIDOMI = """<!doctype html><title>didomi</title><p>A newspaper.</p>
<div id="didomi-host"><div id="didomi-notice" style="position:fixed;bottom:0;left:0;right:0;height:120px;background:#eee">
We and our partners use cookies. <button id="didomi-notice-agree-button" onclick="answer('accept')">Agree</button></div></div>
<script>
function answer(a) { window.__choice = a; document.getElementById('didomi-notice').remove(); }
window.Didomi = {
  setUserDisagreeToAll: function () { answer('deny'); },
  getCurrentUserStatus: function () { return { purposes: { ads: { enabled: window.__choice !== 'deny' } } }; }
};
</script>"""

UNKNOWN = """<!doctype html><title>unknown</title><p>A blog.</p>
<div class="my-own-banner" style="position:fixed;bottom:0;left:0;right:0;height:120px;background:#eee">
This site uses cookies. <button onclick="window.__choice='accept'">Accept all</button>
<button onclick="window.__choice='deny'">Reject all</button></div>"""

# Sourcepoint's message, in a frame: the page around it is told the answer.
MESSAGE = """<!doctype html><title>message</title><p>We value your privacy.</p>
<button class="message-component sp_choice_type_11" onclick="parent.postMessage('accept', '*')">Accept</button>
<button class="message-component sp_choice_type_13" onclick="parent.postMessage('deny', '*')">Reject all</button>"""

NEWS = """<!doctype html><title>news</title><p>A newspaper.</p>
<iframe id=message style="width:0;height:0;border:0"></iframe>
<script>
addEventListener('message', function (e) { window.__choice = e.data; });
var frame = document.getElementById('message'), there = 'http://localhost:' + location.port;
var message = there + '/index.html?message_id=1&consentUUID=2';
frame.onload = function () {
  if (FIRST_AN_AD && !frame.moved) { frame.moved = true; frame.src = message; return; }
  setTimeout(function () { frame.style.cssText = 'width:400px;height:300px'; }, 300);
};
frame.src = FIRST_AN_AD ? there + '/ad' : message;
</script>"""

PAGES = {"/complianz": COMPLIANZ, "/didomi": DIDOMI, "/unknown": UNKNOWN, "/index.html": MESSAGE,
         "/ad": "<!doctype html><title>ad</title><p>An ad.</p>",
         "/sourcepoint": NEWS.replace("FIRST_AN_AD", "false"), "/after-an-ad": NEWS.replace("FIRST_AN_AD", "true")}


class H(BaseHTTPRequestHandler):
    def do_GET(self):
        body = PAGES.get(self.path.partition("?")[0])
        if body is None:
            self.send_response(404); self.end_headers(); return
        body = body.encode()
        self.send_response(200); self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)

    def log_message(self, *a): pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), H)
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{srv.server_port}"


def start(on):
    sv.setup(**{"privacy.cookieBanners": on})
    sv.launch()


def choice(path, within=10.0):
    """What the page was told, once it was told something, or None."""
    id = sv.cmd({"do": "open", "url": BASE + path})["id"]
    sv.cmd({"do": "wait", "id": id})
    got, end = None, time.time() + within
    while time.time() < end and got is None:
        time.sleep(0.4)
        got = sv.ev(id, "window.__choice || null")
    return got


t = sv.T()
try:
    start(True)
    t.ok("Complianz: its Deny button, not Accept", choice("/complianz") == "deny")
    t.ok("Didomi with no button to say no: Didomi's own refusal, in the page's world", choice("/didomi") == "deny")
    t.ok("Sourcepoint, in a frame that starts at 0 by 0: its Reject all", choice("/sourcepoint") == "deny")
    t.ok("Sourcepoint, in a frame that held an ad: its Reject all", choice("/after-an-ad") == "deny")
    t.ok("a banner no rule knows: left alone", choice("/unknown", within=5) is None)
    sv.quit()

    start(False)
    t.ok("off: Complianz untouched", choice("/complianz", within=5) is None)
    t.ok("off: Didomi untouched", choice("/didomi", within=5) is None)
    t.ok("off: Sourcepoint untouched", choice("/sourcepoint", within=5) is None)
    sv.quit()
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
