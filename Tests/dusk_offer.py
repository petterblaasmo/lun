#!/usr/bin/env python3
"""The one offer to darken a page that stays bright (DuskOffer.swift), in the
real app.

Build first (`./build.sh`), then `python3 Tests/dusk_offer.py [PICTURES_DIR]`.
It uses the split suite's harness: started hidden, in a world of its own,
everything removed afterwards. Over which page it may come up, and when, is
DuskOfferTests' part; this is a page really coming in, looked at and asked
about, and what the answers do to it. LUN_COST=1 also says what a look at a
page costs. With a folder, the offer is pictured over a page there.
"""
import ctypes
import os
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("dusk-offer")
PICTURES = sys.argv[1] if len(sys.argv) > 1 else None

# A made-up shop, all white, with no dark look of its own.
SHOP = """<style>
body{margin:0;background:#fff;color:#222;font:16px -apple-system}
header{display:flex;gap:28px;align-items:center;padding:20px 48px;border-bottom:1px solid #e6e6e6}
header b{font-size:20px} main{padding:36px 48px} h1{font-size:34px;margin:0 0 8px}
.g{display:grid;grid-template-columns:repeat(4,1fr);gap:22px;margin-top:26px}
.c{border:1px solid #e6e6e6;border-radius:12px;padding:14px} .c i{display:block;height:120px;border-radius:8px}
</style><header><b>Fjell &amp; Fjord</b><span>Tents</span><span>Boots</span><span>Maps</span></header>
<main><h1>Everything for a week outside</h1><p>Free delivery from 500 kr. Open until six today.</p><div class=g>""" + "".join(
    f"<div class=c><i style='background:{c}'></i><p><b>{n}</b><br>{p} kr</p></div>"
    for n, p, c in [("Two-person tent", "2 490", "#cfe3d6"), ("Wool socks", "189", "#f0dcc8"), ("Map, 1:50 000", "219", "#d5dff0"),
                    ("Head torch", "449", "#efe4b8"), ("Rucksack, 45 l", "1 390", "#e3d3ea"), ("Rain jacket", "1 790", "#cfe7ea"),
                    ("Stove", "690", "#f1d3d0"), ("Flask", "329", "#dcdcdc")]) + "</div></main>"

PAGES = {
    "/shop": SHOP,
    "/dark": "<style>body{background:#fff;color:#222}@media (prefers-color-scheme: dark){body{background:#111;color:#eee}}</style>"
             "<h2>Dark by itself</h2>",
    "/search": "<h2>Search</h2><input id=q><script>document.getElementById('q').focus()</script>",
}


class H(BaseHTTPRequestHandler):
    def do_GET(self):
        body = f"<!doctype html><title>{self.path.strip('/').title()}</title>{PAGES.get(self.path, '')}".encode()
        self.send_response(200); self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)

    def log_message(self, *a): pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), H)
threading.Thread(target=srv.serve_forever, daemon=True).start()
# What Always turns on, as Settings has it.
ROW = "Darken pages that stay light"
# Two sites, one server: what a site measured, and its Boost, go by its host.
ONE = f"http://localhost:{srv.server_port}"
TWO = f"http://127.0.0.1:{srv.server_port}"


def offer(**f): return sv.cmd({"do": "duskoffer", **f})
def open_(url):
    id = sv.sp("open", url=url)["resultID"]; time.sleep(0.5); return id
def asked(within=5):
    """The offer once it is up, or as it stands when it hasn't come."""
    until = time.time() + within
    while time.time() < until:
        now = offer()
        if now["up"]: return now
        time.sleep(0.1)
    return offer()
def heard(press=None):
    """The window as VoiceOver meets it, or a button of it pressed by its
    name. The bench hears a window only with the welcome up, which lies over
    what is there and takes nothing of it away."""
    sv.cmd({"do": "ui", "welcome": True}); time.sleep(0.5)
    try: return sv.cmd({"do": "welcome", **({"press": press} if press else {})}).get("heard")
    finally: sv.cmd({"do": "ui", "welcome": False}); time.sleep(0.5)
