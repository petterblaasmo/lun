#!/usr/bin/env python3
"""Watching from an agent's line, in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/agent_watching.py
[PICTURES]`. A world of its own with coding agents on, an agent connected
through `lun mcp` as one is. No window is shown; with PICTURES, the window
is pictured in light and dark from its own drawing, never the screen.

Checked: off, as it is until you turn it on, the window stays on your tab
while the agent works in one of its own; on, it goes to the agent's tab
once Lun has been left alone; while you keep using Lun it waits, and goes
to the agent's next tab once you stop; off again, it stays where it is; and
stopped, the agent's Watching goes with it.
"""

import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("agent-watching")
import agent_control as ac  # noqa: E402  (its Client, page server and helpers; its world name is put back below)

sv.use("agent-watching")
ac.AGENT_SOCK = f"{sv.SUPPORT}/Agent/agent.sock"
PICTURES = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else None
QUIET = 1.0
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


def active():
    return ac.agents().get("active")


def busy_while(seconds):
    """You, using Lun: a click every so often."""
    end = time.time() + seconds
    while time.time() < end:
        ac.agents("touch")
        time.sleep(0.2)


def main():
    clients = []
    try:
        sv.setup(agents=True)
        sv.launch()
        yours = sv.sp("open", url=f"{ac.BASE}/yours")["resultID"]
        time.sleep(1)
        ac.agents("quiet", after=QUIET)

        a = ac.Client("claude-code")
        clients.append(a)
        n = a.send("tools/call", {"name": "open_tab", "arguments": {"url": f"{ac.BASE}/form", "live": True}})
        t.ok("asked", ac.until(lambda: ac.agents().get("state") == "asking"), ac.agents())
        ac.agents("allow")
        opened, err = ac.said("open_tab", {}, a.answer(n))
        t.ok("its live tab opens", not err and opened.get("page") == "p1", opened)
        first = ac.agents().get("workingOn")

        # Off, as it is until you turn it on.
        read, err = a.tool("read_page", page="p1")
        a.tool("type", element=ac.node(read, "textbox", "Name")["element"], text="Ada")
        time.sleep(QUIET + 0.8)
        st = ac.agents()
        t.ok("off: not watching", st.get("watching") is False, st)
        t.ok("and the window stays on your tab", st.get("active") == yours, st)

        # On: to the agent's tab once Lun is left alone.
        ac.agents("linewatch", id=first, on=True)
        a.tool("read_page", page="p1")
        t.ok("on: the window goes to the tab it works in",
             ac.until(lambda: active() == first, within=QUIET + 3), ac.agents())
        picture("agent-watching")

        # While you use Lun, it waits.
        sv.sp("select", id=yours)
        ac.agents("touch")
        second, err = a.tool("open_tab", url=f"{ac.BASE}/form?two=1", live=True)
        t.ok("its next tab opens", not err and second.get("page") == "p2", second)
        a.tool("read_page", page="p2")
        nxt = ac.agents().get("workingOn")
        t.ok("working in its next tab", nxt and nxt != first, ac.agents())
        busy_while(QUIET + 1.0)
        st = ac.agents()
        t.ok("while you use Lun, the window stays where you are", st.get("active") == yours, st)
        t.ok("and waits to follow", st.get("following") is True, st)
        t.ok("then follows once you stop", ac.until(lambda: active() == nxt, within=QUIET + 3), ac.agents())

        # Off again: it stays.
        ac.agents("linewatch", id=nxt, on=False)
        sv.sp("select", id=yours)
        a.tool("read_page", page="p1")
        time.sleep(QUIET + 0.8)
        st = ac.agents()
        t.ok("off again, the window stays where you put it", st.get("active") == yours and st.get("watching") is False, st)

        # Stopped: its Watching goes with it.
        # Turned on while you use Lun, then stopped before you leave it alone.
        ac.agents("touch")
        ac.agents("linewatch", id=first, on=True)
        t.ok("on again, waiting while you use Lun", ac.agents().get("following") is True, ac.agents())
        ac.agents("stop")
        time.sleep(QUIET + 0.8)
        st = ac.agents()
        t.ok("stopped, nothing follows", st.get("following") is False and st.get("active") == yours, st)
    finally:
        for c in clients:
            c.close()
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
