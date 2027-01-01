#!/usr/bin/env python3
"""The ways out of an agent's page watched in your window (AgentLab), and
the sidebar brought out while you watch.

Build first (`./build.sh`), then

    python3 Tests/agent_view_way_out.py [PICTURES]

Started hidden, in a world of its own, its window staged off every screen and
the pointer told where it is (bench `edgepointer`). An agent's page is picked
under its card, then left each way a hand would: Escape, ⌘W (which closed the
tab of yours out of sight), a new tab, the address field, another space. And
the folded sidebar comes from its edge and by ⌘S while you watch, also over a
tab of yours whose video fills the window, which kept it away altogether.
"""
import sys
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import keyboard  # noqa: E402
import split_view as sv  # noqa: E402
import agent_control as ac  # noqa: E402

sv.use("agent-view-way-out")
ac.AGENT_SOCK = f"{sv.SUPPORT}/Agent/agent.sock"
from agent_control import Client, agents, until  # noqa: E402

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


def watching():
    return agents().get("stage", {}).get("open") is True


def edge(x):
    return sv.cmd({"do": "edgepointer", "x": x, "down": 300, "wait": 0.6}).get("peeking")


def key(name, chars, command=True):
    agents("key", code=keyboard.code(name) if name else 53, chars=chars, command=command)
    time.sleep(0.6)


def folded():
    return sv.cmd({"do": "edgepointer", "x": 600, "down": 300, "wait": 0.6}).get("folded")


def main():
    a = None
    try:
        sv.setup(agents=True, sidebar=True, **{"tabs.groups": False})
        sv.launch()
        mine = sv.page("a")
        sv.page("b")
        sv.sp("select", id=mine)
        sv.cmd({"do": "resize", "width": 1200, "height": 760, "steps": 1})
        sv.cmd({"do": "layershot", "path": f"{sv.SUPPORT}/staged", "stage": True, "frames": 1, "scale": 1})
        a = Client("claude-code")
        threading.Thread(target=lambda: (until(lambda: agents().get("state") == "asking", 20), agents("allow")),
                         daemon=True).start()
        opened, err = a.tool("open_tab", url=f"{sv.BASE}/agent")
        page = opened.get("page", "")
        t.ok("the agent opened a page of its own", not err and page, opened)

        def look():
            sv.sp("select", id=mine)
            time.sleep(0.3)
            agents("look", page=page)
            time.sleep(0.5)
            return watching()

        t.ok("picked under its card, its page is watched", look(), agents().get("stage"))
        picture("watching")

        key(None, "\x1b", command=False)
        t.ok("Escape goes back to your tab", not watching() and sv.sp("state")["activeID"] == mine)

        look()
        tabs = len(sv.sp("state")["tabs"])
        key("w", "w")
        t.ok("⌘W goes back to your tab", not watching())
        t.ok("…and closes none of yours", len(sv.sp("state")["tabs"]) == tabs, sv.sp("state")["tabs"])

        look()
        key("t", "t")
        t.ok("⌘T goes to the new tab", not watching())
        key(None, "\x1b", command=False)

        look()
        key("l", "l")
        t.ok("⌘L goes to your tab's address", not watching())
        key(None, "\x1b", command=False)

        a.tool("show_tab", page=page, ask="Sign in", take_over=True)
        look()
        agents("watch", do2="take")
        time.sleep(0.5)
        key(None, "\x1b", command=False)
        t.ok("the page taken over", agents("watch").get("watch", {}).get("held") is True, agents("watch").get("watch"))
        t.ok("Escape on a page you took over is the page's", watching())
        key("w", "w")
        t.ok("…and ⌘W still goes back", not watching())
        look()
        agents("watch", do2="back")

        # Another space, and back: the agent's page is over neither.
        first = sv.sp("state")["spaceID"]
        look()
        sv.sp("space", spaceAction="new", name="Two")
        time.sleep(1)
        t.ok("another space shows that space, not the agent's page", not watching(), agents().get("stage"))
        sv.sp("space", spaceAction="go", spaceID=first)
        time.sleep(1)
        t.ok("…and back, your tab", not watching() and sv.sp("state")["activeID"] == mine)

        # The sidebar, folded, while you watch.
        edge(600)
        sv.cmd({"do": "ui", "folded": True})
        time.sleep(0.8)
        t.ok("the sidebar folded", folded() is True, folded())
        look()
        heard = sv.cmd({"do": "edgepointer", "x": 600, "down": 300, "wait": 0.6})
        t.ok("folded: the pointer is followed over an agent's page", heard.get("hears") is True, heard)
        t.ok("folded: the edge brings the sidebar out over an agent's page", edge(1), agents().get("stage"))
        t.ok("…it goes with the pointer off it", not edge(600))
        sv.cmd({"do": "layouts", "id": mine, "immerse": True, "seconds": 0.5})
        t.ok("your tab's video filling the window: the edge still brings it out", edge(1))
        picture("sidebar-out")
        edge(600)
        key("s", "s")
        t.ok("…and ⌘S puts it beside the page", folded() is False, folded())
        t.ok("the agent's page is still watched", watching())
    finally:
        if a:
            a.close()
        sv.finish()
        t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
