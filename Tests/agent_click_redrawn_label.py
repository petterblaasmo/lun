#!/usr/bin/env python3
"""An agent's click on a button whose label the page draws again as the press
takes the focus from a field, in a hidden probe. WebKit gives such a press no
click: developer.apple.com/contact's Send message did nothing, and said
nothing (upstream #1981).

Build first (`./build.sh`), then
`/usr/bin/python3 Tests/agent_click_redrawn_label.py`. A world of its own with
coding agents on, an agent connected through `lun mcp` as one is, on pages
served from 127.0.0.1 that count what reaches their button. Nothing is shown,
and nothing leaves the Mac: the forms only say they were sent.

Checked: text typed into the message, then a click on Send message, sends the
form with exactly one click, seen again half a second later: on a page that
leaves the button alone, on one that puts a new text in its label as the
message loses the focus, on one that puts a whole new label there, and the
same inside an open shadow root, with the label in it or slotted into it. No
click is made up for a button that its own press disables or takes away, nor
for a page that answers the press itself. On a site you are asked about, the
button isn't pressed before you say Submit, and never when you don't, and one
yes sends a form that leaves its page. And of the bench's own presses, two
watched for and one made is one click, so is one that comes two seconds after
it was watched for and one made while you hold your own mouse button down, and
one only hovered before is left as WebKit has it.
"""

import json
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("agent-press")
import agent_control as ac  # noqa: E402  (its Client and helpers; its world name is put back below)

sv.use("agent-press")
SITE = "127.0.0.1"
t = sv.T()

FORM = """<form><textarea id="msg" aria-label="Message"></textarea>
  <button type="submit" aria-label="Send message" style="font-size:20px;padding:12px 40px">%s</button></form>"""
LABEL = '<span id="label">Send message</span>'
COUNT = """
var n = { presses: 0, clicks: 0, sent: 0 }, root = document;
function say() {
  document.getElementById('said').textContent = 'presses ' + n.presses + ', clicks ' + n.clicks + ', sent ' + n.sent;
}
function sent() { n.sent++; say(); }
function blurred(then) { root.getElementById('msg').addEventListener('focusout', then); }
function button() { return root.querySelector('button'); }
function label() { return root.getElementById('label') || root.host; }
function words() { label().replaceChild(document.createTextNode('Send message'), label().firstChild); }
function count() {
  button().addEventListener('mousedown', function () { n.presses++; say(); });
  button().addEventListener('click', function () { n.clicks++; say(); });
  root.querySelector('form').addEventListener('submit', function (e) { e.preventDefault(); sent(); });
}
"""


def page(script, body=FORM % LABEL):
    return f"""<!doctype html><html lang="en"><head><title>press</title></head><body>
<h1 id="said">presses 0, clicks 0, sent 0</h1>
{body}
<script>{COUNT}{script}</script></body></html>"""


def shadow(inside, words=""):
    """The form inside an open shadow root."""
    return page(f"""
var box = document.getElementById('box');
root = box.attachShadow({{ mode: 'open' }});
root.innerHTML = {(FORM % inside)!r};
count(); blurred(words);""", f'<div id="box">{words}</div>')


