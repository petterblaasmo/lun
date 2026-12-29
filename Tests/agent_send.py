#!/usr/bin/env python3
"""Send to Agent and Copy for Agent (Sources/Search/AgentPicks.swift): a real
right-click in an agent's tab in your window, the item chosen from the page's
own menu, and what get_selection then gives the agent — the element's
details, its source as React or Svelte keeps it, a picture, and a handle it
can click straight away.

    /usr/bin/python3 Tests/agent_send.py
"""

import json
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402
import agent_control as ac  # noqa: E402  (its Client and helpers; its world name is put back below)

sv.use("agent-send")
ac.AGENT_SOCK = f"{sv.SUPPORT}/Agent/agent.sock"
from agent_control import Client, agents, code, until  # noqa: E402

t = sv.T()
# With a folder, the agent's picker is pictured in light and dark from the
# window's own drawing, never the screen.
PICTURES = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else None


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
            sv.cmd({"do": "picture", "path": str(PICTURES / f"{name}-{look}.png")})
        finally:
            sv.cmd({"do": "pages", "on": False})
    sv.cmd({"do": "ui", "look": "light"})

# Two cards, each with its source as a framework would keep it in a
# development build: React's fiber with _debugSource, Svelte's meta.
CARDS = b"""<!doctype html><html lang=en><title>Pricing</title><style>
body { margin: 0; font: 16px -apple-system, sans-serif } main { display: flex; gap: 24px; padding: 40px }
.card { width: 260px; padding: 20px; border-radius: 12px; background: #f4f4f5 } .price { font-weight: 700 }
</style><main>
<div class=card id=team><h2>Team</h2><p class=price>$18/mo</p><button id=buy>Choose Team</button></div>
<div class=card id=solo data-sentry-component="SoloCard"><h2>Solo</h2><p class=price>$9/mo</p>
<label>Password <input type=password id=pw value="hunter2"></label></div>
<p id=said></p>
</main><script>
function Card() {} function Pricing() {}
const team = document.getElementById('team');
team['__reactFiber$x1'] = { type: Card, _debugSource: { fileName: 'src/components/Card.tsx', lineNumber: 7, columnNumber: 5 },
  return: { type: Pricing, return: null } };
document.getElementById('solo').__svelte_meta = { loc: { file: 'src/lib/Solo.svelte', line: 12, column: 3 } };
document.getElementById('buy').onclick = () => document.getElementById('said').textContent = 'chosen';
</script>"""


class Page(BaseHTTPRequestHandler):
    def do_GET(self):
        body, status = (CARDS, 200) if self.path == "/cards" else (b"not here", 404)
        self.send_response(status)
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), Page)
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{srv.server_port}"


