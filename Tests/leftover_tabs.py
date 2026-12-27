#!/usr/bin/env python3
"""The page a link to another app leaves behind closes by itself
(LeftoverTabs.swift), in a hidden probe. No app is ever opened: a test run
says what it would have done (the probe's `handedOff`), and is told what the
app answers (`leftover` in Bench.swift).

  tabs    links from other apps in tabs: only a page a link opened goes, once
          the app has the link; you land where you were; what you have used,
          what asked twice, a phone link's page, and one the app turned down
          stay; a pin is gone back to; the last tab leaves an empty one.
  back    ⇧⌘T brings the page back, which hands nothing on by itself again,
          also after its window or Lun was closed; pressed, it does.
  little  links in small windows, and a page's own pop-up window: each goes
          whole, and ⇧⌘T brings its page back into the row. A tab lifted into
          a small window stays, and so does an address typed over another app.

Build first (`./build.sh debug`), then `python3 Tests/leftover_tabs.py`.
ONLY=tabs (or back, little) runs one of them. About a minute each.

Here a page hands x-apple.systempreferences: (System Settings, there on
every Mac) on as it loads. 127.0.0.1 is allowed to open it before launch, as
the box in the Open app question leaves it (see open_app_always.py), so no
question waits. A page is left for a second rather than five.
"""
import http.server
import os
import socket
import subprocess
import sys
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

ONLY = [c for c in os.environ.get("ONLY", "").split(",") if c]
sv.use("-".join(["leftover", *ONLY]))

SCHEME = "x-apple.systempreferences"
LINK = f"{SCHEME}:com.apple.preference.security"
# System Settings, and what takes phone links on a Mac.
APPS = ["com.apple.systempreferences", "com.apple.InCallService", "com.apple.FaceTime"]
ALLOWED, HELD = f"{SCHEME}: allowed", f"{SCHEME}: held"
BIG = "<style>body{margin:0}a,button{display:block;width:400px;height:200px}</style>"
_served = sv.H.do_GET


def _get(self):
    path, _, _ = self.path.partition("?")
    pages = {
        "/meeting": f"Launching<script>location.href = {LINK!r}</script>",
        # As Zoom's: its own #success once it has handed the link on.
        "/success": f"Launching<script>location.href = {LINK!r}; setTimeout(() => location.hash = 'success', 200)</script>",
        "/twice": f"Launching<script>location.href = {LINK!r}; setTimeout(() => location.href = {LINK!r}, 400)</script>",
        "/button": f"{BIG}<button id=go onclick=\"location.href = {LINK!r}\">Open</button><script>location.href = {LINK!r}</script>",
        "/tall": f"<div style='height:9000px'>Launching</div><script>location.href = {LINK!r}</script>",
        "/call": "Calling<script>location.href = 'tel:+10000000000'</script>",
        "/read": "Nothing to hand on",
        "/later": "Here now",
        "/invite": f"{BIG}<a id=go href=/meeting target=_blank>Join</a>",
        "/popup": f"{BIG}<button id=go onclick=\"window.open('/meeting', '', 'width=500,height=400')\">Join</button>",
    }
    if path == "/straight":
        # No page at all: the server sends you straight on to the app.
        self.send_response(302); self.send_header("Location", LINK); self.send_header("Content-Length", "0"); self.end_headers()
        return
    if path not in pages: return _served(self)
    data = f"<!doctype html><meta charset=utf-8><title>{path}</title>{pages[path]}".encode()
    self.send_response(200); self.send_header("Content-Type", "text/html; charset=utf-8")
    self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)


sv.H.do_GET = _get


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def handed(): return sv.cmd({"do": "probe"})["handedOff"]
def littles(): return [u.removeprefix(sv.BASE) for u in sv.cmd({"do": "little", "what": "look"})["littles"]]
def state(): return sv.sp("state")
def tabs(): return [x["url"].removeprefix(sv.BASE) for x in state()["tabs"]]
def here(): s = state(); return next((x["url"].removeprefix(sv.BASE) for x in s["tabs"] if x["id"] == s["activeID"]), None)
def id_of(path): return next(x["id"] for x in state()["tabs"] if x["url"].startswith(sv.BASE + path))
def takes(on): sv.cmd({"do": "leftover", "takes": on})


def until(check, seconds=8):
    end = time.time() + seconds
    while time.time() < end:
        if check(): return True
        time.sleep(0.1)
    return bool(check())


def link(path, seconds=8):
    """A link from another app, and what its page handed on, once it has."""
    before = len(handed())
    sv.cmd({"do": "windows", "action": "link", "url": f"{sv.BASE}{path}"})
    until(lambda: len(handed()) > before, seconds)
    return handed()[before:]


def still(there):
    """Whether it is there after every wait a page is given has gone by."""
    time.sleep(2.5)
    return there()


