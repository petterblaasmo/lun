#!/usr/bin/env python3
"""Arranging your tabs with a coding agent, in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/agent_arrange.py
[PICTURES]`. A world of its own with coding agents on, an agent connected
through `lun mcp` as one is. No window is shown; with PICTURES, the card is
pictured in light and dark from the window's own drawing, never the screen.
Every tab in it is made up.

Checked: an agent not let see your tabs is refused and told how it may; let
see them, list_tabs gives it groups, pins, names and what stays; a plan is
put to you and nothing has moved before you answer; Don't changes nothing;
Arrange groups, renames and archives in one step, without a tab brought
forward, a page woken or a folded group opened, and leaves the tab in front,
a pin and a half-filled form, also a tab you went to while it was up; not
answered in time it is told to call again, your answer counts at once, and
the next call hears it; and a plan called off, or whose agent goes, is no
longer asked.

A half-filled form: also one a page keeps as its default while you type, as
React does, one in a component's shadow root, a choice in a menu and a field
in another site's frame; not what was typed to search.

The card follows the tabs while it is up, and goes by itself once nothing is
left of the plan. A group already there is put in the plan's order. ⌘Z brings
back exactly the row there was, with the setting for ⌘Z off too, and still
does after keys, other tabs opened and closed, and a while in another space;
words typed in a page are the page's to take back. Forty tabs archived in one
plan all come back, each at its place.
"""

import json
import struct
import sys
import threading
import time
import zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("agent-arrange")
import agent_control as ac  # noqa: E402  (its Client and helpers; its world name is put back below)

sv.use("agent-arrange")
ac.AGENT_SOCK = f"{sv.SUPPORT}/Agent/agent.sock"
PICTURES = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else None
PATIENCE = 2.0
t = sv.T()

# Fields a page forgets with its tab, each lost in its own way.
FIELDS = {
    "form": "<form><label>Name <input id=who name=who></label><textarea id=wish></textarea></form>",
    # As React does: what is typed is the default at once.
    "report": "<form><textarea id=field></textarea></form><script>field.addEventListener('input', () => { field.defaultValue = field.value })</script>",
    "comment": "<x-box id=box></x-box><script>customElements.define('x-box', class extends HTMLElement { constructor() { super(); "
               "this.attachShadow({mode: 'open'}).innerHTML = '<textarea id=field></textarea>' } })</script>",
    "seats": "<form><select id=field><option>One seat<option>Two seats</select></form>",
    # Another site's frame: it says what is in it, which nobody else can read.
    "parcel": "<iframe id=field style='width:600px;height:200px' src='http://localhost:PORT/slip'></iframe>"
              "<script>addEventListener('message', event => { window.heard = event.data })</script>",
    "slip": "<textarea id=field style='position:fixed;inset:0;width:100%;height:100%'></textarea>"
            "<script>field.addEventListener('input', () => parent.postMessage(field.value, '*'))</script>",
    "library": "<form role=search><input id=field name=find></form>",
}
FILLED = "something in it is filled in"

# Made-up pages: a title, and the colour of its icon.
PAGES = {
    "notes": ("Notes for Monday", (90, 90, 96)),
    "mail": ("Inbox (4) – Lanternpost", (214, 82, 70)),
    "ferry": ("Skarvholmen ferry: timetable from 6 January to 30 June, all departures", (32, 112, 196)),
    "house": ("The Lighthouse Rooms, Skarvholmen", (236, 150, 44)),
    "trail": ("Walks around the island – Skarvholmen trail map", (58, 140, 88)),
    "budget": ("Budget 2027 – Tallgrass Studio", (44, 150, 120)),
    "invoice": ("doc_1043_final_v2 (1).pdf", (176, 60, 60)),
    "rota": ("Who works when, week 3 – Tallgrass Studio", (120, 96, 200)),
    "form": ("Book a table – Kettle & Pine", (150, 110, 70)),
    "bread": ("A sourdough starter in seven days", (200, 164, 104)),
    "lamp": ("Nine bicycle lights, tried in the rain", (70, 78, 92)),
    "old": ("Order shipped – Millbrook Lamps", (110, 130, 60)),
}


def png(colour, size=32):
    """A round icon in one colour, made here: nothing is fetched."""
    rows = b""
    for y in range(size):
        rows += b"\0"
        for x in range(size):
            inside = (x - size / 2 + 0.5) ** 2 + (y - size / 2 + 0.5) ** 2 <= (size / 2 - 1) ** 2
            rows += bytes((*colour, 255 if inside else 0))

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))


