#!/usr/bin/env python3
"""Notes for a coding agent (Sources/Search/AgentNotes.swift), in a hidden
probe: you point at things on a page, write what you want of each, and the
agent has them all with its next step in Lun, or with your next message.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/agent_notes.py
[PICTURES]`. With PICTURES, the window is pictured in light and dark from its
own drawing, never the screen.
"""

import json
import os
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("agent-notes")
os.environ["SEARCH_TRUST_IN_MEMORY"] = "1"
import agent_control as ac  # noqa: E402  (its Client and helpers; its world name is put back below)

sv.use("agent-notes")
ac.AGENT_SOCK = f"{sv.SUPPORT}/Agent/agent.sock"
PICTURES = next((Path(a).resolve() for a in sys.argv[1:] if a != "-v"), None)
t = sv.T()

PAGE = b"""<!doctype html><html lang=en><title>Nordlys Kaffe</title><style>
:root { color-scheme: light } * { box-sizing: border-box } body { margin: 0; font: 16px/1.5 -apple-system, sans-serif; color: #2b211b; background: #faf6f0 }
nav { display: flex; gap: 28px; align-items: center; padding: 22px 48px } nav b { font: 600 20px Georgia, serif; margin-right: auto }
nav a { color: #6b5a4e; text-decoration: none } main { display: grid; grid-template-columns: 1.1fr 1fr; gap: 48px; padding: 40px 48px 64px; align-items: center }
h1 { font: 500 52px/1.08 Georgia, serif; margin: 0 0 18px } p { margin: 0 0 26px; color: #6b5a4e; max-width: 34em }
button { font: 600 14px -apple-system; padding: 9px 16px; border: 0; border-radius: 999px; background: #7a3e1d; color: #fff }
.art { height: 320px; border-radius: 18px; background: radial-gradient(circle at 30% 25%, #f0c48a, #b5652f 55%, #4d2715) }
.row { display: grid; grid-template-columns: repeat(3, 1fr); gap: 20px; padding: 0 48px 900px }
.card { background: #fff; border: 1px solid #eadfd2; border-radius: 14px; padding: 18px 20px } .card h2 { font: 500 20px Georgia, serif; margin: 0 0 4px }
.card span { color: #6b5a4e; font-size: 14px }
</style><nav><b>Nordlys Kaffe</b><a href=#a>Beans</a><a href=#b>Subscriptions</a><a href=#c>Visit</a></nav>
<main><div id=hero><h1>Coffee for the dark half of the year</h1><p>Small lots, roasted on Tuesdays in Troms\xc3\xb8 and sent the same day.</p><button id=buy>Start a subscription</button></div><div class=art id=art></div></main>
<div class=row><div class=card id=one><h2>Polarnatt</h2><span>Dark, cocoa, long</span></div><div class=card><h2>Sommerfjell</h2><span>Light, berries, tea</span></div><div class=card><h2>Hverdag</h2><span>For every morning</span></div></div>
<input type=password id=pw aria-label=Password value=hunter2>
<script>
function Hero() {} function HomePage() {}
document.getElementById('buy')['__reactFiber$x1'] = { type: Hero, _debugSource: { fileName: 'src/components/Hero.tsx', lineNumber: 18, columnNumber: 7 },
  return: { type: HomePage, return: null } };
window.heard = [];
for (const type of ['keydown', 'mousedown', 'click', 'mousemove', 'input']) addEventListener(type, () => heard.push(type), true);
</script>"""


class Page(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(PAGE)))
        self.end_headers()
        self.wfile.write(PAGE)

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


def notes(step="", **more):
    return ac.agents("notes", step=step, **more).get("notes", {})


