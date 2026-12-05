#!/usr/bin/env python3
"""The agent line under a tab of yours a coding agent works in, in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/agent_line.py
[PICTURES]`. A world of its own with coding agents on, an agent connected
through `lun mcp` as one is. No window is shown; with PICTURES, the window
is pictured in light and dark from its own drawing, never the screen.

Checked: a live tab the agent opens has its line, and the page is the
line's height shorter than a tab of yours beside it; the agent's steps are
kept whether or not the Lab is open, a secret typed is only bullets in
them, and Copy All's text has them in order; the steps panel takes its
room from the page too and gives it back; once the agent is stopped the
line goes, the line offering to close its tab in its place; kept, the page
has its height back.
"""

import json
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("agent-line")
import agent_control as ac  # noqa: E402  (its Client, page server and helpers; its world name is put back below)

sv.use("agent-line")
ac.AGENT_SOCK = f"{sv.SUPPORT}/Agent/agent.sock"
PICTURES = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else None
LINE = 28
PANEL = 180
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


def height(tab):
    return ac.agents().get("heights", {}).get(tab)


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
        t.ok("asked", ac.until(lambda: ac.agents().get("state") == "asking"), ac.agents())
        ac.agents("allow")
        opened, err = ac.said("open_tab", {}, a.answer(n))
        t.ok("its live tab opens", not err and opened.get("page") == "p1", opened)
        st = ac.agents()
        tab = st.get("workingOn")
        t.ok("the tab it works in has its line", tab and st.get("lined") == [tab], st)
        t.ok("and only that one: yours has none", yours not in st.get("lined", []), st)

        # On the stage, as it would be if you looked at it.
        full = height(yours)
        ac.agents("lineselect", id=tab)
        shorter = ac.until(lambda: height(tab) == full - LINE)
        t.ok(f"the page is the line's height shorter than yours ({full} → {height(tab)})", shorter, (full, height(tab)))

        read, err = a.tool("read_page", page="p1")
        name = ac.node(read, "textbox", "Name")
        pw = ac.node(read, "textbox", "Password")
        a.tool("type", element=name["element"], text="Ada")
        a.tool("type", element=pw["element"], text="new-secret-9", keys=True)
        st = ac.agents()
        text = st.get("stepsText", "")
        t.ok(f"its steps are kept, the Lab never opened ({st.get('steps')})", st.get("steps", 0) >= 4, st.get("steps"))
        lines = text.splitlines()
        t.ok("in order, with what was typed where", len(lines) >= 4 and lines[0].startswith("1. open_tab")
             and "“Ada”" in text, text)
        t.ok("a secret is only bullets", "new-secret-9" not in text and "••••" in text, text)
        time.sleep(1)
        picture("agent-line")

        ac.agents("linepanel", id=tab, open=True)
        under = ac.until(lambda: height(tab) == full - LINE - PANEL)
        t.ok(f"the steps panel takes its room from the page too ({height(tab)})", under, height(tab))
        time.sleep(1)
        picture("agent-steps")
        ac.agents("linepanel", id=tab, open=False)
        t.ok("and gives it back closed", ac.until(lambda: height(tab) == full - LINE), height(tab))

        ac.agents("stop")
        t.ok("stopped, the line goes", ac.until(lambda: ac.agents().get("lined", []) == []), ac.agents())
        # Its tab left open has the line offering to close it (AgentDone)
        # in its place; kept, the page has its height back.
        t.ok("its done line in its place", ac.agents().get("done") and height(tab) == full - LINE, height(tab))
        sv.cmd({"do": "agents", "action": "done", "press": "keep"})
        t.ok("and the page has its height back", ac.until(lambda: height(tab) == full), height(tab))
    finally:
        for c in clients:
            c.close()
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
