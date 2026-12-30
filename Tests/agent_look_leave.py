#!/usr/bin/env python3
"""An agent's page looked at from under its card, then left by a click on
the tab you were on (AgentLab): while the agent's page is watched, no tab
of yours is drawn as the one in front, and a click on the one you were on
goes straight back to it, its page where you left it and with the keys.
Down the column and in the strip across the top.

    /usr/bin/python3 Tests/agent_look_leave.py [PICTURES]

Started hidden, in a world of its own. What the window draws as the tab in
front is read from the bench (`agents`'s "live"). No press reaches a row of
a hidden app's window, so the row's press here is its own action
(Browser.select); the real press, on a row, a pin and a pill, is
SidebarPressTests' testPressOn…YouWereOnLeavesAnAgentsPage. With PICTURES,
the window watching the page is pictured in light and dark from its own
drawing, never the screen.
"""

import sys
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402
import agent_control as ac  # noqa: E402  (its Client and helpers; its world name is put back below)

sv.use("agent-look-leave")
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


def connect():
    c = Client("claude-code")
    threading.Thread(target=lambda: (until(lambda: agents().get("state") == "asking", 20), agents("allow")),
                     daemon=True).start()
    return c


def tab(id):
    return next(x for x in sv.sp("state")["tabs"] if x["id"] == id)


def live_column(id):
    """Where the column draws `id` as the tab in front, as [x, y, w, h]."""
    rect = agents().get("live", {}).get(id)
    if rect is not None:
        return rect
    # Before the bench said so itself: the column's own readout, for the
    # tab in front only.
    st = sv.cmd({"do": "columnscroll"})
    if st.get("live") and sv.sp("state")["activeID"] == id:
        top, bottom = st["live"]
        return [0, top, 160, bottom - top]
    return None


def run(where, sidebar):
    a = None
    try:
        sv.setup(agents=True, sidebar=sidebar, **{"tabs.groups": False})
        sv.launch()
        mine = sv.page("a")
        other = sv.page("b")
        sv.sp("select", id=mine)
        time.sleep(0.5)
        # Scrolled once it is done loading (a page still settling loaded
        # again under the scroll), and marked, to tell it was never loaded
        # again since.
        def scrolled():
            if sv.ev(mine, "window.kept") == 1 and sv.ev(mine, "scrollY") == 800:
                return True
            sv.ev(mine, "window.kept = 1; document.body.style.height = '4000px'; scrollTo(0, 800); 1")
            time.sleep(1)
            return False
        until(scrolled, 15)
        t.ok(f"{where}: your page scrolled down", scrolled(), sv.ev(mine, "scrollY"))
        rect = live_column(mine) if sidebar else agents().get("live", {}).get(mine)
        t.ok(f"{where}: your tab drawn as the one in front", rect is not None, agents().get("live"))
        if rect is None:
            return

        a = connect()
        opened, err = a.tool("open_tab", url=f"{sv.BASE}/agent")
        page = opened.get("page", "")
        t.ok(f"{where}: the agent opened a page of its own", not err and page, opened)
        agents("look", page=page)
        st = agents()
        t.ok(f"{where}: picked under its card, its page on your window's stage",
             st.get("stage", {}).get("open") is True and st.get("stage", {}).get("watching") not in (None, ""),
             st.get("stage"))

        # (a) Nothing of yours drawn as the tab in front meanwhile.
        time.sleep(0.5)
        drawn = live_column(mine) if sidebar else agents().get("live", {}).get(mine)
        t.ok(f"{where}: watching, the tab you were on isn't drawn picked", drawn is None, drawn)
        t.ok(f"{where}: watching, nor is any other tab of yours", not agents().get("live"), agents().get("live"))
        picture(f"{where}-watching")

        # (b) Its row pressed: back to it at once.
        sv.sp("select", id=mine)
        time.sleep(0.8)
        st = agents()
        t.ok(f"{where}: the tab you were on, picked again, leaves the agent's page",
             st.get("stage", {}).get("open") is False, st.get("stage"))
        state = sv.sp("state")
        t.ok(f"{where}: and shows your tab", state["activeID"] == mine and state.get("visibleIDs") == [mine],
             (state["activeID"], state.get("visibleIDs")))
        t.ok(f"{where}: drawn as the one in front again", live_column(mine) is not None if sidebar
             else agents().get("live", {}).get(mine) is not None, agents().get("live"))
        t.ok(f"{where}: its page where you left it, not loaded again",
             sv.ev(mine, "[scrollY, window.kept]") == [800, 1], sv.ev(mine, "[scrollY, window.kept]"))
        until(lambda: tab(mine)["hasKeys"], 3)
        t.ok(f"{where}: and with the keys", tab(mine)["hasKeys"] is True, tab(mine))
        t.ok(f"{where}: the agent's page is still its own", a.tool("list_tabs")[0] is not None)

        # Looked at again, then another tab picked: as before, that one.
        agents("look", page=page)
        sv.sp("select", id=other)
        time.sleep(0.5)
        t.ok(f"{where}: another tab picked while watching shows that one",
             agents().get("stage", {}).get("open") is False and sv.sp("state")["activeID"] == other)
        until(lambda: tab(other)["hasKeys"], 3)
        t.ok(f"{where}: and that one has the keys", tab(other)["hasKeys"] is True, tab(other))
    finally:
        if a:
            a.close()
        sv.finish()


def main():
    try:
        run("column", sidebar=True)
        run("strip", sidebar=False)
    finally:
        t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
