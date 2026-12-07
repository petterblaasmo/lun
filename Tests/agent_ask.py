#!/usr/bin/env python3
"""Ask before submitting, on a site you chose, in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/agent_ask.py
[PICTURES]`. A world of its own with coding agents on, an agent connected
through `lun mcp` as one is. No window is shown; with PICTURES, the window
is pictured in light and dark from its own drawing, never the screen.

Checked: off for a site, as every site is until you choose it, a submit
button is pressed without asking; on, Lun asks first, naming it, in the
bar over its page as you watch it, and the form is sent only once you say
Submit; Don't tells the agent
no, and nothing is sent; a call not answered in time is told to call again,
and your answer since is kept for that call; typing with submit and Enter
are asked about too, and a link that sends nothing is not; and the site's
choice is kept.
"""

import json
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("agent-ask")
import agent_control as ac  # noqa: E402  (its Client, page server and helpers; its world name is put back below)

sv.use("agent-ask")
ac.AGENT_SOCK = f"{sv.SUPPORT}/Agent/agent.sock"
PICTURES = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else None
PATIENCE = 2.0
SITE = "127.0.0.1"
t = sv.T()


def picture(name, over=False):
    """`over`: with what Lun draws over the page (the question at its
    foot), the page's picture put under it rather than over the window."""
    if PICTURES is None:
        return
    PICTURES.mkdir(parents=True, exist_ok=True)
    for look in ("light", "dark"):
        sv.cmd({"do": "ui", "look": look})
        time.sleep(0.8)
        sv.cmd({"do": "pages", "on": True})
        try:
            time.sleep(0.5)
            sv.cmd({"do": "picture", "path": str(PICTURES / f"{name}-{look}.png"), **({"page": False} if over else {})})
        finally:
            sv.cmd({"do": "pages", "on": False})
    sv.cmd({"do": "ui", "look": "light"})


def asked():
    return ac.agents().get("ask", {}).get("questions", [])


def call(client, tool, **args):
    """Sent, not waited for: answered later with `client.answer`."""
    return client.send("tools/call", {"name": tool, "arguments": args})


def back(client):
    client.tool("navigate", page="p1", url=f"{ac.BASE}/form")
    read, _ = client.tool("read_page", page="p1")
    return read