def main():
    a = None
    try:
        sv.setup(agents=True)
        sv.launch()
        mine = {"id": sv.sp("open", url=f"{BASE}/")["resultID"].lower()[:8]}
        time.sleep(1.5)

        def js(code):
            return sv.cmd({"do": "eval", "id": mine["id"], "js": code}).get("value", "")

        def middle(selector):
            r = json.loads(js(f"JSON.stringify(Object.values(document.querySelector('{selector}').getBoundingClientRect().toJSON()))"))
            return r[0] + r[2] / 2, r[1] + r[3] / 2

        def point(selector, up=0):
            x, y = middle(selector)
            notes("point", x=x, y=y)
            ac.until(lambda: notes().get("hover"), 3)
            for _ in range(up):
                was = notes()["hover"]
                notes("step", by=1)
                ac.until(lambda: notes().get("hover") != was, 3)
            return notes()["hover"]

        def write(text):
            notes("choose")
            ac.until(lambda: notes().get("draft"), 3)
            time.sleep(0.7)
            notes("write", text=text)

        # ---- by hand: the pointer and the keys are the notes', not the page's
        started = notes("start")
        time.sleep(0.5)
        x, y = middle("#buy")
        notes("hand", x=x, y=y)
        t.ok("the pointer over the page names what is there", ac.until(lambda: "Start a" in notes().get("hover", ""), 3), notes())
        notes("press", code=126, characters="\uf700")
        t.ok("\u2191 goes to what holds it", ac.until(lambda: notes().get("hover", "").startswith("Box"), 3), notes())
        notes("press", code=125, characters="\uf701")
        ac.until(lambda: "Start a" in notes().get("hover", ""), 3)
        notes("hand", x=x, y=y)
        notes("hand", x=x, y=y, click=True)
        t.ok("a click brings its card", ac.until(lambda: notes().get("draft", {}).get("source"), 3), notes())
        time.sleep(0.5)
        for letter in "Big":
            notes("press", code=0, characters=letter)
        t.ok("what you type is on the card", notes()["draft"].get("text") == "Big", notes())
        notes("press", code=36, characters="\r")
        t.ok("Return keeps it", ac.until(lambda: [n["text"] for n in notes()["notes"]] == ["Big"], 3), notes())
        time.sleep(0.4)
        notes("press", code=53, characters="\x1b")
        t.ok("Escape is done", ac.until(lambda: not notes().get("pointing"), 3), notes())
        t.ok("and the page heard nothing of it", js("JSON.stringify(heard)") == "[]", js("JSON.stringify(heard)"))
        notes("edit", n=1)
        notes("write", text="")
        t.ok("a note emptied is gone", notes("keep")["notes"] == [], notes())

        # ---- pointing and writing, with no agent there
        started = notes("start")
        t.ok("pointing starts", started.get("pointing"), started)
        t.ok("what is under the pointer is named", point("#buy") == "Button \u201cStart a subscription\u201d", notes())
        picture("notes-point")
        write("Make this bigger, and the only filled button on the page")
        t.ok("its card says where it is in the source", notes()["draft"].get("source") == "Hero.tsx:18", notes())
        picture("notes-write")
        kept = notes("keep")
        t.ok("kept", [n["text"][:9] for n in kept["notes"]] == ["Make this"] and not kept["draft"], kept)
        t.ok("with no agent, nobody is promised it", kept.get("goes") == "", kept)
        hover = point("#one h2", up=1)
        t.ok("\u2191 takes what holds it", hover.startswith("Box"), hover)
        write("Show the price here")
        notes("keep")
        point("#art")
        write("  ")
        t.ok("nothing written is no note", len(notes("keep")["notes"]) == 2, notes())
        point("h1")
        write("Shorter: two lines at most")
        three = notes("keep")
        t.ok("three notes, each with its element", [n["seen"] for n in three["notes"]] == [True] * 3, three)
        picture("notes-three")
        t.ok("the page heard nothing of it", js("JSON.stringify(heard)") == "[]", js("JSON.stringify(heard)"))
        notes("copy")
        copied = ac.agents().get("copied", "")
        t.ok("Copy: your words, and where each is", "1. Make this bigger" in copied and "src/components/Hero.tsx:18" in copied
             and "3. Shorter" in copied, copied[:600])

        # ---- they follow their elements
        was = notes()["boxes"][0][1]
        js("scrollTo(0, 100)")
        t.ok("scrolled, the outline goes along", ac.until(lambda: abs(notes()["boxes"][0][1] - (was - 100)) < 2, 4), notes())
        js("document.getElementById('buy').outerHTML = document.getElementById('buy').outerHTML; scrollTo(0, 0)")
        t.ok("drawn again by the page, it is found again", ac.until(lambda: len(notes()["boxes"]) == 3 and abs(notes()["boxes"][0][1] - was) < 2, 4), notes())
        edited = (notes("edit", n=2), notes("write", text="Show the price here, in the same grey"), notes("keep"))[2]
        t.ok("a note is changed in its place", edited["notes"][1]["text"].endswith("same grey"), edited)

        # ---- an agent at work has them with its next step, once you are done
        a = ac.Client("claude-code")
        threading.Thread(target=lambda: (ac.until(lambda: ac.agents().get("state") == "asking", 20), ac.agents("allow")), daemon=True).start()
        listed, err = a.tool("list_tabs")
        t.ok("not while you still point", not err and "person_notes" not in listed, listed)
        t.ok("the bar says when it has them", "next step in Lun" in notes().get("goes", ""), notes())
        picture("notes-agent")
        sv.cmd({"do": "devmode", "id": mine["id"], "set": True})
        time.sleep(1.5)
        picture("notes-dev")
        sv.cmd({"do": "devmode", "id": mine["id"], "set": False})
        notes("done")
        listed, err = a.tool("list_tabs")
        got = listed.get("person_notes", {}).get("notes", [])
        t.ok("then all three, in your words", [n["note"][:4] for n in got] == ["Make", "Show", "Shor"], listed)
        t.ok("each with what it is about", got and got[0]["source"]["file"] == "src/components/Hero.tsx" and got[0]["selector"] == "#buy"
             and got[0]["styles"], got[:1])
        t.ok("and they go from the page", notes()["notes"] == [] and notes()["boxes"] == [], notes())
        again, _ = a.tool("list_tabs")
        t.ok("only once", "person_notes" not in again, again)
        shown, err = a.tool("get_selection")
        t.ok("get_selection: a picture of each", not err and isinstance(shown, list) and sum(c["type"] == "image" for c in shown) == 3, str(shown)[:300])

        # ---- with your next message: Claude Code's hook, before each prompt
        a.close()
        ac.until(lambda: ac.agents().get("sessions") == 0, 10)
        _, launcher, requirement = ac.make_launcher()

        def context():
            run = subprocess.run([launcher, ac.HELPER, "context", "--world", sv.W], stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=20)
            return run.stdout

        notes("start")
        js("scrollTo(0, 0)")
        time.sleep(0.4)
        # Its source again, lost as the button was drawn anew above.
        js("document.getElementById('buy')['__reactFiber$x1'] = { type: Hero, _debugSource: { fileName: 'src/components/Hero.tsx', lineNumber: 18 }, return: { type: HomePage, return: null } }; 1")
        point("#buy")
        write("Make this bigger\nand rounder")
        notes("keep")
        t.ok("an agent nobody remembered gets nothing", context() == "" and len(notes()["notes"]) == 1, notes())
        ac.agents("trust", client="Claude Code", requirement=requirement, dev=False)
        said = context()
        t.ok("one you remembered has them, in your words, while you still point", "1. Make this bigger\n   and rounder" in said
             and "source: src/components/Hero.tsx:18, in Hero in HomePage" in said and "selector: #buy" in said, said)
        t.ok("without your dev servers, not your tabs", "dev server tabs" not in said, said)
        t.ok("and they go from the page", notes()["notes"] == [] and not notes()["pointing"], notes())
        t.ok("none left, it says nothing", context() == "", None)
        notes("start")
        point("h1")
        write("Shorter")
        t.ok("from then on the bar says when they go", notes("keep").get("goes") == "Claude Code gets it with your next message", notes())
        picture("notes-hook")
        ac.agents("trust", client="Claude Code", requirement=requirement, dev=True)
        said = context()
        t.ok("with your dev servers, the notes first and then your tabs", 0 < said.find("1. Shorter") < said.find("dev server tabs"), said)
        if "-v" in sys.argv:
            print(said)
        ac.agents("forget")
        a = ac.Client("claude-code")
        threading.Thread(target=lambda: (ac.until(lambda: ac.agents().get("state") == "asking", 20), ac.agents("allow")), daemon=True).start()
        a.tool("list_tabs")

        # ---- a secret
        notes("start")
        js("scrollTo(0, document.body.scrollHeight)")
        time.sleep(0.4)
        point("#pw")
        write("Move this up")
        notes("keep")
        notes("done")
        listed, _ = a.tool("list_tabs")
        t.ok("a secret field's value never goes", "Move this up" in json.dumps(listed) and "hunter2" not in json.dumps(listed), listed)
    finally:
        if a:
            a.close()
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
