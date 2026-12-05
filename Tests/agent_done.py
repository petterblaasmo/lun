#!/usr/bin/env python3
"""An agent's tabs in your window: in a group of their own, and offered to
close once it is done, in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/agent_done.py
[PICTURES]`. A world of its own with coding agents on, an agent connected
through `lun mcp` as one is. No window is shown; with PICTURES, the window
is pictured in light and dark from its own drawing, never the screen.

Checked: the live tabs an agent opens are together in a group named after
it, and yours stays out of it; a tab of its own you click in is yours; once
it is stopped, its tabs left have a line offering to close them, with a
summary of what it did (pages, fields before → after, a secret only as
bullets) to open over it, and Close
closes only the ones you didn't use; a tab it closes itself takes its group
with it when it was the last; and Keep leaves its tabs as they are.
"""

import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("agent-done")
import agent_control as ac  # noqa: E402  (its Client, page server and helpers; its world name is put back below)

sv.use("agent-done")
ac.AGENT_SOCK = f"{sv.SUPPORT}/Agent/agent.sock"
PICTURES = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else None
LINE = 28
t = sv.T()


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


def groups():
    return sv.cmd({"do": "group"})["groups"]


def height(tab):
    return ac.agents().get("heights", {}).get(tab)


def open_live(client, path, asks=False):
    if asks:
        n = client.send("tools/call", {"name": "open_tab", "arguments": {"url": f"{ac.BASE}{path}", "live": True}})
        ac.until(lambda: ac.agents().get("state") == "asking")
        ac.agents("allow")
        out, err = ac.said("open_tab", {}, client.answer(n))
    else:
        out, err = client.tool("open_tab", url=f"{ac.BASE}{path}", live=True)
    return out, err, ac.agents().get("workingOn")


def main():
    clients = []
    try:
        sv.setup(agents=True)
        sv.launch()
        yours = sv.sp("open", url=f"{ac.BASE}/yours")["resultID"]
        time.sleep(1)
        full = height(yours)

        a = ac.Client("claude-code")
        clients.append(a)
        _, err, one = open_live(a, "/form", asks=True)
        _, err2, two = open_live(a, "/form?two=1")
        name = ac.agents().get("client")
        t.ok("its two live tabs open", not err and not err2 and one and two and one != two, (err, err2))
        gs = groups()
        mine = [g for g in gs if g["name"] == name]
        t.ok(f"together in a group named after it (“{name}”)",
             len(mine) == 1 and set(mine[0]["tabs"]) == {one, two}, gs)
        t.ok("and yours stays out of it", not any(yours in g["tabs"] for g in gs), gs)

        # What it does, for its summary.
        read, _ = a.tool("read_page", page="p1")
        name_box = ac.node(read, "textbox", "Name")["element"]
        a.tool("type", element=name_box, text="Ada")
        a.tool("type", element=name_box, text="Ada Lovelace")
        a.tool("type", element=ac.node(read, "textbox", "Password")["element"], text="new-secret-9")

        ac.agents("touch", id=two)
        t.ok("a tab of its own you click in is yours", ac.agents().get("touched") == [two], ac.agents())
        ac.agents("lineselect", id=one)
        time.sleep(0.5)
        picture("agent-group")

        ac.agents("stop")
        st = ac.agents()
        done = st.get("done", [])
        t.ok("stopped: its tabs left are offered", len(done) == 1 and set(done[0]["left"]) == {one, two}, st)
        t.ok("all but the one you used", done and done[0]["closable"] == [one], done)
        t.ok("on a line under them, where its own was",
             ac.until(lambda: height(one) == full - LINE), (full, height(one)))
        picture("agent-done")
        summary = done[0].get("summary", "") if done else ""
        t.ok("its summary: the pages it went to", "Pages (2):" in summary and "/form?two=1" in summary, summary)
        t.ok("the field it changed, before → after", "textbox “Name”: empty → “Ada Lovelace”" in summary, summary)
        t.ok("a secret only as bullets", "new-secret-9" not in summary and "•••• → ••••" in summary, summary)
        sv.cmd({"do": "agents", "action": "done", "press": "summary"})
        t.ok("opened over the line, it takes its room from the page",
             ac.until(lambda: height(one) == full - LINE - 180), height(one))
        picture("agent-summary")
        sv.cmd({"do": "agents", "action": "done", "press": "summary", "open": False})
        t.ok("and gives it back closed", ac.until(lambda: height(one) == full - LINE), height(one))

        sv.cmd({"do": "agents", "action": "done", "press": "close"})
        st = ac.agents()
        left = set(st.get("heights", {}))
        t.ok("Close closes the one you didn't use", one not in left and two in left, left)
        t.ok("and the offer goes", st.get("done") == [], st.get("done"))
        ac.agents("lineselect", id=two)
        t.ok("its line with it", ac.until(lambda: height(two) == full), height(two))

        # A tab it closes itself; then one left, and kept. After a stop, Lun
        # asks no one for ten seconds (AgentControl.quiet).
        time.sleep(11)
        b = ac.Client("claude-code")
        clients.append(b)
        out, err, three = open_live(b, "/form?three=1", asks=True)
        t.ok("a new agent's live tab opens", not err and three, (out, err))
        named = [g for g in groups() if three in g["tabs"]]
        t.ok("in a group of its own", len(named) == 1 and named[0]["tabs"] == [three], groups())
        closed, err = b.tool("close_tab", page=out.get("page"))
        t.ok("closed by it", not err and three not in set(ac.agents().get("heights", {})), (closed, err))
        t.ok("and its group, empty, goes", not any(g["id"] == named[0]["id"] for g in groups()) if named else False, groups())
        _, err, four = open_live(b, "/form?four=1")
        b.close()
        clients.remove(b)
        ac.until(lambda: ac.agents().get("done"))
        st = ac.agents()
        t.ok("disconnected: its tab left is offered", st.get("done") and st["done"][0]["left"] == [four], st)
        sv.cmd({"do": "agents", "action": "done", "press": "keep"})
        st = ac.agents()
        t.ok("Keep leaves it open, in its group", four in set(st.get("heights", {}))
             and any(four in g["tabs"] for g in groups()) and st.get("done") == [], (st.get("done"), groups()))
    finally:
        for c in clients:
            c.close()
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