def launch(little):
    subprocess.run(["defaults", "write", sv.SUITE, "links.little", "-bool", "true" if little else "false"], check=True)
    sv.launch()
    # With no page, there is no site to have allowed: that is asked each time.
    sv.cmd({"do": "leftover", "wait": 1.0, "yes": True})


def world(little):
    sv.setup()
    apps = "".join(f"<string>{a}</string>" for a in APPS)
    subprocess.run(["defaults", "write", sv.SUITE, "privacy.appSites", "-dict", "127.0.0.1", f"<array>{apps}</array>"], check=True)
    launch(little)


def tabs_case(t):
    world(little=False)
    sv.page("read"); sv.page("invite")
    got = link("/meeting")
    t.ok("tabs: a link's page hands its link on", got == [ALLOWED], got)
    t.ok("tabs: it is left a moment first", here() == "/meeting", here())
    said = []
    gone = until(lambda: said.append(state()["announced"]) or "/meeting" not in tabs())
    said.append(state()["announced"])
    t.ok("tabs: and then goes", gone, tabs())
    t.ok("tabs: you are where you were", here() == "/invite", here())
    t.ok("tabs: said once, with what undoes it", any("brings it back" in s for s in said), said[-1])

    link("/success")
    t.ok("tabs: a page that marks its own address goes too", until(lambda: not any("/success" in u for u in tabs())), tabs())
    link("/straight")
    t.ok("tabs: and one that never was a page", until(lambda: len(tabs()) == 2), tabs())

    sv.sp("select", id=id_of("/invite")); time.sleep(0.5)
    before = len(handed())
    sv.cmd({"do": "tap", "id": id_of("/invite"), "selector": "#go"})
    t.ok("tabs: a page's own link hands on", until(lambda: handed()[before:] == [ALLOWED]), handed()[before:])
    t.ok("tabs: its tab goes, and the page with the link stays", until(lambda: tabs() == ["/read", "/invite"]) and here() == "/invite", tabs())

    # Gone to another tab meanwhile: nothing comes forward.
    link("/meeting")
    sv.sp("select", id=id_of("/read"))
    until(lambda: "/meeting" not in tabs())
    t.ok("tabs: gone elsewhere since, you stay there", here() == "/read" and "/meeting" not in tabs(), (here(), tabs()))

    takes(False)
    link("/meeting")
    t.ok("tabs: turned down by the app, it stays", still(lambda: "/meeting" in tabs()), tabs())
    takes(True)
    sv.sp("close", id=id_of("/meeting"))

    for path, name in [("/call", "a phone link's page"), ("/twice", "a page that asks twice")]:
        link(path)
        t.ok(f"tabs: {name} stays", still(lambda: path in tabs()), tabs())
        sv.sp("close", id=id_of(path))
    link("/button")
    sv.cmd({"do": "tap", "id": id_of("/button"), "selector": "body"})
    t.ok("tabs: a page you clicked in stays", still(lambda: "/button" in tabs()), tabs())
    sv.sp("close", id=id_of("/button"))
    link("/tall")
    sv.cmd({"do": "wheel", "id": id_of("/tall"), "dy": -300})
    t.ok("tabs: a page you scrolled stays", still(lambda: "/tall" in tabs()), tabs())
    sv.sp("close", id=id_of("/tall"))
    sv.page("meeting")
    t.ok("tabs: one you opened yourself stays", still(lambda: "/meeting" in tabs()), tabs())
    sv.sp("close", id=id_of("/meeting"))

    # Only a pin beside it: back to the pin, not to an empty tab.
    sv.cmd({"do": "pin", "id": id_of("/invite")})
    sv.sp("close", id=id_of("/read"))
    sv.sp("select", id=id_of("/invite"))
    link("/meeting")
    t.ok("tabs: with only a pin beside it, back to the pin", until(lambda: "/meeting" not in tabs()) and tabs() == ["/invite"], (here(), tabs()))
    sv.quit()

    # The only tab: the empty one a window starts with takes the link.
    world(little=False)
    link("/meeting")
    alone = tabs()
    t.ok("tabs: the last tab leaves an empty one", until(lambda: "/meeting" not in tabs()) and alone == ["/meeting"] and len(tabs()) == 1, (alone, tabs()))