class Page(BaseHTTPRequestHandler):
    def do_GET(self):
        name = self.path.strip("/").split("?")[0]
        if name.endswith(".png") and name[:-4] in PAGES:
            kind, data = "image/png", png(PAGES[name[:-4]][1])
        else:
            title = PAGES.get(name, (name, None))[0]
            icon = f"<link rel=icon type='image/png' href='/{name}.png'>" if name in PAGES else ""
            fields = FIELDS.get(name, "").replace("PORT", str(self.server.server_port))
            kind = "text/html; charset=utf-8"
            data = f"<!doctype html><title>{title}</title>{icon}<body style='font:16px system-ui;margin:48px'><h1>{title}</h1>{fields}</body>".encode()
        self.send_response(200)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *a):
        pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), Page)
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{srv.server_port}"


def picture(name):
    """The window with the card over it: Lun's own drawing."""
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


def look(**f):
    return ac.agents("arrange", **f)


def asked():
    return look()["arrange"]["questions"]


def seen(state):
    """The row as you see it, whichever tabs stand in it: a tab brought back
    is a new one."""
    return {"row": [(x["url"], x["group"], x["name"], x["pinned"]) for x in state["row"]],
            "groups": state["groups"], "archived": state["archived"]}


def cmd_z():
    return sv.cmd({"do": "keyeq", "code": 6, "chars": "z"})


def history():
    """The History menu, as it would open."""
    return sv.cmd({"do": "menus"})["menus"].get("History", [])


def call(client, plan):
    """Sent, not waited for: answered later with `client.answer`."""
    return client.send("tools/call", {"name": "arrange_tabs", "arguments": plan})


def heard(client, n):
    return ac.said("arrange_tabs", {}, client.answer(n))


def opened(name, **f):
    """A tab of yours on a page here, by the name the bench has for it."""
    at = sv.sp("open", url=f"{BASE}/{name}", **f)["resultID"].lower()
    time.sleep(0.5)
    return at


def front(at):
    sv.cmd({"do": "select", "id": at})
    time.sleep(0.6)


def handles(client):
    """The agent's handle for each tab on a page here, and what it is told of it."""
    listed, _ = client.tool("list_tabs")
    tabs = {x["url"].rsplit("/", 1)[1]: x for x in listed["tabs"] if "127.0.0.1" in x["url"]}
    return {name: x["page"] for name, x in tabs.items()}, tabs


def named(state, group=None):
    """The pages in the row, or in one of its groups, in order."""
    return [x["url"].rsplit("/", 1)[1] for x in state["row"] if group is None or x["group"] == group]


def rows():
    """Your tabs as they are now: a page's name, and the bench's for its tab."""
    return {x["url"].rsplit("/", 1)[1]: x["id"] for x in look()["row"]}


def question():
    """The plan put to you, once the card has followed what was just done."""
    time.sleep(0.4)
    up = asked()
    return up[0] if up else {}


def yes(client, plan):
    """Put to you and said yes to at once: what the agent hears."""
    n = call(client, plan)
    ac.until(asked)
    look(press="yes")
    out, err = heard(client, n)
    time.sleep(0.3)
    return out if not err else {"refused": out}


def connect(clients, tabs, name="claude-code"):
    """An agent let in, with or without your open tabs."""
    a = ac.Client(name)
    clients.append(a)
    n = a.send("tools/call", {"name": "list_tabs", "arguments": {}})
    ac.until(lambda: ac.agents().get("state") == "asking")
    ac.agents("allow", tabs=tabs)
    listed, _ = ac.said("list_tabs", {}, a.answer(n))
    return a, listed["tabs"]


