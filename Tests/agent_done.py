#!/usr/bin/env python3
"""An agent's pages under its card, and Done where its card was once it
goes, in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/agent_done.py
[PICTURES]`. A world of its own with coding agents on, an agent connected
through `lun mcp` as one is. No window is shown; with PICTURES, the window
is pictured in light and dark from its own drawing, never the screen, with
the tabs across the top and then down the side.

Checked: a live tab it opens is a page of its own under its card, signed
in as you, in none of your rows, and a tab of yours on a dev server it
works in is listed there too; gone, it leaves "Done" where its card was,
with its summary (what it typed, a password only as bullets), its live
tab left under it and its other pages closed; Summary opens it; the next
agent here leaves a Done with a page left alone, and × closes the page and
puts Done away; a Done with nothing left goes when the next agent comes;
and one that went nowhere and did nothing leaves nothing.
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


def done():
    return ac.agents().get("done", [])


def connect(look=False, dev=False):
    """An agent let in, its first page headless; or, with `look`, only
    listing tabs."""
    a = ac.Client("claude-code")
    call = ({"name": "list_tabs", "arguments": {}} if look
            else {"name": "open_tab", "arguments": {"url": f"{ac.BASE}/form?headless=1", "new": True}})
    n = a.send("tools/call", call)
    ac.until(lambda: ac.agents().get("state") == "asking")
    ac.agents("allow", dev=dev)
    out, err = ac.said(call["name"], {}, a.answer(n))
    return a, out, err


def work(a, page):
    read, _ = a.tool("read_page", page=page)
    a.tool("type", element=ac.node(read, "textbox", "Name")["element"], text="Ada")
    a.tool("type", element=ac.node(read, "textbox", "Password")["element"], text="hunter2")


def gone(a, clients):
    a.close()
    clients.remove(a)
    ac.until(lambda: ac.agents().get("connected") is False)
    time.sleep(0.5)


def run(side):
    clients = []
    try:
        sv.setup(agents=True, sidebar=side)
        sv.launch()
        yours = sv.sp("open", url=f"{ac.BASE}/yours")["resultID"]
        time.sleep(1)
        rows = len(sv.cmd({"do": "tabs"})["tabs"])

        a, opened, err = connect(dev=True)
        clients.append(a)
        t.ok("its page opens out of sight", not err and opened.get("page") == "p1" and opened.get("headless"), opened)
        live, err = a.tool("open_tab", url=f"{ac.BASE}/form?live=1", live=True, new=True)
        t.ok("a live tab: a page of its own, not headless", not err and live.get("page") and not live.get("headless"), live)
        mine, err = a.tool("open_tab", url=f"{ac.BASE}/yours")
        t.ok("your dev tab, worked in", not err and mine.get("dev"), mine)
        st = ac.agents()
        t.ok("under its card: its pages, the live one signed in as you",
             [p["asYou"] for p in st.get("listed", [])] == [False, True], st.get("listed"))
        t.ok("and your tab on the dev server", st.get("yours") == [yours[:8].lower()], (st.get("yours"), yours))
        t.ok("in none of your rows", len(sv.cmd({"do": "tabs"})["tabs"]) == rows, sv.cmd({"do": "tabs"})["tabs"])
        picture(f"agent-card-rows-{'side' if side else 'top'}")
        work(a, "p1")
        gone(a, clients)
        ac.until(lambda: done() != [])
        d = done()
        t.ok("gone, it leaves Done where its card was, with its summary",
             len(d) == 1 and d[0]["client"] == "Claude Code"
             and "textbox “Name”: empty → “Ada”" in d[0]["summary"], d)
        t.ok("a password only as bullets", d and "hunter2" not in d[0]["summary"], d)
        t.ok("its live tab left under it, its other page closed",
             d and len(d[0]["left"]) == 1 and ac.agents().get("pages") == 1, (d, ac.agents().get("pages")))
        picture(f"agent-done-{'side' if side else 'top'}")
        if side:
            return

        ac.agents("done", press="summary")
        t.ok("Summary opens it", done() and done()[0]["summaryOpen"], done())
        ac.agents("done", press="summary", open=False)

        # The next agent here: a Done with a page left stays. After a
        # disconnect, Lun asks no one for ten seconds (AgentControl.quiet).
        time.sleep(11)
        b, _, _ = connect(look=True)
        clients.append(b)
        time.sleep(0.5)
        t.ok("the next agent here leaves it, with its page", len(done()) == 1 and len(done()[0]["left"]) == 1, done())
        ac.agents("done", press="close")
        t.ok("its × closes the page and puts Done away", done() == [] and ac.agents().get("pages") == 0,
             (done(), ac.agents().get("pages")))
        gone(b, clients)
        t.ok("one that did nothing leaves nothing", done() == [], done())

        # A Done with nothing left goes when the next agent comes.
        time.sleep(11)
        a, _, _ = connect()
        clients.append(a)
        work(a, "p1")
        gone(a, clients)
        ac.until(lambda: done() != [])
        t.ok("done with nothing left", done() and done()[0]["left"] == [], done())
        time.sleep(11)
        b, _, _ = connect(look=True)
        clients.append(b)
        t.ok("the next agent here takes its place", ac.until(lambda: done() == [], within=3), done())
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
