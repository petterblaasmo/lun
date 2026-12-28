#!/usr/bin/env python3
"""Watch This…, in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/page_watch.py`. The pages are
this script's own, on this Mac; nothing leaves it, nothing is shown, and what
would have been notifications is only written down. PageWatchTests holds what
a look makes of a part; this holds the picking, the looks at a real page out
of sight, signed out and signed in, and what is said.
"""
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("page-watch")
t = sv.T()

PRICE, GONE, STATUS, OPEN = "1 290 kr", False, 200, True
hits, cookies = [], []


class H(BaseHTTPRequestHandler):
    def do_GET(self):
        hits.append(self.path)
        signed = "me=1" in (self.headers.get("Cookie") or "")
        cookies.append(signed)
        body, extra = "", []
        if self.path == "/shop":
            part = "" if GONE else f"<p id=price>{PRICE}</p>"
            body = f"<title>Kettle</title><h1>Kettle</h1>{part}<img src=/picture.png><p>Free delivery</p>"
        elif self.path == "/late":
            # Built by a script, drawn on an animation frame, as many are.
            body = (f"<title>Late</title><div id=app>Loading</div><script>setTimeout(()=>requestAnimationFrame(()=>"
                    f"{{app.innerHTML='<b class=price>{PRICE}</b>'}}),900)</script>")
        elif self.path == "/shadow":
            body = (f"<title>Shadow</title><x-price id=host></x-price><script>host.attachShadow({{mode:'open'}})"
                    f".innerHTML='<style>i{{color:red}}</style><div><i>Now</i><b>{PRICE}</b></div>'</script>")
        elif self.path == "/clock":
            body = f"<title>Clock</title><p id=now>{time.time_ns()}</p>"
        elif self.path == "/orders":
            extra = [("Set-Cookie", "me=1; Path=/")] if OPEN and not signed and len(hits) < 2 else []
            body = (f"<title>Orders</title><p id=order>{'On its way' if PRICE == '1 290 kr' else 'Delivered'}</p>" if (signed or extra) and OPEN
                    else "<title>Sign in</title><input type=password style='width:200px;height:30px'>")
        else:
            body = "<title>Other</title><p>Nothing here"
        data = ("<!doctype html><meta charset=utf-8>" + body).encode()
        self.send_response(STATUS)
        for name, value in extra: self.send_header(name, value)
        self.send_header("Content-Type", "text/html"); self.send_header("Content-Length", str(len(data))); self.end_headers()
        self.wfile.write(data)

    def log_message(self, *a): pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), H)
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{srv.server_port}"


def pw(action="state", **f): return sv.cmd({"do": "pagewatch", "action": action, **f})
def said(): return [(n["title"], n["body"]) for n in sv.cmd({"do": "notifications"})["recorded"] if n["kind"] == "watch"]


def visit(path):
    global page
    hits.clear(); cookies.clear()
    page = sv.sp("open", url=BASE + path)["resultID"]; time.sleep(1.2)


def menu():
    """The right-click menu of the page last visited."""
    return sv.cmd({"do": "linkmenu", "id": page, "x": 60, "y": 260, "pick": "none"})["menu"]


def settled(count, tries=60):
    """Until so many are watched and no page is open out of sight."""
    for _ in range(tries):
        st = pw()
        if len(st["watches"]) == count and st["house"] == 0: return st
        time.sleep(0.5)
    return pw()