def half_filled(a):
    """Words, a choice and a field in a frame that would go with the page."""
    pages = ("report", "comment", "seats", "parcel", "library")
    ids = {name: opened(name) for name in pages}
    deep = "document.getElementById('box').shadowRoot.getElementById('field')"
    plain = "document.getElementById('field')"
    for name, words in (("report", "The lamp by the ferry quay is out"), ("comment", "We stayed here in May"), ("seats", "T"),
                        ("parcel", "Leave it with the neighbour"), ("library", "lighthouses")):
        front(ids[name])
        # Another site's frame is reached by a click in it alone.
        if name == "parcel":
            sv.cmd({"do": "tap", "id": ids[name], "selector": "#field"})
        else:
            sv.ev(ids[name], f"{deep if name == 'comment' else plain}.focus(); true")
        time.sleep(0.3)
        sv.cmd({"do": "key", "id": ids[name], "text": words})
        time.sleep(0.3)
    front(rows()["notes"])
    held = {name: sv.ev(ids[name], f"{deep if name == 'comment' else plain}.{key}") for name, key in
            (("report", "value"), ("comment", "value"), ("seats", "value"), ("library", "value"))}
    held["parcel"] = sv.ev(ids["parcel"], "window.heard")
    t.ok("filled in by hand", held == {"report": "The lamp by the ferry quay is out", "comment": "We stayed here in May", "seats": "Two seats",
                                       "parcel": "Leave it with the neighbour", "library": "lighthouses"}, held)
    t.ok("and one the page has as its default already", sv.ev(ids["report"], f"{plain}.defaultValue") == held["report"], held)
    page, by = handles(a)
    for name, what in (("report", "a field React keeps as its default"), ("comment", "a field in a shadow root"),
                       ("seats", "a choice in a menu"), ("parcel", "a field in another site's frame")):
        t.ok(f"{what}: left alone", by[name].get("left_alone") == FILLED, by[name])
    t.ok("what was typed to search is nothing to lose", "left_alone" not in by["library"], by["library"])
    n = call(a, {"archive": [page[x] for x in pages]})
    ac.until(asked)
    q = question()
    t.ok("a plan leaves them too", q.get("archive") == [page["library"]] and q["left"] == [page[x] for x in pages[:4]], q)
    look(press="yes")
    out, err = heard(a, n)
    t.ok("and so does a yes", not err and out["archived"] == [page["library"]] and {x["why"] for x in out["left"]} == {FILLED}, out)
    cmd_z()
    time.sleep(0.5)
    out, err = a.tool("arrange_tabs", archive=[page[x] for x in pages[:4]])
    t.ok("a plan with nothing else isn't asked", err and ac.code(out) == "nothing_to_arrange" and FILLED in out["error"]["message"], out)
    t.ok("the words are still there", sv.ev(ids["report"], f"{plain}.value") == held["report"], held)
    for name, at in rows().items():
        if name in pages:
            sv.sp("close", id=at)
    time.sleep(0.3)


def follows(a):
    """The card while you go on with your tabs."""
    ids = {name: opened(name) for name in ("seeds", "soil", "well")}
    row = rows()
    front(row["notes"])
    page, _ = handles(a)
    before = seen(look())
    look(patience=30)
    n = call(a, {"groups": [{"name": "Garden", "tabs": [page["seeds"], page["soil"]]}],
                 "rename": [{"page": page["well"], "name": "The well"}], "archive": [page["old"], page["ferry"]]})
    ac.until(asked)
    q = question()
    t.ok("the card says which group goes", q["what"] == ["New group"] and q["goes"] == ["Lamps"], q)
    front(row["old"])
    q = question()
    t.ok("its last tab in front: it stays, and so does its group", q["archive"] == [page["ferry"]] and q["goes"] == []
         and page["old"] in q["left"], q)
    front(row["notes"])
    q = question()
    t.ok("left again: both go after all", q["archive"] == [page["old"], page["ferry"]] and q["goes"] == ["Lamps"], q)
    # A group by that name made by hand, in a colour of its own.
    sv.cmd({"do": "group", "id": row["house"], "new": True, "name": "garden"})
    sv.cmd({"do": "group", "name": "garden", "colour": 5})
    q = question()
    t.ok("a group by that name made meanwhile is said to be yours", q["groups"] == ["garden"] and q["what"] == ["Your group"], q)
    sv.sp("close", id=ids["seeds"])
    q = question()
    t.ok("a tab closed is gone from it", q["tabs"] == [[page["soil"]]], q)
    sv.sp("name", id=ids["well"], name="The well")
    q = question()
    t.ok("a tab given that name by hand too, and its heading", q["rename"] == [] and q["short"] == "1 group, 2 tabs into Archived Tabs", q)
    picture("arrange-follows")
    look(press="yes")
    out, err = heard(a, n)
    now = look()
    t.ok("a yes does what the card showed then", not err and named(now, "garden") == ["house", "soil"] and out["renamed"] == []
         and [(g["name"], g["colour"]) for g in now["groups"]] == [("Tallgrass", 2), ("garden", 5)], [out, now["groups"]])
    cmd_z()
    time.sleep(0.5)
    now = look()
    t.ok("and ⌘Z takes back that alone", named(now, "garden") == ["house"] and named(now, "Lamps") == ["old"]
         and "ferry" in named(now) and "seeds" not in named(now), now)
    sv.cmd({"do": "group", "id": row["house"], "name": "none"})
    row = rows()

    # All of it done by hand, or in use: the card goes.
    page, _ = handles(a)
    plan = {"rename": [{"page": page["soil"], "name": "Soil"}], "archive": [page["ferry"]]}
    n = call(a, plan)
    ac.until(asked)
    sv.sp("name", id=ids["soil"], name="Soil")
    t.ok("half of it done by hand: still asked", question().get("archive") == [page["ferry"]], asked())
    front(row["ferry"])
    t.ok("nothing left of it: the card goes by itself", ac.until(lambda: not asked()) and ac.agents()["needs"]["badge"] == "", asked())
    out, err = heard(a, n)
    t.ok("and the agent hears why", err and ac.code(out) == "nothing_to_arrange" and "in front" in out["error"]["message"]
         and "aren't asked any more" in out["error"]["message"], out)
    front(row["notes"])
    look(patience=1)
    out, err = a.tool("arrange_tabs", **plan)
    t.ok("the same with the agent no longer waiting", err and ac.code(out) == "waiting_for_person" and question().get("archive") == [page["ferry"]], out)
    front(row["ferry"])
    ac.until(lambda: not asked())
    out, err = a.tool("arrange_tabs", **plan)
    t.ok("it hears it at its next call", err and ac.code(out) == "nothing_to_arrange" and "aren't asked any more" in out["error"]["message"], out)
    look(patience=30)
    front(row["notes"])
    for name in ("soil", "well"):
        sv.sp("close", id=ids[name])
    time.sleep(0.3)
    left = [x for x in before["row"] if not x[0].endswith(("/seeds", "/soil", "/well"))]
    t.ok("your own tabs are as they were", sorted(seen(look())["row"]) == sorted(left), [seen(look())["row"], left])