def dusked(id, on=True):
    for _ in range(30):
        if next(x for x in sv.cmd({"do": "tabs"})["tabs"] if x["id"] == id)["dusked"] == on: return True
        time.sleep(0.1)
    return False


def rules(t):
    sv.setup()
    subprocess.run(["defaults", "write", sv.SUITE, "look", "-string", "light"])
    sv.launch()
    offer(asks=True, waits=[0.4, 1.0], stays=[30, 30])

    open_(f"{ONE}/shop"); time.sleep(1.6)
    s = offer()
    t.ok("Lun light: a white page is as it should be, and isn't even looked at", not s["up"] and s["measured"] is None, s)

    sv.cmd({"do": "ui", "look": "dark"}); time.sleep(0.6)
    open_(f"{TWO}/dark"); time.sleep(1.6)
    s = offer()
    t.ok("Lun dark: a page dark by itself is looked at once and left", not s["up"] and s["measured"] is True, s)
    open_(f"{ONE}/search"); time.sleep(1.6)
    s = offer()
    t.ok("a page with the caret in a box is left alone", not s["up"] and s["measured"] is None, s)

    shop = open_(f"{ONE}/shop")
    s = asked()
    t.ok("a white page: the question", s["up"] == "localhost" and s["offered"] and not s["said"], s)
    t.ok("nothing done to the page by asking", not s["on"] and not s["boosted"], s)
    open_(f"{TWO}/dark"); time.sleep(0.3)
    t.ok("another tab, and it is gone", not offer()["up"], offer())
    open_(f"{ONE}/shop"); time.sleep(1.6)
    t.ok("the next white page: never again", not offer()["up"], offer())
    sv.quit(); sv.launch()
    offer(asks=True, waits=[0.4, 1.0])
    t.ok("…nor after a relaunch", offer()["offered"], offer())
    open_(f"{ONE}/shop"); time.sleep(1.6)
    t.ok("…on the same page", not offer()["up"] and offer()["measured"] is None, offer())

    offer(forget=True, stays=[30, 30])
    shop = open_(f"{ONE}/shop")
    t.ok("asked again, for the answers", asked()["up"] == "localhost")
    names = [e["label"] for e in heard()]
    t.ok("read out: the question, then its three answers",
         "Darken this page?" in names and [n for n in names if n in ("No", "Always", "Try")] == ["No", "Always", "Try"], names)
    heard(press="Try"); s = offer()
    t.ok("Try: this site dark, as from the View menu", s["boosted"] and not s["on"] and dusked(shop), s)
    t.ok("…and says how it is taken back", s["said"] == "localhost is dark now. ⇧⌘D turns it back", s["said"])
    sv.cmd({"do": "boost", "host": "localhost", "dark": False}); time.sleep(0.4)
    t.ok("taken back", dusked(shop, False))

    offer(forget=True)
    first = open_(f"{ONE}/shop")
    t.ok("asked again", asked()["up"] == "localhost")
    heard(press="Always"); s = offer()
    t.ok("Always: pages that stay light are darkened, this one at once", s["on"] and not s["boosted"] and dusked(first), s)
    t.ok("…and says where the switch is", s["said"].startswith("Bright pages go dark now. Settings"), s["said"])
    dark = open_(f"{TWO}/dark")
    t.ok("…a page dark by itself is left", dusked(dark, False))
    sv.quit(); sv.launch()
    t.ok("…kept for the next launch", offer()["on"], offer())
    page = open_(f"{ONE}/shop")
    t.ok("…and a white page is darkened in it", dusked(page))
    row = lambda: next((e for e in heard() if e["label"].startswith(ROW)), None)
    sv.cmd({"do": "ui", "show": "search://settings/appearance"}); time.sleep(1)
    on = row()
    t.ok("its row is in Settings › Appearance, on", on and on["value"] == "On", on)
    heard(press=on["label"]); time.sleep(0.6)
    t.ok("off again from there, and the row goes", not offer()["on"] and row() is None, (offer()["on"], row()))
    sv.sp("select", id=page)
    t.ok("…the page white again", dusked(page, False))
    sv.quit(); sv.launch()
    t.ok("…off for the next launch too, and not asked about again", not offer()["on"] and offer()["offered"], offer())

    offer(asks=True, forget=True, waits=[0.4, 1.0], stays=[1.2, 1.2])
    open_(f"{ONE}/shop")
    t.ok("unanswered, it waits", asked()["up"] == "localhost")
    time.sleep(1.6)
    t.ok("…and goes", not offer()["up"], offer())
    sv.quit()


