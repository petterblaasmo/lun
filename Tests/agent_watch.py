#!/usr/bin/env python3
"""Profiles and watching in your window (AgentProfiles, AgentWatch): a
headless tab kept under a name between connections, put to the person,
watched once they pick it under the agent's card, taken over and handed
back; what the agent is refused meanwhile; and a profile deleted, by
Settings or by turning agents off.

    /usr/bin/python3 Tests/agent_watch.py [PICTURES]

With PICTURES, the window watching the page is pictured in light and dark
from its own drawing, never the screen.
"""

import json
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("agent-watch")
from agent_control import Client, agents, code, until  # noqa: E402

t = sv.T()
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

ACCOUNT = b"""<!doctype html><html lang=en><title>Account</title><main>
<p id=state></p><button id=sign style="width:200px;height:60px">Sign in</button><p id=count>0</p></main><script>
const state = document.getElementById('state'), count = document.getElementById('count');
state.textContent = document.cookie.includes('who=me') ? 'signed in' : 'signed out';
document.getElementById('sign').onclick = () => {
  document.cookie = 'who=me; max-age=86400; path=/';
  count.textContent = String(Number(count.textContent) + 1);
  state.textContent = 'signed in';
};
</script>"""


class Page(BaseHTTPRequestHandler):
    def do_GET(self):
        body, status = (ACCOUNT, 200) if self.path == "/account" else (b"not here", 404)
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


def connect():
    c = Client("claude-code")
    threading.Thread(target=lambda: (until(lambda: agents().get("state") == "asking", 20), agents("allow")), daemon=True).start()
    return c


def text_of(a, page, ident):
    said, err = a.tool("evaluate", page=page, js=f"document.getElementById('{ident}').textContent")
    return said.get("value") if not err else said


