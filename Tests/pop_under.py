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

Then the same from a player in a frame (#1798): the page on localhost, its
frame on 127.0.0.1, and a third site, http://[::1]:PORT, that the ad or the
sign-in is on. FRAMED lists the shapes and which must get through; `--framed`
runs only those (PART). The ones with no video under the pointer stand for sign-in
and payment frames.
Whether a tab was made is read from the server: a refused one never asks.
"""
import socket
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlparse

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

# All of it, or one part at a time, each in a world of its own so that they can
# run side by side: --page, --framed, --framed=ads, --framed=real.
PART = next((a for a in sys.argv[1:] if a == "--page" or a.startswith("--framed")), "")
sv.use("pop-under" + PART.replace("--", "-").replace("=", "-"))
PORT = sv.srv.server_port
SITE = f"http://localhost:{PORT}"
OTHER = f"http://127.0.0.1:{PORT}"
THIRD = f"http://[::1]:{PORT}"
asked = []
players = []

BOX = "<div id=go style='width:400px;height:200px;background:#ccc'></div>"

VIDEO = "<video style='position:absolute;inset:0;width:100%;height:100%;background:#345'></video>"
# What is pressed, always in the frame's middle: a see-through layer over the
# player, or something small shown on it.
LAYER = "<div id=x style='position:absolute;inset:0'></div>"
SMALL = "position:absolute;left:250px;top:180px;width:100px;height:40px;background:#fc6"
BUTTON = f"<button id=x style='{SMALL}'>Press</button>"
BOX_IN = f"<div id=x style='{SMALL}'>Sign in</div>"
# A video that isn't what is pressed: a clip in the corner, one never shown.
CLIP = "<video style='position:absolute;left:0;top:0;width:220px;height:120px;background:#345'></video>"
HIDDEN = "<video style='display:none'></video>"
CANVAS = "<canvas id=x style='position:absolute;inset:0;width:100%;height:100%'></canvas>"
SPECK = "<video style='width:80px;height:40px'></video>"


def on(html, does):
    return f"{html}<script>x.onclick = () => {{ {does} }}</script>"


# name: (whether it must get through, what the frame holds). "{to}" is the
# third site's page for this shape, whose request says it got through.
FRAMED = {
    # The ads' ways, on a press on the player.
    "ad-tab": (False, VIDEO + on(LAYER, "open('{to}')")),
    "ad-play-button": (False, VIDEO + on(BUTTON, "open('{to}')")),
    "ad-blank": (False, VIDEO + on(LAYER, "const w = open('about:blank'); w.location = '{to}'")),
    "ad-blank-button": (False, VIDEO + on(BUTTON, "const w = open('about:blank'); w.location = '{to}'")),
    "ad-redirect": (False, VIDEO + on(LAYER, "open('/away?{to}')")),
    "ad-script-redirect": (False, VIDEO + on(LAYER, "open('/hop?{to}')")),
    "ad-sized": (False, VIDEO + on(LAYER, "open('{to}', 'w', 'width=420,height=500')")),
    "ad-link-layer": (False, VIDEO + "<a href='{to}' target=_blank style='position:absolute;inset:0'></a>"),
    "ad-top": (False, VIDEO + on(LAYER, "top.location = '{to}'")),
    "ad-top-button": (False, VIDEO + on(BUTTON, "top.location = '{to}'")),
    "ad-top-made-link": (False, VIDEO + on(LAYER, "const a = document.createElement('a'); a.href = '{to}'; "
                                                  "a.target = '_top'; document.body.append(a); a.click()")),
    "ad-top-redirect": (False, VIDEO + on(LAYER, "top.location = '/away?{to}'")),
    # The control for the ones below: a video that isn't the whole frame, under
    # a layer no bigger than itself.
    "ad-sized-small-player": (False, "<div style='position:absolute;left:180px;top:130px;width:240px;height:140px'>"
                              + VIDEO + LAYER + "</div><script>x.onclick = () => open('{to}', 'w', 'width=420,height=500')</script>"),
    # What a player shows on purpose.
    "link": (True, VIDEO + f"<a href='{{to}}' target=_blank style='{SMALL}'>Site</a>"),
    "link-redirect": (True, VIDEO + f"<a href='/away?{{to}}' target=_blank style='{SMALL}'>Site</a>"),
    "link-top": (True, VIDEO + f"<a href='{{to}}' target=_top style='{SMALL}'>Site</a>"),
    "watch-on": (True, VIDEO + on(LAYER, "open('/opened-watch-on')")),
    "share-sized": (True, VIDEO + on(BUTTON, "open('{to}', 'w', 'width=420,height=500')")),
    "sign-in-sized-blank": (True, VIDEO + on(BUTTON, "const w = open('', 'w', 'width=420,height=500'); w.location = '{to}'")),
    "sign-in-redirect": (True, VIDEO + on(BUTTON, "open('/away?{to}')")),
    "next-lesson": (True, VIDEO + on(LAYER, "top.location = '{site}/opened-next-lesson'")),
    "sign-in-box-sized": (True, VIDEO + on(BOX_IN, "open('{to}', 'w', 'width=420,height=500')")),
    "sign-in-box-sized-blank": (True, VIDEO + on(BOX_IN, "const w = open('', 'w', 'width=420,height=500'); w.location = '{to}'")),
    "pay-form-on-video": (True, VIDEO + "<form method=post target=_top action='{to}'>" + BUTTON + "</form>"),
    # A video in the frame, but not under the pointer.
    "game-hidden-video": (True, HIDDEN + on(CANVAS, "open('{to}', 'w', 'width=420,height=500')")),
    "checkout-top": (True, SPECK + on(BUTTON, "setTimeout(() => top.location = '{to}', 600)")),
    "checkout-form": (True, SPECK + "<form method=post target=_top action='{to}'>" + BUTTON + "</form>"),
    "checkout-top-clip": (True, CLIP + on(BUTTON, "top.location = '{to}'")),
    # Sign-in and payment frames: no video.
    "pay-button-tab": (True, on(BUTTON, "open('{to}')")),
    "pay-box-sized": (True, on(LAYER, "open('{to}', 'w', 'width=420,height=500')")),
    "pay-box-sized-blank": (True, on(LAYER, "const w = open('', 'w', 'width=420,height=500'); w.location = '{to}'")),
    "pay-blank": (True, on(LAYER, "const w = open('about:blank'); w.location = '{to}'")),
    "pay-redirect": (True, on(LAYER, "open('/away?{to}')")),
    "pay-top": (True, on(BUTTON, "top.location = '{to}'")),
    "pay-top-form": (True, "<form method=post target=_top action='{to}'>" + BUTTON + "</form>"),
    "pay-top-box": (True, on(LAYER, "setTimeout(() => top.location = '{to}', 600)")),
}


class H(BaseHTTPRequestHandler):
    def do_GET(self):
        page = urlparse(self.path).path
        if page == "/away":
            self.send_response(302)
            self.send_header("Location", urlparse(self.path).query)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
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
        elif page == "/hop":
            body = f"<script>location = '{urlparse(self.path).query}'</script>"
        elif page.startswith("/framed-"):
            # From the other of the two, whichever this one is on.
            base = SITE if self.headers["Host"].startswith("127.") else OTHER
            body = (f"<iframe id=go src='{base}/player-{page[8:]}' allow=fullscreen "
                    "style='width:600px;height:400px;border:0'></iframe>")
        elif page.startswith("/player-"):
            name = page[8:]
            players.append(name)
            body = FRAMED[name][1].replace("{to}", f"{THIRD}/opened-{name}").replace("{site}", SITE)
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


class Six(ThreadingHTTPServer):
    address_family = socket.AF_INET6


threading.Thread(target=Six(("::1", PORT), H).serve_forever, daemon=True).start()


def press(base, path):
    tab = sv.cmd({"do": "split", "action": "open", "url": f"{base}{path}"})["resultID"]
    time.sleep(1.5)
    sv.cmd({"do": "tap", "id": tab, "selector": "#go"})
    time.sleep(1.5)
    return tab


def press_framed(base, name):
    """press(), but waiting for what happens instead of a fixed time: the
    player to load, then its page asked for or refused, then half a second
    for whatever comes after."""
    players.clear()
    tab = sv.cmd({"do": "split", "action": "open", "url": f"{base}/framed-{name}"})["resultID"]
    until = time.time() + 10
    while name not in players and time.time() < until:
        time.sleep(0.05)
    time.sleep(0.6)
    sv.cmd({"do": "tap", "id": tab, "selector": "#go"})
    until = time.time() + 5
    while name not in asked and not blocked(tab) and time.time() < until:
        time.sleep(0.05)
    time.sleep(0.5)
    return tab


def blocked(tab):
    return sv.cmd({"do": "popups", "id": tab})["blocked"]


def framed(t):
    for name, (through, _) in FRAMED.items():
        if PART == ("--framed=ads" if through else "--framed=real"):
            continue
        before = {x["id"] for x in sv.sp("state")["tabs"]}
        tab = press_framed(SITE, name)
        t.ok(f"framed {name}: {'gets through' if through else 'stopped'}", (name in asked) == through, asked[-3:])
        if through:
            t.ok("  with no sign", blocked(tab) == [], blocked(tab))
        else:
            shown = blocked(tab)
            t.ok("  and shown", len(shown) == 1, shown)
            left = {x["id"] for x in sv.sp("state")["tabs"]} - before - {tab}
            t.ok("  with no tab left, and the page still there",
                 not left and sv.ev(tab, "location.pathname") == f"/framed-{name}", left)
    if PART == "--framed=real":
        return
    # Where the blocker is paused for the page, nothing is held.
    asked.clear()
    press_framed(OTHER, "ad-top")
    t.ok("framed ad-top, the blocker paused: gets through", "ad-top" in asked, asked)


def main():
    t = sv.T()
    try:
        sv.setup()
        subprocess.run(["defaults", "write", sv.SUITE, "shield.paused", "-array", "127.0.0.1"], check=True)
        sv.launch()
        if PART.startswith("--framed"):
            framed(t)
            return 1 if t.failed else 0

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
        if not PART:
            framed(t)
    finally:
        t.done(); sv.finish()
    return 1 if t.failed else 0


if __name__ == "__main__":
    sys.exit(main())
