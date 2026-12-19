#!/usr/bin/env python3
"""Pop-under ads (#867), in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/pop_under.py`. The app
starts hidden in a world of its own (pop-under-<checkout>, see
split_view.use), is driven through ./bench's socket, and is quit; its world
is removed afterwards. Local pages only, and clicks are `tap`'s trusted
ones, delivered to the view as mouse events, as a hand's are.

Pages on http://localhost:PORT are "the site"; http://127.0.0.1:PORT is
another site, the ad's. A press on the page that isn't on a link to the
other site, then a tab for it: refused, with the sign and a line at the
window's foot. A link to it, a button the page made (#1643), the page's
own site, a window the page sizes: opened. A button on a page with a
video, or one laid over the whole page: refused still. On 127.0.0.1,
where the blocker is paused, the same press lets the other site's tab
through.
Whether a tab was made is read from the server: a refused one never asks.
"""
import subprocess
import sys
import time
from http.server import BaseHTTPRequestHandler
from pathlib import Path
from urllib.parse import urlparse

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("pop-under")
PORT = sv.srv.server_port
SITE = f"http://localhost:{PORT}"
OTHER = f"http://127.0.0.1:{PORT}"
asked = []

BOX = "<div id=go style='width:400px;height:200px;background:#ccc'></div>"


class H(BaseHTTPRequestHandler):
    def do_GET(self):
        page = urlparse(self.path).path
        if page.startswith("/opened-"):
            asked.append(page[len("/opened-"):])
        if page == "/blank":
            # The ad's way: a click anywhere opens the other site.
            body = BOX + f"<script>go.onclick = () => window.open('{OTHER}/opened-ad')</script>"
        elif page == "/form":
            body = BOX + f"""<form id=f method=post target=_blank action='{OTHER}/opened-form'></form>
            <script>go.onclick = () => f.submit()</script>"""
        elif page == "/link":
            body = (f"<a id=go href='{OTHER}/opened-link' target=_blank "
                    "style='display:block;width:400px;height:200px'>Other site</a>")
        elif page == "/button":
            # An admin console's Open: a button whose click opens another site.
            body = (f"<button id=go style='width:200px;height:60px' "
                    f"onclick=\"window.open('{OTHER}/opened-button')\">Open</button>")
        elif page == "/role":
            body = (f"<div id=go role=button style='width:200px;height:60px;background:#ccc' "
                    f"onclick=\"window.open('{OTHER}/opened-role')\">Open</div>")
        elif page == "/video":
            # A player's own button, on a streaming page: still the ad's catch.
            body = (f"<video width=320 height=180></video><button id=go style='width:200px;height:60px' "
                    f"onclick=\"window.open('{OTHER}/opened-video')\">Play</button>")
        elif page == "/cover":
            # A see-through layer over everything, made a button.
            body = (f"<div id=go role=button style='position:fixed;inset:0' "
                    f"onclick=\"window.open('{OTHER}/opened-cover')\"></div>")
        elif page == "/own":
            body = BOX + "<script>go.onclick = () => window.open('/opened-own')</script>"
        elif page == "/sized":
            body = BOX + f"""<script>go.onclick = () =>
              window.open('{OTHER}/opened-sized', 'signin', 'width=420,height=500')</script>"""
        elif page == "/paused":
            body = BOX + f"<script>go.onclick = () => window.open('{SITE}/opened-paused')</script>"
        else:
            body = f"plain {page}"
        data = ("<!doctype html><meta charset=utf-8><style>body{margin:0}</style>" + body).encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_POST(self):
        self.do_GET()

    def log_message(self, *args):
        pass


sv.srv.RequestHandlerClass = H


def press(base, path):
    tab = sv.cmd({"do": "split", "action": "open", "url": f"{base}{path}"})["resultID"]
    time.sleep(1.5)
    sv.cmd({"do": "tap", "id": tab, "selector": "#go"})
    time.sleep(1.5)
    return tab


def blocked(tab):
    return sv.cmd({"do": "popups", "id": tab})["blocked"]


def main():
    t = sv.T()
    try:
        sv.setup()
        subprocess.run(["defaults", "write", sv.SUITE, "shield.paused", "-array", "127.0.0.1"], check=True)
        sv.launch()

        tab = press(SITE, "/blank")
        t.ok("a press on no link: the other site's tab is refused", "ad" not in asked, asked)
        t.ok("and the tab shows it as a refused pop-up", blocked(tab) == [f"{OTHER}/opened-ad"], blocked(tab))
        said = sv.cmd({"do": "popups", "id": tab})["announced"]
        t.ok("and the window says so at its foot", said == "Pop-up blocked", said)
        tab = press(SITE, "/form")
        t.ok("a form posted to a new tab of another site: refused", "form" not in asked, asked)
        t.ok("and shown", blocked(tab) == [f"{OTHER}/opened-form"], blocked(tab))
        tab = press(SITE, "/link")
        t.ok("a press on a link to the other site opens it", "link" in asked, asked)
        t.ok("with no sign", blocked(tab) == [], blocked(tab))
        tab = press(SITE, "/button")
        t.ok("a press on a button the page made opens the other site", "button" in asked, asked)
        t.ok("with no sign", blocked(tab) == [], blocked(tab))
        press(SITE, "/role")
        t.ok("and on one marked role=button", "role" in asked, asked)
        tab = press(SITE, "/video")
        t.ok("a button on a page with a video: refused", "video" not in asked, asked)
        t.ok("and shown", blocked(tab) == [f"{OTHER}/opened-video"], blocked(tab))
        tab = press(SITE, "/cover")
        t.ok("a button laid over the whole page: refused", "cover" not in asked, asked)
        t.ok("and shown", blocked(tab) == [f"{OTHER}/opened-cover"], blocked(tab))
        press(SITE, "/own")
        t.ok("the page's own site opens", "own" in asked, asked)
        press(SITE, "/sized")
        t.ok("a window the page sizes opens", "sized" in asked, asked)
        tab = press(OTHER, "/paused")
        t.ok("where the blocker is paused, it opens", "paused" in asked, asked)
        t.ok("with no sign", blocked(tab) == [], blocked(tab))
    finally:
        t.done(); sv.finish()
    return 1 if t.failed else 0


if __name__ == "__main__":
    sys.exit(main())