def back_case(t):
    world(little=False)
    sv.page("read")
    link("/button")
    until(lambda: "/button" not in tabs())
    before = len(handed())
    sv.sp("reopen")
    t.ok("back: ⇧⌘T brings the page back", until(lambda: here() == "/button"), tabs())
    t.ok("back: and it hands nothing on by itself", until(lambda: handed()[before:] == [HELD]), handed()[before:])
    t.ok("back: nor does it go again", still(lambda: "/button" in tabs()), tabs())
    sv.quit(); launch(little=False)
    if here() != "/button": sv.sp("select", id=id_of("/button"))
    t.ok("back: nor after a relaunch", until(lambda: HELD in handed()) and ALLOWED not in handed(), handed())
    before = len(handed())
    sv.cmd({"do": "tap", "id": id_of("/button"), "selector": "#go"})
    t.ok("back: its button pressed, it does", until(lambda: handed()[before:] == [ALLOWED]), handed()[before:])
    t.ok("back: and it is yours, so it stays", still(lambda: "/button" in tabs()), tabs())

    # Its tab is on the app's own link by the time it goes.
    had = tabs()
    link("/straight")
    until(lambda: tabs() == had)
    sv.sp("reopen")
    said = lambda: sv.cmd({"do": "leftover"})["failure"]
    t.ok("back: one that never was a page says why it is empty", until(lambda: "another app" in said()), said())
    t.ok("back: at the address you were sent, not the app's own link", here() == "/straight", here())

    # A page that never came, its server down: asked for again, not white.
    port = free_port()
    had = tabs()
    sv.cmd({"do": "windows", "action": "link", "url": f"http://127.0.0.1:{port}/later"})
    t.ok("back: a server that is down says so", until(lambda: said() != ""), said())
    sv.sp("close", id=state()["activeID"])
    until(lambda: tabs() == had)
    up = http.server.ThreadingHTTPServer(("127.0.0.1", port), sv.H)
    threading.Thread(target=up.serve_forever, daemon=True).start()
    sv.sp("reopen")
    title = lambda: next((x.get("title") for x in state()["tabs"] if x["id"] == state()["activeID"]), "")
    t.ok("back: and its page comes, once the server is up", until(lambda: title() == "/later"), title())
    up.shutdown()


def little_case(t):
    world(little=True)
    sv.page("popup")
    link("/read", seconds=2)
    t.ok("little: a small window that hands nothing on stays", still(lambda: littles() == ["/read"]), littles())
    sv.cmd({"do": "little", "what": "close"})
    got = link("/meeting")
    t.ok("little: a link hands on from its small window", got == [ALLOWED] and littles() == ["/meeting"], (got, littles()))
    t.ok("little: which goes", until(lambda: littles() == []), littles())
    sv.sp("reopen")
    t.ok("little: ⇧⌘T brings its page back, in the row", until(lambda: "/meeting" in tabs()), tabs())
    t.ok("little: where it stays", still(lambda: "/meeting" in tabs() and littles() == []) and handed()[-1] == HELD, (tabs(), handed()))

    sv.sp("select", id=id_of("/popup"))
    opened = sv.page("read")
    sv.cmd({"do": "little", "what": "lift", "id": opened}); time.sleep(1)
    before = len(handed())
    sv.cmd({"do": "little", "what": "go", "url": f"{sv.BASE}/meeting"})
    until(lambda: len(handed()) > before)
    t.ok("little: a tab lifted into one stays", still(lambda: littles() == ["/meeting"]), littles())
    sv.cmd({"do": "little", "what": "close"}); time.sleep(0.5)

    before = len(handed())
    sv.cmd({"do": "launcher", "action": "on"}); sv.cmd({"do": "launcher", "action": "little"})
    sv.cmd({"do": "launcher", "action": "fire"}); time.sleep(0.5)
    sv.cmd({"do": "launcher", "action": "type", "text": f"{sv.BASE}/meeting"}); time.sleep(0.8)
    sv.cmd({"do": "launcher", "action": "submit"})
    until(lambda: len(handed()) > before)
    t.ok("little: an address typed over another app stays", still(lambda: littles() == ["/meeting"]), littles())
    sv.cmd({"do": "little", "what": "close"}); time.sleep(0.5)

    # A page's own pop-up window.
    sv.sp("select", id=id_of("/popup")); time.sleep(0.5)
    windows = lambda: len(sv.cmd({"do": "windows"})["windows"])
    count, had, before = windows(), tabs().count("/meeting"), len(handed())
    sv.cmd({"do": "tap", "id": id_of("/popup"), "selector": "#go"})
    t.ok("little: a pop-up window's page hands on", until(lambda: windows() == count + 1) and until(lambda: handed()[before:] == [ALLOWED]),
         (windows(), handed()[before:]))
    t.ok("little: and the window goes", until(lambda: windows() == count), windows())
    sv.sp("reopen", window=1)
    t.ok("little: ⇧⌘T brings its page back where it was opened from", until(lambda: tabs().count("/meeting") == had + 1), tabs())


t = sv.T()
try:
    for name, case in [("tabs", tabs_case), ("back", back_case), ("little", little_case)]:
        if not ONLY or name in ONLY: case(t)
finally:
    t.done()
    sv.finish()
sys.exit(1 if t.failed else 0)
