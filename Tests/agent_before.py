#!/usr/bin/env python3
"""Before and after (Sources/Search/BeforeAfter.swift), in a hidden probe:
the dev page you look at is pictured as your message goes to the agent, and
once it looks different the line under it compares the two.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/agent_before.py
[PICTURES]`. With PICTURES, the window is pictured in light and dark from its
own drawing, never the screen.
"""

import os
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("agent-before")
os.environ["SEARCH_TRUST_IN_MEMORY"] = "1"
import agent_control as ac  # noqa: E402  (its helpers; its world name is put back below)

sv.use("agent-before")
ac.AGENT_SOCK = f"{sv.SUPPORT}/Agent/agent.sock"
PICTURES = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else None
t = sv.T()

PAGE = """<!doctype html><html lang=en><title>Nordlys Kaffe</title><style>
* { box-sizing: border-box } body { margin: 0; font: 16px/1.5 -apple-system, sans-serif; color: #2b211b; background: #faf6f0 }
nav { display: flex; gap: 28px; align-items: center; padding: 22px 48px } nav b { font: 600 20px Georgia, serif; margin-right: auto }
nav a { color: #6b5a4e; text-decoration: none } main { display: grid; grid-template-columns: 1.1fr 1fr; gap: 48px; padding: 40px 48px 64px; align-items: center }
h1 { font: 500 52px/1.08 Georgia, serif; margin: 0 0 18px } p { margin: 0 0 26px; color: #6b5a4e; max-width: 34em }
button { font: 600 14px -apple-system; padding: 9px 16px; border: 0; border-radius: 999px; background: #7a3e1d; color: #fff }
.art { height: 320px; border-radius: 18px; background: radial-gradient(circle at 30% 25%, #f0c48a, #b5652f 55%, #4d2715) }
.row { display: grid; grid-template-columns: repeat(3, 1fr); gap: 20px; padding: 0 48px 1200px }
.card { background: #fff; border: 1px solid #eadfd2; border-radius: 14px; padding: 18px 20px } .card h2 { font: 500 20px Georgia, serif; margin: 0 0 4px }
.card span { color: #6b5a4e; font-size: 14px } STYLE
</style><nav><b>Nordlys Kaffe</b><a href=#a>Beans</a><a href=#b>Subscriptions</a><a href=#c>Visit</a></nav>
<main><div id=hero><h1>TITLE</h1><p>Small lots, roasted on Tuesdays in Tromsø and sent the same day.</p><button id=buy>Start a subscription</button></div><div class=art id=art></div></main>
<div class=row><div class=card id=one><h2>Polarnatt</h2><span>Dark, cocoa, longP1</span></div><div class=card><h2>Sommerfjell</h2><span>Light, berries, teaP2</span></div><div class=card><h2>Hverdag</h2><span>For every morningP3</span></div></div>"""
served = {"new": False}


class Page(BaseHTTPRequestHandler):
    def do_GET(self):
        new = served["new"]
        style = "button { font-size: 18px; padding: 15px 28px; background: #2f5d50 } .art { background: radial-gradient(circle at 30% 25%, #f7e3b5, #6d8f6b 55%, #1d3b34) } .card { border-color: transparent; background: #f1e8db }" if new else ""
        body = PAGE.replace("STYLE", style).replace("TITLE", "Coffee for dark mornings" if new else "Coffee for the dark half of the year")
        for n, price in enumerate(("149", "139", "119"), 1):
            body = body.replace(f"P{n}", f" · {price} kr" if new else "")
        body = body.encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), Page)
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{srv.server_port}"


def picture(name):
    if PICTURES is None:
        return
    PICTURES.mkdir(parents=True, exist_ok=True)
    for look in ("light", "dark"):
        sv.cmd({"do": "ui", "look": look})
        time.sleep(0.8)
        sv.cmd({"do": "pages", "on": True})
        try:
            time.sleep(0.5)
            sv.cmd({"do": "picture", "path": str(PICTURES / f"{name}-{look}.png"), "page": False})
        finally:
            sv.cmd({"do": "pages", "on": False})
    sv.cmd({"do": "ui", "look": "light"})


def before(step="", **more):
    return ac.agents("before", step=step, **more).get("before", {})


def main():
    try:
        sv.setup(agents=True)
        sv.launch()
        mine = sv.sp("open", url=f"{BASE}/")["resultID"].lower()[:8]
        time.sleep(1.5)
        sv.cmd({"do": "devmode", "id": mine, "set": True})
        time.sleep(1)

        def js(code):
            return sv.cmd({"do": "eval", "id": mine, "js": code}).get("value", "")

        # ---- pictured as your message goes: Claude Code's hook
        _, launcher, requirement = ac.make_launcher()
        ac.agents("trust", client="Claude Code", requirement=requirement, dev=True)
        t.ok("nothing kept until you write to an agent", before().get("kept") == 0, before())
        started = time.time()
        said = subprocess.run([launcher, ac.HELPER, "context", "--world", sv.W], stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=20).stdout
        took = time.time() - started
        t.ok("your message goes, no slower for it", BASE in said and took < 2, (took, said))
        t.ok("and the page is pictured", ac.until(lambda: before().get("kept") == 1, 3), before())

        # ---- offered only once it looks different
        time.sleep(1.6)
        t.ok("nothing to compare yet", before()["changed"] == 0, before())
        js("document.body.dataset.seen = '1'; 1")
        time.sleep(1.8)
        t.ok("a change nobody can see is none", before()["changed"] == 0, before())
        t.ok("and there is nothing to open", not before("toggle")["comparing"], before())
        js("document.getElementById('buy').style.background = '#2f5d50'; 1")
        t.ok("a button of another colour is one", ac.until(lambda: before()["changed"] == 1, 4), before())
        js("document.getElementById('buy').style.background = ''; 1")
        t.ok("put back, it isn't", ac.until(lambda: before()["changed"] == 0, 4), before())

        # ---- the page loaded again with the agent's work in it
        served["new"] = True
        sv.cmd({"do": "devmode", "id": mine, "reload": True})
        t.ok("loaded again, different", ac.until(lambda: before()["changed"] == 1, 6), before())
        picture("before-chip")
        js("scrollTo(0, 500); 1")
        time.sleep(0.4)
        before("toggle")
        t.ok("comparing", ac.until(lambda: before()["comparing"], 3), before())
        t.ok("where it was scrolled as you wrote", js("String(scrollY)") == "0", js("String(scrollY)"))
        before("split", at=0.42)
        picture("before-after")
        # The arrows and Escape, as from the keyboard.
        ac.agents("notes", step="press", code=124, characters="\uf703")
        t.ok("the arrows move the divider", abs(before()["split"] - 0.47) < 0.01, before())
        ac.agents("notes", step="hand", x=300, y=300, click=True)
        t.ok("a press brings it there", 0.2 < before()["split"] < 0.35, before())
        ac.agents("notes", step="press", code=53, characters="\x1b")
        t.ok("Escape is done", not before()["comparing"], before())

        # ---- your next message starts over from the page as it is
        before("keep")
        t.ok("your next message starts over", ac.until(lambda: before()["changed"] == 0, 4), before())
        # ---- another page of the site has nothing from before
        js("document.getElementById('buy').style.background = 'red'; 1")
        ac.until(lambda: before()["changed"] == 1, 4)
        js("history.pushState(null, '', '/other'); 1")
        time.sleep(0.5)
        t.ok("on another address there is nothing to compare", not before("toggle")["comparing"], before())
    finally:
        try:
            ac.agents("forget")
        except Exception:
            pass
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
