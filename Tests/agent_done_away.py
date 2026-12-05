#!/usr/bin/env python3
"""An agent done having worked only out of sight, in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/agent_done_away.py
[PICTURES]`. A world of its own with coding agents on, an agent connected
through `lun mcp` as one is. No window is shown; with PICTURES, the window
is pictured in light and dark from its own drawing, never the screen, with
the tabs across the top and then down the side.

Checked: an agent that worked only in its headless pages, gone, leaves
"Done" where its card with Stop was, with its summary (what it typed, a
password only as bullets) and no line under any tab; Summary opens it, and
the cross puts it away; the next agent here takes its place; and one that
went nowhere and did nothing leaves nothing.
"""

import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("agent-done-away")
import agent_control as ac  # noqa: E402  (its Client, page server and helpers; its world name is put back below)

sv.use("agent-done-away")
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
            time.sleep(0.5)
            sv.cmd({"do": "picture", "path": str(PICTURES / f"{name}-{look}.png")})
        finally:
            sv.cmd({"do": "pages", "on": False})
    sv.cmd({"do": "ui", "look": "light"})


def away():
    return ac.agents().get("doneAway", [])


def connect(look=False):
    """An agent let in, its first page headless; or, with `look`, only
    listing tabs."""
    a = ac.Client("claude-code")
    call = ({"name": "list_tabs", "arguments": {}} if look
            else {"name": "open_tab", "arguments": {"url": f"{ac.BASE}/form?headless=1"}})
    n = a.send("tools/call", call)
    ac.until(lambda: ac.agents().get("state") == "asking")
    ac.agents("allow")
    out, err = ac.said(call["name"], {}, a.answer(n))
    return a, out, err


def work(a, page):
    read, _ = a.tool("read_page", page=page)
    a.tool("type", element=ac.node(read, "textbox", "Name")["element"], text="Ada")
    a.tool("type", element=ac.node(read, "textbox", "Password")["element"], text="hunter2")


def run(side):
    clients = []
    try:
        sv.setup(agents=True, sidebar=side)
        sv.launch()
        sv.sp("open", url=f"{ac.BASE}/yours")
        time.sleep(1)

        a, opened, err = connect()
        clients.append(a)
        t.ok("its page opens out of sight", not err and opened.get("page") == "p1", opened)
        work(a, "p1")
        a.close()
        clients.remove(a)
        ac.until(lambda: away() != [])
        done = away()
        t.ok("gone, it leaves Done where its card was, with its summary",
             len(done) == 1 and done[0]["client"] == "Claude Code"
             and "textbox “Name”: empty → “Ada”" in done[0]["summary"], done)
        t.ok("a password only as bullets", done and "hunter2" not in done[0]["summary"], done)
        t.ok("and no line under any tab: it left none", ac.agents().get("done") == [], ac.agents().get("done"))
        picture(f"agent-done-away-{'side' if side else 'top'}")
        if side:
            return

        ac.agents("done", away=True, press="summary")
        t.ok("Summary opens it", away() and away()[0]["summaryOpen"], away())
        ac.agents("done", away=True, press="summary", open=False)
        ac.agents("done", away=True, press="keep")
        t.ok("the cross puts it away", away() == [], away())

        # The next agent here takes its place. After a disconnect, Lun asks
        # no one for ten seconds (AgentControl.quiet).
        time.sleep(11)
        a, _, _ = connect()
        clients.append(a)
        work(a, "p1")
        a.close()
        clients.remove(a)
        ac.until(lambda: away() != [])
        time.sleep(11)
        b, _, _ = connect(look=True)
        clients.append(b)
        t.ok("the next agent here takes its place", ac.until(lambda: away() == [], within=3), away())

        # One that did nothing leaves nothing.
        b.close()
        clients.remove(b)
        ac.until(lambda: ac.agents().get("connected") is False)
        time.sleep(0.5)
        t.ok("one that did nothing leaves nothing", away() == [], away())
    finally:
        for c in clients:
            c.close()
        sv.finish()


def main():
    run(side=False)
    run(side=True)
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