# What each page does with its button, and what one click there comes to.
CLICKED = {
    "still": ("a button left alone", page("count();")),
    "text": ("a new text in its label", page("count(); blurred(words);")),
    "label": ("a whole new label", page("count(); blurred(function () { label().replaceWith(label().cloneNode(true)); });")),
    "shadow": ("a new text, in an open shadow root", shadow(LABEL)),
    "slotted": ("a new text in a label slotted into one", shadow("<slot></slot>", "Send message")),
    "itself": ("a page that clicks it itself when it has to",
               page("count(); blurred(words); button().addEventListener('mouseup', function () { button().click(); });")),
}
LEFT = {
    "disabled": ("a button its press disables", "presses 1, clicks 0, sent 0",
                 page("count(); blurred(function () { words(); button().disabled = true; });")),
    "removed": ("a button its press takes away", "presses 1, clicks 0, sent 0",
                page("count(); blurred(function () { button().remove(); });")),
    "cancelled": ("a page that takes the press for itself", "presses 1, clicks 0, sent 1",
                  page("""count(); blurred(words); button().addEventListener('mousedown', function (e) {
                    e.preventDefault(); root.getElementById('msg').blur(); sent(); });""")),
    "release": ("a page that sends at the release, its label drawn again there", "presses 1, clicks 0, sent 1",
                page("count(); button().addEventListener('pointerup', function () { words(); sent(); });")),
}
PAGES = {name: said[-1] for name, said in {**CLICKED, **LEFT}.items()}
# One that tells this side of each press: while Lun asks you, the agent has no
# answer yet, and nothing else reads its tab.
PAGES["told"] = page("count(); blurred(words); button().addEventListener('mousedown', function () { fetch('/pressed'); });")
pressed = []
# And one whose form really leaves the page.
PAGES["leaves"] = page("blurred(words);", (FORM % LABEL).replace("<form>", '<form action="/gone">'))
PAGES["gone"] = "<!doctype html><title>gone</title><h1>Gone</h1>"


class Page(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/pressed":
            pressed.append(self.path)
        body = PAGES.get(self.path.split("?")[0].strip("/"))
        data = (body or "").encode()
        self.send_response(200 if body else 404)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *a):
        pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), Page)
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{srv.server_port}"
ONE = "presses 1, clicks 1, sent 1"


def counted(a):
    """What the page has counted, as the agent reads it."""
    read, _ = a.tool("read_page", page="p1")
    return next((n["name"] for n in read["nodes"] if n["role"] == "heading"), None)


def settled(a, want):
    """The count once it is what is wanted, or after two seconds, and again
    half a second later: a second click would have come by then."""
    ac.until(lambda: counted(a) == want, within=2)
    first = counted(a)
    time.sleep(0.5)
    return [first, counted(a)]


def filled(a):
    """The message typed into, so it has the focus: the button's handle."""
    read, _ = a.tool("read_page", page="p1")
    out, err = a.tool("type", element=ac.node(read, "textbox", "Message")["element"], text="hello")
    if err:
        t.ok("the message typed", False, out)
    read, _ = a.tool("read_page", page="p1")
    return ac.node(read, "button", "Send message")["element"]


def call(client, tool, **args):
    """Sent, not waited for: answered later with `client.answer`."""
    return client.send("tools/call", {"name": tool, "arguments": args})


def questions():
    return ac.agents().get("ask", {}).get("questions", [])


# What WebKit sends for a press while a button of your own mouse is down: the
# release comes as a move, then as a mouseup (no pointerup).
HELD = """(function () {
  var b = button(), r = b.getBoundingClientRect();
  function send(Kind, type) {
    label().dispatchEvent(new Kind(type, { bubbles: true, cancelable: true, composed: true, buttons: 1,
      clientX: r.left + r.width / 2, clientY: r.top + r.height / 2 }));
  }
  send(PointerEvent, 'pointerdown'); send(MouseEvent, 'mousedown');
  document.getElementById('msg').blur();
  send(PointerEvent, 'pointermove'); send(MouseEvent, 'mouseup');
})()"""


def bench(hows, wait=0.0, held=False):
    """With the bench's own page scripts, in a tab of yours: the message
    focused, the button touched in each of these ways, then pressed for real
    once, so many seconds later. `held`: as if you held your mouse down, by
    the events that gives, as no test may press your mouse."""
    tab = sv.sp("open", url=f"{BASE}/text")["resultID"]
    ac.until(lambda: sv.ev(tab, "document.readyState === 'complete' && typeof n === 'object'"))
    read = sv.cmd({"do": "page", "id": tab, "script": "read", "snap": 1})["value"]
    at = [n["name"] for n in json.loads(read)["nodes"]].index("Send message")
    sv.ev(tab, "document.getElementById('msg').focus()")
    for how in hows:
        sv.cmd({"do": "page", "id": tab, "script": "touch", "snap": 1, "index": at, "how": how})
    time.sleep(wait)
    if held:
        sv.ev(tab, HELD)
    else:
        sv.cmd({"do": "tap", "id": tab, "selector": "button"})
    time.sleep(0.7)
    return sv.ev(tab, "document.getElementById('said').textContent")