def in_order(a):
    """A group already there, put in the order a plan lists."""
    page, _ = handles(a)
    yes(a, {"groups": [{"name": "Trip", "colour": "blue", "tabs": [page["house"], page["trail"], page["ferry"], page["bread"]]}]})
    before = seen(look())
    n = call(a, {"groups": [{"name": "trip", "tabs": [page["ferry"], page["lamp"], page["house"]]}]})
    ac.until(asked)
    q = question()
    t.ok("a tab into it and a new order", q["what"] == ["Your group, new order"] and q["tabs"] == [[page["ferry"], page["lamp"], page["house"]]], q)
    look(press="no")
    heard(a, n)
    n = call(a, {"groups": [{"name": "Trip", "tabs": [page["ferry"], page["house"]]}]})
    ac.until(asked)
    q = question()
    t.ok("an order alone is a plan", q["what"] == ["New order"] and q["tabs"] == [[page["ferry"], page["house"]]], q)
    picture("new-order")
    look(press="yes")
    out, err = heard(a, n)
    t.ok("they stand in it, after the group's others", not err and named(look(), "Trip") == ["trail", "bread", "ferry", "house"]
         and out["groups"][0]["new_order"] is True, [out, named(look(), "Trip")])
    out, err = a.tool("arrange_tabs", groups=[{"name": "Trip", "tabs": [page["ferry"], page["house"]]}])
    t.ok("in that order already: nothing to arrange", err and ac.code(out) == "nothing_to_arrange" and "that way already" in out["error"]["message"], out)
    cmd_z()
    time.sleep(0.5)
    t.ok("⌘Z: the order there was", seen(look()) == before, [seen(look()), before])