try:
    sv.setup(sidebar=True); sv.launch()

    visit("/shop")
    t.ok("a web page can be watched", pw()["can"])
    lines = menu()
    t.ok("its right-click menu has Watch This…", "Watch This…" in lines, lines)
    x, y = map(float, sv.ev(page, "(()=>{const r=document.getElementById('price').getBoundingClientRect();return (r.left+9)+' '+(r.top+9)})()").split())
    sv.cmd({"do": "linkmenu", "id": page, "x": x, "y": y, "pick": "Watch This…"}); time.sleep(0.8)
    on = sv.cmd({"do": "eval", "id": page, "js": "(window.__lunPicker ? 'picking ' : '') + (window.__lunPicked || {}).id", "world": "search"}).get("value")
    t.ok("from the right-click it starts on what was clicked", on == "picking price", on)
    hits.clear(); cookies.clear()
    t.ok("the picker comes up", pw("pick", selector="#price")["picking"])
    st = settled(1); w = (st["watches"] or [{}])[0]
    t.ok("the price is watched, by its id", w.get("path") == ["#price"] and w.get("said") == "1 290 kr", st)
    t.ok("signed out, as that was enough, with nothing asked", w.get("signedIn") is False and st["asked"] == [], st)
    t.ok("one look, and no picture fetched", hits == ["/shop"], hits)
    t.ok("next look in a quarter of an hour", 800 < st["next"] <= 901, st["next"])

    st = pw("look")
    t.ok("the same: nothing is said", st["found"] == "1 290 kr" and said() == [], (st, said()))
    PRICE = "990 kr"
    st = pw("look")
    t.ok("a new price is said", said() == [("“Kettle” changed", "Was “1 290”, now “990”")], said())
    pw("look")
    t.ok("and said once", len(said()) == 1, said())
    lines = menu()
    t.ok("the page's menu can stop it", "Stop Watching “990 kr”" in lines, lines)

    GONE = True
    pw("look"); one = len(said()); pw("look")
    t.ok("gone from the page: said the second time", one == 1 and said()[-1] == ("“Kettle” changed", "“990 kr” is no longer on the page."), said())
    GONE = False
    pw("look")
    t.ok("back again: said", said()[-1][1] == "“990 kr” is back on the page.", said())

    STATUS = 503
    count = len(said()); st = pw("look")
    t.ok("a site that turns it away is no news", st["found"] == "failed" and len(said()) == count, st)
    t.ok("and is left alone for longer", 1700 < st["next"] <= 1801, st["next"])
    STATUS = 200
    pw("look")

    hits.clear()
    pw("power", low=True)
    st = pw("age", seconds=1000); time.sleep(3)
    t.ok("Low Power Mode: no look", st["next"] == -1 and hits == [], (st["next"], hits))
    pw("power", low=False); time.sleep(4)
    t.ok("and the one due comes after it", hits == ["/shop"], hits)
    settled(1)

    # Over a relaunch.
    sv.quit(); sv.launch()
    st = pw()
    t.ok("kept over a relaunch", [x["said"] for x in st["watches"]] == ["990 kr"], st)
    t.ok("not looked at while Lun is still opening", st["next"] > 20, st["next"])
    pw("open"); time.sleep(2)
    t.ok("Open Page goes to it", pw()["front"] == BASE + "/shop", pw())

    pw("age", seconds=31 * 86400); time.sleep(2)
    st = pw()
    t.ok("a month on it stops, and says so", st["watches"] == [] and said()[-1][0] == "No longer watching “Kettle”", (st, said()))
    t.ok("with nothing watched there is no timer", st["next"] == -1, st["next"])

    # A probe's own tab is hidden and gets no animation frame, so what the
    # page would have drawn is put there by hand. The look has to wait for it.
    visit("/late"); sv.ev(page, f"document.getElementById('app').innerHTML = '<b class=price>{PRICE}</b>'")
    pw("pick", selector="#app b"); st = settled(1)
    t.ok("a page built on an animation frame is read once it is there", [x["said"] for x in st["watches"]] == [PRICE], st)
    pw("stop")
    visit("/shadow"); pw("pick", selector="#host", inner="b"); st = settled(1)
    t.ok("a part inside a component", [(x["said"], len(x["path"])) for x in st["watches"]] == [(PRICE, 2)], st)
    pw("stop")

    visit("/clock"); pw("pick", selector="#now"); time.sleep(8)
    st = settled(0)
    t.ok("a part that never holds still isn't watched, and it says why", st["watches"] == [] and "That part never holds still" in st["asked"], st)

    PRICE = "1 290 kr"
    visit("/orders"); pw("pick", selector="#order"); time.sleep(14)
    st = settled(0)
    t.ok("behind a sign-in it asks first", "Look at this page as you?" in st["asked"] and st["watches"] == [], st)
    t.ok("having looked signed out only", True not in cookies[1:], cookies)
    sv.cmd({"do": "agree", "title": "Look at this page as you?"})
    pw("pick", selector="#order"); st = settled(1, 80)
    t.ok("with a yes it is watched as you", [(x["signedIn"], x["said"]) for x in st["watches"]] == [(True, "On its way")], st)
    PRICE = "delivered"
    pw("look")
    t.ok("and its change is said", said()[-1] == ("“Orders” changed", "Was “On its way”, now “Delivered”"), said())
    OPEN = False
    pw("look"); pw("look")
    t.ok("signed out by the site: said as that", said()[-1][0] == "Sign in again to keep watching", said())
    pw("stopall")
    t.ok("no page is left open out of sight", pw()["house"] == 0)

    # A private page: no such line, and nothing to pick with.
    shy = sv.cmd({"do": "open", "url": BASE + "/shop", "private": True})["id"]; time.sleep(1.5)
    lines = sv.cmd({"do": "linkmenu", "id": shy, "x": 60, "y": 260, "pick": "none"})["menu"]
    t.ok("a private page can't be watched", lines and "Watch This…" not in lines, lines)
    t.done()
finally:
    sv.quit(); sv.wipe()
sys.exit(1 if t.failed else 0)