def main():
    a = None
    try:
        sv.setup(agents=True)
        sv.launch()
        a = ac.Client("claude-code")
        n = call(a, "open_tab", url=f"{BASE}/still")
        ac.until(lambda: ac.agents().get("state") == "asking")
        ac.agents("allow")
        opened, err = ac.said("open_tab", {}, a.answer(n))
        t.ok("its tab opens", not err and opened.get("page") == "p1", opened)

        for name, (what, _) in CLICKED.items():
            a.tool("navigate", page="p1", url=f"{BASE}/{name}")
            out, err = a.tool("click", element=filled(a))
            seen = settled(a, ONE)
            t.ok(f"{what}: one click, one form sent, and no more later", not err and seen == [ONE, ONE], [seen, out])

        for name, (what, want, _) in LEFT.items():
            a.tool("navigate", page="p1", url=f"{BASE}/{name}")
            out, err = a.tool("click", element=filled(a))
            seen = settled(a, want)
            t.ok(f"{what}: no click made up for it", not err and seen == [want, want], [seen, out])

        a.tool("navigate", page="p1", url=f"{BASE}/text")
        for _ in range(2):
            a.tool("click", element=filled(a))
        two = "presses 2, clicks 2, sent 2"
        seen = settled(a, two)
        t.ok("typed and clicked twice over: two clicks, two sent", seen == [two, two], seen)

        # Asked about first: the press, and so any click for it, waits for
        # your answer.
        ac.agents("asksite", site=SITE, on=True, patience=30)
        none = "presses 0, clicks 0, sent 0"
        for allow in (True, False):
            a.tool("navigate", page="p1", url=f"{BASE}/told")
            pressed.clear()
            n = call(a, "click", element=filled(a))
            up = ac.until(questions)
            time.sleep(0.5)
            t.ok("asked about: nothing pressed while the question is up", up and not pressed, [questions(), pressed])
            ac.agents("lineask", id=ac.agents().get("workingOn"), allow=allow)
            out, err = ac.said("click", {}, a.answer(n))
            if allow:
                seen = settled(a, ONE)
                t.ok("Submit: one click, one form sent", not err and seen == [ONE, ONE], [seen, out])
            else:
                seen = settled(a, none)
                t.ok("Don't: never pressed, nothing sent", err and ac.code(out) == "declined" and seen == [none, none], [seen, out])
        # One yes is for the form too, as it leaves by the made-up click.
        a.tool("navigate", page="p1", url=f"{BASE}/leaves")
        n = call(a, "click", element=filled(a))
        ac.until(questions)
        ac.agents("lineask", id=ac.agents().get("workingOn"), allow=True)
        out, err = ac.said("click", {}, a.answer(n))
        t.ok("Submit: a form that leaves its page goes, asked about once",
             not err and "/gone" in out.get("url", "") and not questions(), [out, questions()])
        ac.agents("asksite", site=SITE, on=False)

        seen = bench(["click", "click"])
        t.ok("two presses watched for, one made: one click", seen == ONE, seen)
        # On a busy Mac the press can be this long in coming.
        seen = bench(["click"], wait=2)
        t.ok("a press two seconds after it was watched for: one click", seen == ONE, seen)
        seen = bench(["click"], held=True)
        t.ok("pressed while you hold your own mouse button down: one click", seen == ONE, seen)
        lost = "presses 1, clicks 0, sent 0"
        seen = bench(["hover"])
        t.ok("only hovered before: the press is left as WebKit has it", seen == lost, seen)
    finally:
        if a:
            a.close()
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
