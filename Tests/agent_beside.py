#!/usr/bin/env python3
"""Watch Beside on an agent's line, in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/agent_beside.py
[PICTURES]`. A world of its own with coding agents on, an agent connected
through `lun mcp` as one is. No window is shown; with PICTURES, the window
is pictured in light and dark from its own drawing, never the screen.

Checked: off until you turn it on; on from the agent's tab, you're back on
yours with its tab beside, both on screen, yours still the tab in front,
and no split made in the row; what it does is marked there; it goes to
the next tab the agent works in; on one of its own tabs, nothing beside;
Watching turns it off and it turns Watching off; and it goes with the
agent.
"""

import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("agent-beside")
import agent_control as ac  # noqa: E402  (its Client, page server and helpers; its world name is put back below)

sv.use("agent-beside")
ac.AGENT_SOCK = f"{sv.SUPPORT}/Agent/agent.sock"
PICTURES = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else None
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
            time.sleep(0.8)
            sv.cmd({"do": "picture", "path": str(PICTURES / f"{name}-{look}.png"), "marks": True})
        finally:
            sv.cmd({"do": "pages", "on": False})
    sv.cmd({"do": "ui", "look": "light"})


def beside():
    return ac.agents().get("besideShown", "")


def main():
    clients = []
    try:
        sv.setup(agents=True)
        sv.launch()
        yours = sv.sp("open", url=f"{ac.BASE}/yours")["resultID"]
        time.sleep(1)

        a = ac.Client("claude-code")
        clients.append(a)
        n = a.send("tools/call", {"name": "open_tab", "arguments": {"url": f"{ac.BASE}/form", "live": True}})
        ac.until(lambda: ac.agents().get("state") == "asking")
        ac.agents("allow")
        opened, err = ac.said("open_tab", {}, a.answer(n))
        t.ok("its live tab opens", not err and opened.get("page") == "p1", opened)
        first = ac.agents().get("workingOn")
        t.ok("off, as it is until you turn it on", ac.agents().get("beside") is False and beside() == "", ac.agents())

        # On, from the line under its tab.
        ac.agents("lineselect", id=first)
        ac.agents("linebeside", id=first, on=True)
        st = ac.agents()
        t.ok("on: back on your tab", st.get("active") == yours, st)
        t.ok("with its tab beside", st.get("besideShown") == first, st)
        t.ok("both on screen", sorted(st.get("visible", [])) == sorted([yours, first]), st)
        t.ok("and no split made in the row", sv.sp("state").get("splits") == [], sv.sp("state").get("splits"))

        ac.agents("marklasting", seconds=20)
        read, _ = a.tool("read_page", page="p1")
        a.tool("type", element=ac.node(read, "textbox", "Name")["element"], text="Ada")
        t.ok("what it does is marked beside", [m["tab"] for m in ac.agents().get("marks", [])] == [first], ac.agents().get("marks"))
        picture("agent-beside")
        ac.agents("marklasting", seconds=1)

        # Its next tab.
        second, err = a.tool("open_tab", url=f"{ac.BASE}/form?two=1", live=True)
        a.tool("read_page", page=second["page"])
        nxt = ac.agents().get("workingOn")
        t.ok("it goes to the next tab the agent works in", nxt != first and beside() == nxt, [nxt, beside()])
        t.ok("yours still in front", ac.agents().get("active") == yours, ac.agents())

        # On its own tab: nothing beside.
        ac.agents("lineselect", id=first)
        t.ok("on one of its tabs, nothing beside", beside() == "", ac.agents())
        sv.sp("select", id=yours)
        t.ok("back on yours, beside again", beside() == nxt, ac.agents())

        # Watching and Watch Beside: one or the other.
        ac.agents("linewatch", id=nxt, on=True)
        st = ac.agents()
        t.ok("Watching turns it off", st.get("watching") is True and st.get("beside") is False and beside() == "", st)
        ac.agents("linebeside", id=nxt, on=True)
        st = ac.agents()
        t.ok("and it turns Watching off", st.get("beside") is True and st.get("watching") is False, st)

        # Gone with the agent.
        a.close()
        clients.remove(a)
        ac.until(lambda: ac.agents().get("connected") is False)
        t.ok("gone with the agent", beside() == "" and ac.agents().get("active") == yours, ac.agents())
    finally:
        for c in clients:
            c.close()
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
