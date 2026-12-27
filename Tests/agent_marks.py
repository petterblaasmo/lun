#!/usr/bin/env python3
"""Where an agent acts in a tab of yours, and its notifications, in a
hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/agent_marks.py
[PICTURES]`. A world of its own with coding agents on, an agent connected
through `lun mcp` as one is. No window is shown, and nothing is posted to
the Mac: a test run keeps what it would have posted. With PICTURES, the
window is pictured in light and dark from its own drawing, never the
screen.

Checked, in your tab on a dev server it was let use: the element it types
in is marked over the page with what it does, for a moment, and not in its
headless pages; the button it asks before pressing stays marked while it
asks, and goes once you answer, or scroll the page; it is said in a
notification when it asks before submitting and when it asks you to take
over a page; and not when it is done, by itself or stopped by you.
"""

import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("agent-marks")
import agent_control as ac  # noqa: E402  (its Client, page server and helpers; its world name is put back below)

sv.use("agent-marks")
ac.AGENT_SOCK = f"{sv.SUPPORT}/Agent/agent.sock"
PICTURES = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else None
t = sv.T()


def picture(name, marks=False):
    if PICTURES is None:
        return
    PICTURES.mkdir(parents=True, exist_ok=True)
    for look in ("light", "dark"):
        sv.cmd({"do": "ui", "look": look})
        time.sleep(0.8)
        sv.cmd({"do": "pages", "on": True})
        try:
            time.sleep(0.5)
            sv.cmd({"do": "picture", "path": str(PICTURES / f"{name}-{look}.png"), "marks": marks})
        finally:
            sv.cmd({"do": "pages", "on": False})
    sv.cmd({"do": "ui", "look": "light"})


def marks():
    return ac.agents().get("marks", [])


def notices():
    # Its question is said too (agent_needs.py): only what it asks once in.
    return [n for n in sv.cmd({"do": "notifications"})["recorded"]
            if n["kind"] == "agent" and not n["title"].endswith("wants to use Lun")]


def connect(path):
    """Let use your dev servers: it opens the page in your tab on one."""
    a = ac.Client("claude-code")
    n = a.send("tools/call", {"name": "open_tab", "arguments": {"url": f"{ac.BASE}{path}"}})
    ac.until(lambda: ac.agents().get("state") == "asking")
    ac.agents("allow", dev=True)
    out, err = ac.said("open_tab", {}, a.answer(n))
    return a, out, err


def main():
    clients = []
    try:
        sv.setup(agents=True)
        sv.launch()
        sv.sp("open", url=f"{ac.BASE}/yours")
        time.sleep(1)

        a, opened, err = connect("/form")
        clients.append(a)
        t.ok("it opens the page in your dev tab", not err and opened.get("page") == "p1" and opened.get("dev"), opened)
        tab = ac.agents().get("workingOn")
        t.ok("listed under its card, as a tab of yours", ac.agents().get("yours") == [tab], ac.agents().get("yours"))
        ac.agents("lineselect", id=tab)

        ac.agents("marklasting", seconds=20)
        read, _ = a.tool("read_page", page="p1")
        a.tool("type", element=ac.node(read, "textbox", "Name")["element"], text="Ada")
        ms = marks()
        t.ok("the field it types in is marked, with what it does",
             len(ms) == 1 and ms[0]["tab"] == tab and ms[0]["verb"] == "Type" and ms[0]["box"][2] > 0, ms)
        picture("agent-mark", marks=True)
        ac.agents("marklasting", seconds=1)
        a.tool("click", element=ac.node(read, "textbox", "Name")["element"])
        t.ok("for a moment", ac.until(lambda: marks() == [], within=4), marks())

        head, _ = a.tool("open_tab", url=f"{ac.BASE}/form?headless=1", new=True)
        hread, _ = a.tool("read_page", page=head["page"])
        a.tool("type", element=ac.node(hread, "textbox", "Name")["element"], text="Bo")
        t.ok("not in its headless pages", marks() == [], marks())

        # Notifications: before it submits, and when it needs you.
        ac.agents("asksite", site="127.0.0.1", on=True, patience=30)
        read, _ = a.tool("read_page", page="p1")
        n = a.send("tools/call", {"name": "click", "arguments": {"element": ac.node(read, "button", "Send")["element"]}})
        ac.until(lambda: ac.agents().get("ask", {}).get("questions"))
        said = notices()
        t.ok("asking before it submits is said",
             len(said) == 1 and said[0]["title"] == "Claude Code asks before submitting"
             and said[0]["body"].startswith("button “Send” on 127.0.0.1") and said[0]["tab"].lower().startswith(tab), said)
        ms = marks()
        t.ok("the button it asks about is marked while it asks",
             len(ms) == 1 and ms[0]["verb"] == "Submit?" and ms[0]["held"] and ms[0]["box"][2] > 0, ms)
        picture("agent-ask-mark", marks=True)
        time.sleep(1.5)
        t.ok("and stays, however long you take", len(marks()) == 1, marks())
        ac.agents("lineask", id=tab, allow=False)
        a.answer(n)
        t.ok("answered, the mark goes", marks() == [], marks())
        n = a.send("tools/call", {"name": "click", "arguments": {"element": ac.node(read, "button", "Send")["element"]}})
        ac.until(lambda: ac.agents().get("ask", {}).get("questions"))
        held = marks()
        ac.agents("touch", id=tab, scrolled=True)
        t.ok("scrolled, the page moved under it: the mark goes", len(held) == 1 and marks() == [], [held, marks()])
        t.ok("and is back once the page is still", ac.until(lambda: marks()[:1] and marks()[0]["box"] == held[0]["box"], 5), marks())
        ac.agents("lineask", id=tab, allow=False)
        a.answer(n)
        ac.agents("asksite", site="127.0.0.1", on=False)

        n = a.send("tools/call", {"name": "show_tab", "arguments": {"page": head["page"], "ask": "Sign in for me, please"}})
        ac.until(lambda: len(notices()) == 3)
        said = notices()
        t.ok("asking you to take over is said", len(said) == 3 and said[2]["title"] == "Claude Code needs you"
             and said[2]["body"] == "Sign in for me, please", said)
        a.answer(n)

        # Done by itself: nothing said, its chat does.
        a.close()
        clients.remove(a)
        ac.until(lambda: ac.agents().get("connected") is False)
        time.sleep(0.5)
        t.ok("done by itself, nothing is said", len(notices()) == 3, notices())

        # Stopped by you: nothing said. After a stop or a disconnect, Lun
        # asks no one for ten seconds (AgentControl.quiet).
        time.sleep(11)
        b, opened, err = connect("/form?again=1")
        clients.append(b)
        ac.agents("stop")
        ac.until(lambda: ac.agents().get("connected") is False)
        time.sleep(0.5)
        t.ok("stopped by you, nothing is said", len(notices()) == 3, notices())
    finally:
        for c in clients:
            c.close()
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