def cost():
    """What one look takes: how long it is waited for, the main thread's work
    for it, and every process's, from their own clocks over many."""
    responsible = ctypes.CDLL("/usr/lib/libSystem.B.dylib").responsibility_get_pid_responsible_for_pid
    def spent():
        # The app and the WebKit processes it answers for (as
        # closed_process.py): another probe's are never counted.
        app = next(iter(sv.pids()))
        out = subprocess.run(["ps", "-axo", "pid=,time=,command="], capture_output=True, text=True).stdout
        total = {}
        for line in out.splitlines():
            pid, clock, command = line.split(None, 2)
            if pid == app: name = "app"
            elif "com.apple.WebKit" in command and responsible(int(pid)) == int(app): name = command.rsplit(".", 1)[-1].split()[0]
            else: continue
            m, s = clock.split(":")[-2:]
            total[name] = total.get(name, 0) + int(m) * 60 + float(s)
        return total
    sv.setup()
    subprocess.run(["defaults", "write", sv.SUITE, "look", "-string", "dark"])
    sv.launch()
    open_(f"{ONE}/shop"); time.sleep(4)
    offer(looks=1)
    n = 200
    start = spent(); s = offer(looks=n); end = spent()
    waited = sorted(s["waited"])
    print(f"a look, over {n}: waited for {waited[n // 2]:.1f} ms (longest {waited[-1]:.1f}), "
          f"{s['mainThread']:.2f} ms of the main thread; light: {s['light']}")
    print("processor time a look, by process:", {k: f"{(end[k] - start.get(k, 0)) / n * 1000:.2f} ms" for k in end})
    sv.quit()


def shot(name):
    for _ in range(2):
        sv.cmd({"do": "layershot", "path": f"{PICTURES}/{name}", "frames": 1, "stage": True, "wide": True, "appearance": "dark"}); time.sleep(0.5)
    os.replace(f"{PICTURES}/{name}-00.png", f"{PICTURES}/{name}.png")


def pictures():
    """The question over a white page, and what it says once answered, with
    the tabs down the side and across the top, and as narrow as a window goes."""
    Path(PICTURES).mkdir(parents=True, exist_ok=True)
    for sidebar in (True, False):
        sv.setup(sidebar=sidebar)
        subprocess.run(["defaults", "write", sv.SUITE, "look", "-string", "dark"])
        sv.launch()
        where = "side" if sidebar else "top"
        for width in ([1180, 640] if sidebar else [1180]):
            sv.cmd({"do": "resize", "width": width, "height": 760, "steps": 1}); time.sleep(0.6)
            for answer in (None, "try", "always"):
                if answer and (width != 1180 or not sidebar): continue
                offer(asks=True, forget=True, waits=[0.3, 0.6], stays=[60, 60])
                open_(f"{ONE}/shop"); asked()
                if answer: offer(answer=answer)
                time.sleep(1.2)
                shot(f"offer-{where}-{width}" + (f"-{answer}" if answer else ""))
                if answer == "always":
                    sv.cmd({"do": "ui", "show": "search://settings/appearance"}); time.sleep(1.2)
                    shot("always-in-settings")
                sv.cmd({"do": "ui", "dusk": False}); sv.cmd({"do": "boost", "host": "localhost", "dark": False}); time.sleep(0.3)
        sv.quit()


def main():
    t = sv.T()
    try:
        rules(t)
        if os.environ.get("LUN_COST") == "1": cost()
        if PICTURES: pictures()
    finally:
        t.done()
        sv.finish()
    return 1 if t.failed else 0


if __name__ == "__main__":
    sys.exit(main())