def main():
    a = None
    try:
        sv.setup(agents=True)
        sv.launch()
        a = connect()
        bad, err = a.tool("open_tab", url=f"{BASE}/account", profile="no/slashes")
        t.ok("a profile's name: letters, digits, spaces, - and _", err and code(bad) == "bad_request", bad)
        opened, err = a.tool("open_tab", url=f"{BASE}/account", profile="work")
        page = opened.get("page", "")
        t.ok("open_tab with a profile: headless, and named", not err and opened.get("profile") == "work", opened)
        t.ok("a new profile starts signed out", text_of(a, page, "state") == "signed out")
        listed, err = a.tool("list_profiles")
        t.ok("list_profiles: it, and who used it", [p["name"] for p in listed.get("profiles", [])] == ["work"]
             and listed["profiles"][0].get("usedBy") == "Claude Code", listed)

        # Put to the person: nothing comes up until they pick it; then
        # watched in their window, and nothing they do reaches the page.
        shown, err = a.tool("show_tab", page=page, ask="Have a look")
        st = agents()
        t.ok("show_tab: put to the person, nothing shown for them",
             not err and shown.get("shown") is True and shown.get("held") is False and shown.get("inWindow") is False
             and st.get("hub", {}).get("watching") == "" and st.get("needs", {}).get("badge") == "1", (shown, st))
        agents("look", page=page)
        st = agents()
        t.ok("picked under its card: in their window's stage",
             st.get("watch", {}).get("inWindow") is True and st.get("hub", {}).get("labOpen") is True, st)
        picture("agent-watch-stage")
        nodes = a.tool("read_page", page=page)[0].get("nodes", [])
        sign = next((n for n in nodes if n["name"] == "Sign in"), {})
        x, y = sign.get("box", [0, 0, 0, 0])[0] + 20, sign.get("box", [0, 0, 0, 0])[1] + 20
        agents("watch", do2="click", x=x, y=y)
        time.sleep(0.5)
        t.ok("watching: a click of yours never reaches the page", text_of(a, page, "count") == "0")
        t.ok("and the agent still works the page", a.tool("screenshot", page=page)[1] is False)

        # Taken over: yours, and the agent refused.
        waited = {}
        def wait_back():
            waited["said"] = a.tool("show_tab", page=page, ask="Sign in, then hand it back", take_over=True, wait=30)
        thread = threading.Thread(target=wait_back, daemon=True)
        thread.start()
        t.ok("take_over: the person has it", until(lambda: agents().get("watch", {}).get("held") is True, 10), agents().get("watch"))
        b = Client("claude-code")  # the same agent's second connection can't reach it either
        b.close()
        agents("watch", do2="click", x=x, y=y)
        time.sleep(0.5)
        agents("watch", do2="back")
        thread.join(15)
        said = waited.get("said", ({}, True))
        t.ok("show_tab with wait: answered once handed back", not said[1] and said[0].get("handedBack") is True, said)
        t.ok("and what the person did is the page's", text_of(a, page, "count") == "1" and text_of(a, page, "state") == "signed in")
        # Someone slower than the 35 s any other request gets: the agent
        # waits as long as it asked.
        began = time.time()
        slow, err = a.tool("show_tab", page=page, take_over=True, wait=40)
        took = time.time() - began
        t.ok("a 40 s wait lasts 40 s, not cut off", not err and slow.get("timeout") is True and took >= 39, (slow, round(took)))
        agents("watch", do2="back")

        agents("watch", do2="take")
        refused, err = a.tool("read_page", page=page)
        t.ok("while the person has it: even reading is refused", err and code(refused) == "person_has_it", refused)
        hidden, err = a.tool("hide_tab", page=page)
        t.ok("and it can't close their window", err and code(hidden) == "person_has_it", hidden)
        agents("watch", do2="back")
        hidden, err = a.tool("hide_tab", page=page)
        t.ok("handed back, hide_tab closes it", not err and hidden.get("shown") is False
             and agents().get("watch", {}).get("shown") is False, hidden)
        t.ok("the page back headless, at its size", a.tool("evaluate", page=page, js="innerWidth")[0].get("value") == 1280)

        agents("leave")
        t.ok("back to your tab: the page off your stage", agents().get("hub", {}).get("labOpen") is False, agents().get("hub"))
        live, err = a.tool("open_tab", url=f"{BASE}/account", live=True)
        front, err = a.tool("show_tab", page=live.get("page", ""), ask="Sign in for me")
        t.ok("a live tab, signed in as you, is asked about as any other: never picked for you",
             not err and front.get("inWindow") is False and "inLab" not in front
             and agents().get("needs", {}).get("badge") == "1", front)
        a.tool("hide_tab", page=live.get("page", ""))
        a.tool("disconnect")
        a.close()
        until(lambda: agents().get("sessions") == 0, 10)
        done = agents().get("done", [])
        t.ok("the agent gone: its live tab left under Done", len(done) == 1 and len(done[0]["left"]) == 1, done)
        agents("done", press="close")

        # Kept between connections.
        a = connect()
        again, err = a.tool("open_tab", url=f"{BASE}/account", profile="WORK")
        t.ok("a new connection: the same profile, by any case, still signed in",
             not err and again.get("profile") == "work" and text_of(a, again.get("page", ""), "state") == "signed in", again)
        fresh, err = a.tool("open_tab", url=f"{BASE}/account")
        t.ok("a plain headless tab shares none of it", text_of(a, fresh.get("page", ""), "state") == "signed out")
        agents("deleteProfile", name="work")
        t.ok("deleted in Settings: its pages closed", until(lambda: "work" not in agents().get("profiles", []), 10)
             and a.tool("evaluate", page=again.get("page", ""), js="1")[1] is True, agents().get("profiles"))
        anew, err = a.tool("open_tab", url=f"{BASE}/account", profile="work")
        t.ok("and made again from nothing", text_of(a, anew.get("page", ""), "state") == "signed out")
        # Kept open as a hub: its tabs and sign-ins outlast the connection.
        agents("pin", on=True)
        hub, err = a.tool("open_tab", url=f"{BASE}/account")
        hub_page = hub.get("page", "")
        a.tool("evaluate", page=hub_page, js="document.getElementById('sign').click(); 1")
        t.ok("kept open: a headless tab, signed in", text_of(a, hub_page, "state") == "signed in")
        a.tool("disconnect")
        a.close()
        a = None
        t.ok("the agent gone: the hub's tabs stay",
             until(lambda: agents().get("sessions") == 0, 10) and agents()["hub"]["tabs"] >= 1, agents().get("hub"))

        a = connect()
        listed, err = a.tool("list_tabs")
        given = [p for p in listed.get("tabs", []) if p.get("mine") and "/account" in p.get("url", "")]
        t.ok("the next agent, asked as ever, is given the hub's tabs", not err and len(given) >= 1, listed)
        lasting, err = a.tool("open_tab", url=f"{BASE}/account")
        again = lasting.get("page", "")
        t.ok("a new tab in the hub: still signed in (its lasting store)",
             not err and text_of(a, again, "state") == "signed in", lasting)

        # You, browsing while the agent is quiet.
        agents("idle", after=1)
        a.tool("show_tab", page=again)
        agents("look", page=again)
        t.ok("the agent quiet: the cover lifts", until(lambda: agents()["hub"]["free"] is True, 10), agents().get("hub"))
        before = text_of(a, again, "count")
        nodes = a.tool("read_page", page=again)[0].get("nodes", [])
        sign = next((n for n in nodes if n["name"] == "Sign in"), {})
        box = sign.get("box", [0, 0, 0, 0])
        t.ok("the agent acting: the cover is back", agents()["hub"]["free"] is False, agents().get("hub"))
        # Quiet again before you click.
        until(lambda: agents()["hub"]["free"] is True, 10)
        agents("watch", do2="click", x=box[0] + 20, y=box[1] + 20)
        time.sleep(0.5)
        t.ok("your click reaches the page, no Take Over needed", text_of(a, again, "count") != before, (before, text_of(a, again, "count")))
        a.tool("evaluate", page=again, js="var i=document.createElement('input');i.type='password';i.value='hunter22-secret';"
               "document.body.append(i);i.focus();i.select();1")
        state, err = a.tool("view_state", page=again)
        you = state.get("you", {}) if not err else {}
        t.ok("view_state: where you last clicked", (you.get("last_click") or {}).get("name") == "Sign in"
             and (you.get("last_click") or {}).get("role") == "button", state)
        t.ok("view_state: the hub, its profile, the viewport and device",
             state.get("pinned") is True and state.get("profile") == "hub"
             and state.get("viewport", {}).get("width") == 1280 and state.get("viewport", {}).get("device") == "Laptop", state)
        t.ok("view_state: never a password field's text", "hunter22" not in json.dumps(state)
             and you.get("selection") is None and (you.get("focused") or {}).get("secret") is True, state)
        agents("idle")

        # Unpinned: the hub's tabs close as an agent's do.
        agents("pin", on=False)
        a.tool("disconnect")
        a.close()
        a = None
        t.ok("unpinned: the agent gone, its tabs and the Lab go too",
             until(lambda: agents().get("sessions") == 0 and agents()["hub"]["labOpen"] is False, 10)
             and agents()["hub"]["tabs"] == 0, agents().get("hub"))
        agents("pin", on=True)
        a = connect()
        a.tool("open_tab", url=f"{BASE}/account")
        a.tool("disconnect")
        a.close()
        a = None
        until(lambda: agents().get("sessions") == 0, 10)
        agents("pin", on=False)
        t.ok("unpinned with no agent: the hub's tabs close at once", agents()["hub"]["tabs"] == 0
             and agents()["hub"]["labOpen"] is False, agents().get("hub"))

        a = connect()
        agents("off")
        t.ok("agents turned off: every profile deleted", until(lambda: agents().get("profiles") == [], 10), agents().get("profiles"))
    finally:
        if a:
            a.close()
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