def taken_back_later(a):
    """⌘Z after a while, with other things done since."""
    page, _ = handles(a)
    gone = opened("receipt")
    row = rows()
    front(row["notes"])
    before = seen(look())
    out = yes(a, {"groups": [{"name": "Home", "colour": "orange", "tabs": [page["bread"], page["lamp"]]}],
                  "rename": [{"page": page["rota"], "name": "Shifts"}], "archive": [page["trail"]]})
    t.ok("a plan to take back", out.get("arranged") is True, out)
    made = opened("later")
    sv.sp("close", id=gone)
    sv.cmd({"do": "ui", "spaces": True})
    sv.cmd({"do": "space", "action": "new", "name": "Elsewhere"})
    time.sleep(1)
    t.ok("over in another space", look()["groups"] == [], look()["groups"])
    t.ok("in another space, ⌘Z has nothing of it", not look()["canUndo"], look())
    sv.cmd({"do": "space", "action": "go", "index": 1})
    time.sleep(1)
    front(row["house"])
    sv.cmd({"do": "keyeq", "code": 7, "chars": "x"})
    ac.until(lambda: not look()["announced"], 10)
    now = look()
    t.ok("the line gone, a tab opened, one closed, another space and back: it can still be taken back",
         now["canUndo"] and not now["undoDrawn"] and "later" in named(now) and "receipt" not in named(now), now)
    # Words typed since are the page's to take back first.
    front(row["form"])
    sv.ev(row["form"], "document.getElementById('who').focus(); true")
    sv.cmd({"do": "key", "id": row["form"], "text": "Ingrid"})
    time.sleep(0.4)
    pressed = cmd_z()
    # The page's own undo is the Edit menu's, which a hidden window never
    # reaches: that the plan is still there is what can be told.
    t.ok("with words just typed, ⌘Z is the page's", pressed["firstPass"] == "page" and look()["canUndo"], pressed)
    sv.ev(row["form"], "document.activeElement.blur(); true")
    front(row["notes"])
    cmd_z()
    time.sleep(0.6)
    now = seen(look())
    want = [x for x in before["row"] if not x[0].endswith("/receipt")] + [(f"{BASE}/later", "", "", False)]
    t.ok("then the plan: all it changed is back, the tab you opened last", now["row"] == want and now["groups"] == before["groups"]
         and now["archived"] == before["archived"], [now, want])
    t.ok("with what was typed in the form", sv.ev(row["form"], "document.getElementById('wish').value") == "A table by the window", now)
    sv.sp("close", id=made)
    # Pictured with one space, as the others.
    sv.cmd({"do": "space", "action": "go", "index": 2})
    time.sleep(0.6)
    sv.cmd({"do": "space", "action": "delete"})
    time.sleep(1)
    sv.cmd({"do": "ui", "spaces": False})
    time.sleep(0.4)

    # Moved by hand since: that is the later one.
    page, _ = handles(a)
    yes(a, {"groups": [{"name": "Home", "tabs": [page["bread"], page["lamp"]]}]})
    sv.cmd({"do": "group", "id": rows()["rota"], "name": "Home"})
    now = seen(look())
    t.ok("a tab put among them by hand: ⌘Z leaves it all", not look()["canUndo"] and not look()["undoDrawn"], look())
    cmd_z()
    t.ok("and nothing moves", seen(look()) == now, look())
    for name in ("bread", "lamp", "rota"):
        sv.cmd({"do": "group", "id": rows()[name], "name": "none"})


def forty(a):
    """More tabs in one plan than Lun keeps closes for ⇧⌘T."""
    names = [f"read-{n}" for n in range(1, 41)]
    for at in range(0, 40, 8):
        # Asleep once loaded: forty live pages are a lot for a test.
        made = [sv.sp("open", url=f"{BASE}/{name}", foreground=False, atEnd=True)["resultID"].lower() for name in names[at:at + 8]]
        time.sleep(1)
        for one in made:
            sv.sp("sleep", id=one)
    page, _ = handles(a)
    yes(a, {"groups": [{"name": "Reading", "tabs": [page[x] for x in names[::2]]}]})
    before = seen(look())
    out = yes(a, {"archive": [page[x] for x in names]})
    now = look()
    t.ok("forty tabs archived in one plan", len(out.get("archived", [])) == 40 and not any(x.startswith("read-") for x in named(now))
         and len(now["archived"]) == 40, [out, len(now["archived"])])
    cmd_z()
    time.sleep(1)
    now = seen(look())
    t.ok("one ⌘Z: all forty back, each at its place and in its group", now == before, [now["row"], before["row"]])
    awake = [x["url"] for x in sv.sp("state")["tabs"] if "/read-" in x["url"] and x["built"]]
    t.ok("and asleep", awake == [], awake)
    for name, at in rows().items():
        if name.startswith("read-"):
            sv.sp("close", id=at)
    time.sleep(0.3)