def main():
    clients = []
    try:
        sv.setup(agents=True)
        sv.launch()
        yours = sv.sp("open", url=f"{ac.BASE}/yours")["resultID"].lower()
        time.sleep(1)

        a = ac.Client("claude-code")
        clients.append(a)
        n = call(a, "open_tab", url=f"{ac.BASE}/form", live=True)
        ac.until(lambda: ac.agents().get("state") == "asking")
        ac.agents("allow")
        opened, err = ac.said("open_tab", {}, a.answer(n))
        t.ok("its live tab opens, under its card", not err and opened.get("page") == "p1"
             and [p["asYou"] for p in ac.agents().get("listed", [])] == [True], [opened, ac.agents().get("listed")])
        tab = ac.agents().get("workingOn")
        ac.agents("look", page="p1")

        # Off: as every site is until you choose it.
        read, _ = a.tool("read_page", page="p1")
        out, err = a.tool("click", element=ac.node(read, "button", "Send")["element"])
        t.ok("off: Send is pressed without asking", not err and "/done" in out.get("url", ""), out)

        # On, as the site's card turns it on.
        ac.agents("asksite", site=SITE, on=True, patience=30)
        t.ok("on for the site", ac.agents().get("ask", {}).get("sites") == [SITE], ac.agents().get("ask"))
        read = back(a)
        n = call(a, "click", element=ac.node(read, "button", "Send")["element"])
        q = ac.until(lambda: asked())
        qs = asked()
        t.ok("on: it asks first, naming the button",
             q and len(qs) == 1 and qs[0]["what"] == "button “Send”" and qs[0]["waiting"], qs)
        picture("agent-ask")
        ac.agents("lineask", id=tab, allow=True)
        out, err = ac.said("click", {}, a.answer(n))
        t.ok("Submit: the form is sent", not err and "/done" in out.get("url", ""), out)
        t.ok("and the question goes", asked() == [], asked())

        read = back(a)
        n = call(a, "click", element=ac.node(read, "button", "Send")["element"])
        ac.until(lambda: asked())
        ac.agents("lineask", id=tab, allow=False)
        out, err = ac.said("click", {}, a.answer(n))
        t.ok("Don't: the agent is told no", err and ac.code(out) == "declined", out)
        state, _ = a.tool("view_state", page="p1")
        t.ok("and nothing is sent", "/done" not in json.dumps(state), state)

        # Not answered in time: told to call again; the answer kept.
        ac.agents("asksite", site=SITE, on=True, patience=PATIENCE)
        n = call(a, "click", element=ac.node(read, "button", "Send")["element"])
        out, err = ac.said("click", {}, a.answer(n))
        t.ok("not answered in time: told you're being asked", err and ac.code(out) == "waiting_for_person", out)
        qs = asked()
        t.ok("the question stays up", len(qs) == 1 and not qs[0]["waiting"], qs)
        ac.agents("lineask", id=tab, allow=True)
        ac.agents("asksite", site=SITE, on=True, patience=30)
        out, err = a.tool("click", element=ac.node(read, "button", "Send")["element"])
        t.ok("called again after Submit: it goes through", not err and "/done" in out.get("url", ""), out)

        # Typing with submit, and Enter, are asked about; a link isn't.
        read = back(a)
        n = call(a, "type", element=ac.node(read, "textbox", "Name")["element"], text="Ada", submit=True)
        ac.until(lambda: asked())
        qs = asked()
        t.ok("typing with submit is asked about", len(qs) == 1 and qs[0]["what"] == "Enter in textbox “Name”", qs)
        ac.agents("lineask", id=tab, allow=False)
        out, err = ac.said("type", {}, a.answer(n))
        t.ok("and Don't tells it no", err and ac.code(out) == "declined", out)
        n = call(a, "press", page="p1", key="Enter")
        ac.until(lambda: asked())
        t.ok("Enter is asked about", [q["what"] for q in asked()] == ["Enter"], asked())
        ac.agents("lineask", id=tab, allow=False)
        out, err = ac.said("press", {}, a.answer(n))
        t.ok("and refused when you say no", err and ac.code(out) == "declined", out)
        read, _ = a.tool("read_page", page="p1")
        out, err = a.tool("click", element=ac.node(read, "link", "A file")["element"])
        t.ok("a link that sends nothing isn't asked about", asked() == [] and ac.code(out) != "waiting_for_person", out)

        # In a tab of yours (a dev server's), in front: asked at the
        # window's foot, there being no bar of the agent's over it.
        # Another agent, let use your dev servers.
        sv.cmd({"do": "select", "id": yours})
        d = ac.Client("codex")
        clients.append(d)
        n = call(d, "list_tabs")
        ac.until(lambda: ac.agents().get("state") == "asking")
        ac.agents("allow", dev=True)
        listed, _ = ac.said("list_tabs", {}, d.answer(n))
        mine = next((p for p in listed.get("tabs", []) if p["url"].endswith("/yours")), None)
        t.ok("your dev tab is the agent's to use", mine is not None, listed)
        if mine:
            read, _ = d.tool("read_page", page=mine["page"])
            n = call(d, "click", element=ac.node(read, "button", "Send")["element"])
            ac.until(lambda: asked())
            qs = asked()
            t.ok("in your tab: asked about, in the tab in front", len(qs) == 1 and yours.startswith(qs[0]["tab"]), (qs, yours))
            picture("agent-ask-yours", over=True)
            ac.agents("lineask", id=yours, allow=False)
            out, err = ac.said("click", {}, d.answer(n))
            t.ok("and Don't there tells it no", err and ac.code(out) == "declined", out)

        # Off again.
        ac.agents("asksite", site=SITE, on=False)
        read = back(a)
        out, err = a.tool("click", element=ac.node(read, "button", "Send")["element"])
        t.ok("off again: not asked", not err and "/done" in out.get("url", ""), out)
        ac.agents("asksite", site=SITE, on=True)
    finally:
        for c in clients:
            c.close()
        sv.quit()
        time.sleep(0.5)

    # Kept between launches (the world wiped only after).
    try:
        sv.launch()
        t.ok("the site's choice is kept", ac.agents().get("ask", {}).get("sites") == [SITE], ac.agents().get("ask"))
    finally:
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
