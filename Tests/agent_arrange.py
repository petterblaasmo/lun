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
a pin and a half-filled form, also a tab you went to while it was up; one ⌘Z
brings back exactly the row there was, with the setting for ⌘Z off too; not
answered in time it is told to call again, your answer counts at once, and
the next call hears it; the line's Undo works once ⌘Z is somebody else's;
and a plan called off, or whose agent goes, is no longer asked.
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
            fields = "<form><label>Name <input id=who name=who></label><textarea id=wish></textarea></form>" if name == "form" else ""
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


def connect(clients, tabs):
    """An agent let in, with or without your open tabs."""
    a = ac.Client("claude-code")
    clients.append(a)
    n = a.send("tools/call", {"name": "list_tabs", "arguments": {}})
    ac.until(lambda: ac.agents().get("state") == "asking")
    ac.agents("allow", tabs=tabs)
    listed, _ = ac.said("list_tabs", {}, a.answer(n))
    return a, listed["tabs"]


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
             and "typed" in by["form"].get("left_alone", ""), [by["notes"], by["mail"], by["form"]])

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
        t.ok("renamed", where["invoice"]["name"] == "Invoice 1043" and where["notes"]["name"] == "", now["row"])
        t.ok("archived, and in the archive", "bread" not in where and "old" not in where
             and now["archived"] == [f"{BASE}/{x}" for x in ("old", "bread")], now["archived"])
        t.ok("the tab that became the one in front stays, and so do the pin and the form", now["front"] == ids["lamp"]
             and where["lamp"]["group"] == "" and where["mail"]["pinned"] and where["form"]["group"] == "", now)
        built = {x["id"]: x["built"] for x in sv.sp("state")["tabs"]}
        t.ok("no page woke", all(awake.get(id) or not on for id, on in built.items()), [awake, built])
        left = {x["page"]: x["why"] for x in out.get("left", [])}
        t.ok("the agent is told what was done", out.get("arranged") and [g["name"] for g in out["groups"]] == ["Trip to Skarvholmen", "Tallgrass"]
             and [g["new"] for g in out["groups"]] == [True, False] and out["renamed"] == [{"page": page["invoice"], "name": "Invoice 1043"}]
             and out["archived"] == [page["bread"], page["old"]], out)
        t.ok("and what was left, with why", left.get(page["lamp"]) == "in front" and left.get(page["mail"]) == "pinned"
             and "typed" in left.get(page["form"], ""), left)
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
        # Something else clicked or typed: ⌘Z is somebody else's again.
        sv.cmd({"do": "keyeq", "code": 7, "chars": "x"})
        now = look()
        t.ok("a key later, ⌘Z no longer takes it back, but the line does", not now["canUndo"] and now["undoDrawn"], now)
        look(press="undo")
        time.sleep(0.4)
        t.ok("Undo on the line: all of it back", seen(look()) == before, [seen(look()), before])
        out, err = a.tool("arrange_tabs", **plan)
        t.ok("the same plan again hears what you said", not err and out.get("arranged") and out["archived"] == [page["trail"]] and asked() == [], out)

        # Called off, and an agent gone. The tab brought back is a new one.
        out, err = a.tool("arrange_tabs", archive=[page["trail"]])
        t.ok("a tab brought back has a new handle, and the old one says so", err and ac.code(out) == "nothing_to_arrange", out)

        def pages():
            listed, _ = a.tool("list_tabs")
            return {x["url"].rsplit("/", 1)[1]: x["page"] for x in listed["tabs"] if "127.0.0.1" in x["url"]}
        page = pages()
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