def two_agents(clients, a):
    """Two plans at once, the second for a group the first one makes."""
    b, _ = connect(clients, True, "codex")
    look(patience=30)
    first, _ = handles(a)
    second, _ = handles(b)
    n = call(a, {"groups": [{"name": "Kitchen", "tabs": [first["bread"], first["lamp"]]}], "archive": [first["rota"]]})
    ac.until(asked)
    m = call(b, {"groups": [{"name": "Kitchen", "colour": "red", "tabs": [second["bread"], second["invoice"]]}],
                 "archive": [second["rota"]], "rename": [{"page": second["budget"], "name": "Money"}]})
    ac.until(lambda: len(asked()) == 2)
    up = {x["client"]: x for x in asked()}
    t.ok("one card at a time", up["Claude Code"]["shown"] and not up["Codex"]["shown"], up)
    look(press="yes")
    heard(a, n)
    q = question()
    t.ok("then the other's, with what the first one did", q["client"] == "Codex" and q["shown"] and q["what"] == ["Your group, new colour and order"]
         and q["tabs"] == [[second["bread"], second["invoice"]]] and q["archive"] == [], q)
    picture("second-agent")
    look(press="no")
    heard(b, m)
    b.close()
    cmd_z()
    time.sleep(0.5)
    ac.until(lambda: ac.agents().get("sessions", 1) == 1)

    # Names longer than their row, and more than one group that goes.
    page, _ = handles(a)
    sv.cmd({"do": "group", "id": rows()["rota"], "new": True, "name": "Shifts and holidays"})
    long = "Everything to do with the ferry, the house and the long trip"
    n = call(a, {"groups": [{"name": long, "tabs": [page["trail"], page["rota"]]}], "archive": [page["old"]],
                 "rename": [{"page": page["invoice"], "name": "The invoice from Tallgrass Studio, second version"},
                            {"page": page["ferry"], "name": long}, {"page": page["house"], "name": "House"}]})
    ac.until(asked)
    q = question()
    t.ok("every group that goes is named", q["goes"] == ["Lamps", "Shifts and holidays"], q)
    picture("long-names")
    look(press="no")
    heard(a, n)
    sv.cmd({"do": "group", "id": rows()["rota"], "name": "none"})