def main():
    a = None
    try:
        sv.setup(agents=True)
        sv.launch()
        a = Client("claude-code")
        threading.Thread(target=lambda: (until(lambda: agents().get("state") == "asking", 20), agents("allow")),
                         daemon=True).start()
        opened, err = a.tool("open_tab", url=f"{BASE}/cards", live=True)
        page = opened.get("page", "")
        t.ok("a tab of its own, signed in as you", not err and page, opened)
        nothing, err = a.tool("get_selection")
        t.ok("get_selection: nothing sent yet", err and code(nothing) == "nothing_sent", nothing)
        # A real right-click, in a tab of yours: the page's own menu.
        yours = sv.cmd({"do": "open", "url": f"{BASE}/cards"})
        time.sleep(1.5)
        heading_box = sv.cmd({"do": "eval", "id": yours["id"], "js":
                              "JSON.stringify(Object.values(document.querySelector('#team h2').getBoundingClientRect().toJSON()))"})
        box = json.loads(heading_box.get("value", "[0,0,0,0,0,0,0,0]"))
        menu = sv.cmd({"do": "linkmenu", "id": yours["id"], "x": box[0] + 20, "y": box[1] + box[3] / 2,
                       "pick": "Send to Claude Code"}).get("menu", [])
        t.ok("the page's menu: Send to Claude Code and Copy for Agent", "Send to Claude Code" in menu and "Copy for Agent" in menu, menu)
        menu_seen = menu
        sent, err = a.tool("get_selection", wait=10)
        told = json.loads(sent[-1]["text"]) if isinstance(sent, list) else sent
        t.ok("get_selection: the heading you right-clicked", not err and told.get("tag") == "h2" and told.get("text") == "Team", told)
        t.ok("with a picture of it", isinstance(sent, list) and sent[0].get("type") == "image", type(sent))
        t.ok("how to find it: a selector and Playwright's way",
             "h2" in told.get("selector", "") and told.get("playwright") == 'page.getByRole("heading", { name: "Team", exact: true })', told)
        source = told.get("source", {})
        t.ok("where it came from: React's file, line and components", source.get("framework") == "react"
             and source.get("file") == "src/components/Card.tsx" and source.get("line") == 7
             and source.get("components") == ["Card", "Pricing"], source)
        t.ok("its box, styles and parents", told.get("box", {}).get("width", 0) > 0 and told.get("styles", {}).get("display")
             and (told.get("parents") or [""])[0].startswith("div#team"), {k: told.get(k) for k in ("box", "parents")})
        t.ok("your tab, which it can't see: no page handle", "page" not in told and "element" not in told, told)
        t.ok("only styles that say something", "opacity" not in told.get("styles", {}) and "flex-direction" not in told.get("styles", {})
             and "viewBox" not in told, told.get("styles"))

        pw = json.loads(sv.cmd({"do": "eval", "id": yours["id"], "js":
                                "JSON.stringify(Object.values(document.querySelector('#pw').getBoundingClientRect().toJSON()))"})
                        .get("value", "[0,0,0,0,0,0,0,0]"))
        sv.cmd({"do": "linkmenu", "id": yours["id"], "x": pw[0] + 10, "y": pw[1] + pw[3] / 2, "pick": "Copy for Agent"})
        copied = until(lambda: "Solo.svelte" in agents().get("copied", ""), 10) and agents().get("copied", "")
        t.ok("Copy for Agent: text for any chat app, with Svelte's source", "src/lib/Solo.svelte:12" in (copied or ""), copied)
        t.ok("a password field's value never copied", bool(copied) and "hunter2" not in copied and "Password" in copied, copied)

        shy = sv.cmd({"do": "open", "url": f"{BASE}/cards", "private": True})
        time.sleep(1.5)
        menu = sv.cmd({"do": "linkmenu", "id": shy["id"], "x": box[0] + 20, "y": box[1] + box[3] / 2, "pick": "none"}).get("menu", [])
        t.ok("a private tab: Copy for Agent only", "Copy for Agent" in menu and not any(m.startswith("Send to") for m in menu), menu)

        # In the agent's own tab, after it read the page: a handle it can use.
        read, err = a.tool("read_page", page=page)
        agents("pick", url=f"{BASE}/cards", selector="#buy")
        mine, err = a.tool("get_selection", wait=10)
        told = json.loads(mine[-1]["text"]) if isinstance(mine, list) else mine
        t.ok("in its own tab: the page, and an element handle", told.get("page") == page
             and told.get("element", "").startswith(page + ".s"), told)
        clicked, err = a.tool("click", element=told.get("element", ""))
        waited, err2 = a.tool("wait_for", page=page, text="chosen", timeout=5)
        t.ok("a handle it can click straight away", not err and not err2 and waited.get("met") is True,
             (told.get("element"), clicked, waited))
        # The picker: started by the agent on the page you're looking at.
        t.ok("the menu: Pick for Claude Code…", "Pick for Claude Code…" in menu_seen, menu_seen)
        sv.cmd({"do": "select", "id": yours["id"]})
        picked = {}
        def pick(into):
            into["said"] = a.tool("get_selection", pick=True, wait=20)
        thread = threading.Thread(target=pick, args=(picked,), daemon=True)
        thread.start()
        state = lambda: sv.cmd({"do": "eval", "id": yours["id"], "world": "search", "js": "window.__lunPickerState || ''"}).get("value")
        t.ok("pick: the picker on your page", until(lambda: state() == "picking", 10), state())
        # Its words are the agent's ask, said in Lun's own world on the page.
        says = sv.cmd({"do": "eval", "id": yours["id"], "world": "search", "js": "window.__lunPicker && window.__lunPicker.says"}).get("value")
        t.ok("and it says the agent asks", says == "Claude Code asks you to pick an element", says)
        picture("agent-pick")
        sv.cmd({"do": "tap", "id": yours["id"], "selector": "#buy"})
        thread.join(15)
        said = picked.get("said", ({}, True))
        told = json.loads(said[0][-1]["text"]) if isinstance(said[0], list) else said[0]
        t.ok("a click picks what is under it", not said[1] and told.get("tag") == "button"
             and told.get("attributes", {}).get("id") == "buy", told)
        page_said = sv.cmd({"do": "eval", "id": yours["id"], "js": "document.getElementById('said').textContent"}).get("value")
        t.ok("and the page never gets that click", page_said == "", page_said)
        stopped = {}
        thread = threading.Thread(target=pick, args=(stopped,), daemon=True)
        thread.start()
        until(lambda: state() == "picking", 10)
        sv.cmd({"do": "key", "id": yours["id"], "text": "\u001b"})
        thread.join(15)
        said = stopped.get("said", ({}, False))
        t.ok("Esc stops picking", said[1] and code(said[0]) == "cancelled", said)
        # Someone slower than the 35 s any other request gets: the picker
        # stays for the whole wait, then goes.
        began = time.time()
        slow, err = a.tool("get_selection", pick=True, wait=40)
        took = time.time() - began
        t.ok("a 40 s pick lasts 40 s, not cut off", err and code(slow) == "nothing_sent" and took >= 39
             and state() != "picking", (slow, round(took), state()))
        # From the menu: on what was right-clicked; ↑ to what holds it, Enter.
        sv.cmd({"do": "linkmenu", "id": yours["id"], "x": box[0] + 20, "y": box[1] + box[3] / 2, "pick": "Pick for Claude Code…"})
        t.ok("Pick for…: the picker on the heading right-clicked", until(lambda: state() == "picking", 10), state())
        sv.cmd({"do": "key", "id": yours["id"], "text": "\uf700"})
        time.sleep(0.3)
        sv.cmd({"do": "key", "id": yours["id"], "text": "\r"})
        climbed = until(lambda: state() == "picked", 10)
        last, err = a.tool("get_selection")
        last = json.loads(last[-1]["text"]) if isinstance(last, list) else last
        t.ok("↑ to the card that holds it, Enter to send it", climbed and last.get("attributes", {}).get("id") == "team"
             and last.get("seenBefore") is None, (state(), last.get("attributes")))
        headless, err = a.tool("open_tab", url=f"{BASE}/cards")
        unseen, err = a.tool("get_selection", pick=True, page=headless.get("page", ""), wait=2)
        t.ok("nobody can pick in a headless tab", err and code(unseen) == "not_shown", unseen)

        quiet, err = a.tool("get_selection", wait=1)
        t.ok("waiting for something new: nothing came", err and code(quiet) == "nothing_sent", quiet)
        # Longer than the 35 s any other request gets: as long as it asked.
        began = time.time()
        long, err = a.tool("get_selection", wait=40)
        took = time.time() - began
        t.ok("a 40 s wait lasts 40 s, not cut off", err and code(long) == "nothing_sent" and took >= 39, (long, round(took)))
        last, err = a.tool("get_selection")
        last = json.loads(last[-1]["text"]) if isinstance(last, list) else last
        t.ok("without wait: the last again, seen before", not err and last.get("seenBefore") is True
             and last.get("attributes", {}).get("id") == "team", last)
        a.tool("disconnect")
    finally:
        if a:
            a.close()
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