def main():
    clients = []
    try:
        # ⌘Z's setting off: a plan is taken back all the same.
        sv.setup(agents=True, **{"tabs.undoReopens": False})
        sv.launch()
        ids = {}
        for name in ("mail", "old", "ferry", "bread", "house", "budget", "invoice", "trail", "rota", "form", "lamp", "notes"):
            ids[name] = sv.sp("open", url=f"{BASE}/{name}")["resultID"].lower()
            time.sleep(0.5)
        sv.cmd({"do": "pin", "id": ids["mail"]})
        sv.cmd({"do": "group", "id": ids["budget"], "new": True, "name": "Tallgrass"})
        sv.cmd({"do": "group", "name": "Tallgrass", "colour": 2})
        sv.cmd({"do": "group", "name": "Tallgrass", "fold": True})
        sv.cmd({"do": "group", "id": ids["old"], "new": True, "name": "Lamps"})
        # Something typed by hand and not sent.
        sv.cmd({"do": "select", "id": ids["form"]})
        time.sleep(0.6)
        sv.ev(ids["form"], "document.getElementById('wish').focus(); true")
        sv.cmd({"do": "key", "id": ids["form"], "text": "A table by the window"})
        sv.cmd({"do": "select", "id": ids["notes"]})
        time.sleep(0.6)
        start = look()
        t.ok("a row to tidy: a pin, two groups, one folded", len(start["row"]) >= 12 and start["front"] == ids["notes"]
             and {g["name"]: g["collapsed"] for g in start["groups"]} == {"Tallgrass": True, "Lamps": False}, start)

        t.ok("no archive in the History menu while it holds nothing", "Archived Tabs…" not in history(), history())

        # Not let see your tabs.
        a, listed = connect(clients, False)
        t.ok("without the tick, none of your tabs are listed", listed == [], listed)
        out, err = a.tool("arrange_tabs", archive=["p1"])
        t.ok("and a plan is refused, saying how it may", err and ac.code(out) == "not_yours"
             and "Let it see my open tabs" in out["error"]["hint"], out)
        a.tool("disconnect")
        a.close()
        ac.until(lambda: not ac.agents().get("connected"))

        a, listed = connect(clients, True)
        page = {x["url"].rsplit("/", 1)[1]: x["page"] for x in listed if "127.0.0.1" in x["url"]}
        by = {x["url"].rsplit("/", 1)[1]: x for x in listed if "127.0.0.1" in x["url"]}
        t.ok("let see them, each tab has a handle", set(page) == set(PAGES), listed)
        t.ok("list_tabs says what a plan needs", by["budget"].get("group") == "Tallgrass" and by["mail"].get("pinned") is True
             and "group" not in by["bread"] and "left_alone" not in by["bread"], [by["budget"], by["mail"], by["bread"]])
        t.ok("and what stays, with why", by["notes"].get("left_alone") == "in front" and by["mail"].get("left_alone") == "pinned"
             and by["form"].get("left_alone") == FILLED, [by["notes"], by["mail"], by["form"]])

        # Nothing left of a plan: you aren't asked about nothing.
        out, err = a.tool("arrange_tabs", archive=[page["notes"], page["mail"], "p999"])
        t.ok("a plan with nothing in it that may move: refused with why, and you aren't asked",
             err and ac.code(out) == "nothing_to_arrange" and "in front" in out["error"]["message"] and asked() == [], out)

        plan = {
            "groups": [{"name": "Trip to Skarvholmen", "colour": "blue", "tabs": [page["ferry"], page["house"], page["trail"], page["lamp"]]},
                       {"name": "tallgrass", "tabs": [page["rota"], page["invoice"], page["form"]]}],
            "rename": [{"page": page["invoice"], "name": "Invoice 1043"}, {"page": page["notes"], "name": "Mine"}],
            "archive": [page["bread"], page["old"], page["mail"]],
        }

        # Up, and nothing has moved.
        look(patience=30)
        before = seen(look())
        n = call(a, plan)
        ac.until(asked)
        q = asked()
        t.ok("the plan is put to you", len(q) == 1 and q[0]["title"] == "Let Claude Code arrange your tabs?" and q[0]["shown"] and q[0]["waiting"]
             and q[0]["groups"] == ["Trip to Skarvholmen", "Tallgrass"] and q[0]["rename"] == ["Invoice 1043"]
             and q[0]["archive"] == [page["bread"], page["old"]], q)
        t.ok("without what stays", q[0]["left"] == [page["form"], page["notes"], page["mail"]], q)
        needs = ac.agents().get("needs", {})
        said = [x for x in sv.cmd({"do": "notifications"})["recorded"] if x["kind"] == "agent"]
        t.ok("it is a need of yours, said once", needs.get("badge") == "1" and needs["open"][0]["kind"] == "arrange"
             and said[-1]["title"] == "Claude Code asks to arrange your tabs", [needs, said[-1:]])
        time.sleep(0.5)
        t.ok("and nothing has moved", seen(look()) == before, look())
        picture("arrange")

        look(press="no")
        out, err = heard(a, n)
        t.ok("Don't: the agent is told no", err and ac.code(out) == "declined", out)
        t.ok("and nothing has moved then either", seen(look()) == before and asked() == [] and ac.agents()["needs"]["badge"] == "", look())

        # Yes, after a tab in the plan became the one in front.
        n = call(a, plan)
        ac.until(asked)
        sv.cmd({"do": "select", "id": ids["lamp"]})
        time.sleep(0.6)
        q = question()
        t.ok("the card follows: that one stays, and the one left may be renamed", q["left"] == [page["lamp"], page["form"], page["mail"]]
             and q["rename"] == ["Invoice 1043", "Mine"], q)
        picture("arrange-stays")
        awake = {x["id"]: x["built"] for x in sv.sp("state")["tabs"]}
        look(press="yes")
        out, err = heard(a, n)
        now = look()
        where = {x["url"].rsplit("/", 1)[1]: x for x in now["row"]}
        t.ok("Arrange: grouped", not err and [x["url"].rsplit("/", 1)[1] for x in now["row"] if x["group"] == "Trip to Skarvholmen"] == ["ferry", "house", "trail"]
             and [x["url"].rsplit("/", 1)[1] for x in now["row"] if x["group"] == "Tallgrass"] == ["budget", "rota", "invoice"], now["row"])
        t.ok("in the plan's colour, yours kept, and the one left empty gone",
             [(g["name"], g["colour"]) for g in now["groups"]] == [("Tallgrass", 2), ("Trip to Skarvholmen", 1)], now["groups"])
        t.ok("a folded group stays folded", now["groups"][0]["collapsed"] is True, now["groups"])
        t.ok("renamed, also the tab no longer in front", where["invoice"]["name"] == "Invoice 1043" and where["notes"]["name"] == "Mine", now["row"])
        t.ok("archived, and in the archive", "bread" not in where and "old" not in where
             and now["archived"] == [f"{BASE}/{x}" for x in ("old", "bread")], now["archived"])
        t.ok("the tab that became the one in front stays, and so do the pin and the form", now["front"] == ids["lamp"]
             and where["lamp"]["group"] == "" and where["mail"]["pinned"] and where["form"]["group"] == "", now)
        built = {x["id"]: x["built"] for x in sv.sp("state")["tabs"]}
        t.ok("no page woke", all(awake.get(id) or not on for id, on in built.items()), [awake, built])
        left = {x["page"]: x["why"] for x in out.get("left", [])}
        t.ok("the agent is told what was done", out.get("arranged") and [g["name"] for g in out["groups"]] == ["Trip to Skarvholmen", "Tallgrass"]
             and [g["new"] for g in out["groups"]] == [True, False] and [x["page"] for x in out["renamed"]] == [page["invoice"], page["notes"]]
             and out["archived"] == [page["bread"], page["old"]], out)
        t.ok("and what was left, with why", left.get(page["lamp"]) == "in front" and left.get(page["mail"]) == "pinned"
             and left.get(page["form"]) == FILLED, left)
        t.ok("a line says so, with Undo", now["announced"] == "Tabs arranged" and now["undoDrawn"] and now["canUndo"], now)
        t.ok("and the History menu leads to the archive, as the card said", "Archived Tabs…" in history(), history())
        picture("arranged")

        cmd_z()
        time.sleep(0.6)
        now = look()
        t.ok("one ⌘Z: the row, names, groups and archive as they were", seen(now) == before, [seen(now), before])
        t.ok("still on the tab you were on", now["front"] == ids["lamp"] and now["announced"] == "Tabs put back", now)
        back = {x["url"].rsplit("/", 1)[1]: x for x in sv.sp("state")["tabs"] if "127.0.0.1" in x["url"]}
        t.ok("the archived ones are back asleep", not back["bread"]["built"] and not back["old"]["built"], [back["bread"], back["old"]])
        cmd_z()
        t.ok("a second ⌘Z does nothing", seen(look()) == before, look())

        # Not answered in time. The archived tabs are new ones now.
        listed, _ = a.tool("list_tabs")
        page = {x["url"].rsplit("/", 1)[1]: x["page"] for x in listed["tabs"] if "127.0.0.1" in x["url"]}
        plan = {"groups": [{"name": "Home", "colour": "orange", "tabs": [page["bread"], page["old"]]}], "archive": [page["trail"]]}
        look(patience=PATIENCE)
        out, err = a.tool("arrange_tabs", **plan)
        t.ok("not answered in time: told you're being asked", err and ac.code(out) == "waiting_for_person" and seen(look()) == before, out)
        q = asked()
        t.ok("the plan stays up", len(q) == 1 and not q[0]["waiting"] and q[0]["shown"], q)
        picture("arrange-stopped")
        look(press="yes", patience=30)
        time.sleep(0.6)
        done = look()
        t.ok("your answer counts at once", [g["name"] for g in done["groups"]] == ["Tallgrass", "Home"] and done["archived"] == [f"{BASE}/trail"], done)
        sv.cmd({"do": "keyeq", "code": 7, "chars": "x"})
        now = look()
        t.ok("a key later, ⌘Z and the line still take it back", now["canUndo"] and now["undoDrawn"], now)
        look(press="undo")
        time.sleep(0.4)
        t.ok("Undo on the line: all of it back", seen(look()) == before, [seen(look()), before])
        out, err = a.tool("arrange_tabs", **plan)
        t.ok("the same plan again hears what you said", not err and out.get("arranged") and out["archived"] == [page["trail"]] and asked() == [], out)

        # Called off, and an agent gone. The tab brought back is a new one.
        out, err = a.tool("arrange_tabs", archive=[page["trail"]])
        t.ok("a tab brought back has a new handle, and the old one says so", err and ac.code(out) == "nothing_to_arrange", out)

        half_filled(a)
        follows(a)
        in_order(a)
        taken_back_later(a)
        forty(a)
        two_agents(clients, a)

        before = seen(look())
        page, _ = handles(a)
        # Longer than the card: it scrolls, and is cut where that shows.
        names = {"ferry": "Ferry times", "house": "The house", "trail": "Island walks", "rota": "Shifts", "invoice": "Invoice 1043",
                 "bread": "Sourdough", "budget": "Budget"}
        n = call(a, {"groups": [{"name": "Trip to Skarvholmen", "colour": "blue", "tabs": [page["ferry"], page["house"], page["trail"]]},
                                {"name": "Tallgrass", "tabs": [page["rota"], page["invoice"]]},
                                {"name": "Kitchen", "colour": "orange", "tabs": [page["bread"]]}],
                     "rename": [{"page": page[x], "name": name} for x, name in names.items()],
                     "archive": [page["old"]]})
        t.ok("a long plan is put to you", ac.until(asked) and len(asked()[0]["rename"]) == len(names), asked())
        time.sleep(0.5)
        picture("arrange-long")
        a.p.stdin.write(json.dumps({"jsonrpc": "2.0", "method": "notifications/cancelled", "params": {"requestId": n}}) + "\n")
        a.p.stdin.flush()
        t.ok("called off by its client: you aren't asked any more", ac.until(lambda: not asked()) and ac.agents()["needs"]["badge"] == "", asked())
        call(a, {"archive": [page["trail"]]})
        t.ok("and once more", ac.until(asked), asked())
        a.close()
        t.ok("its agent gone: the question goes too", ac.until(lambda: not asked()) and seen(look()) == before, look())
    finally:
        for c in clients:
            c.close()
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
