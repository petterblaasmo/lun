#!/usr/bin/env python3
"""Where an agent is shown with more than one space: its card in the space
it works in, and one line in the others that goes there (AgentElsewhere).

Build first (`./build.sh`), then

    python3 Tests/agent_in_its_space.py [PICTURES]

Started hidden, in a world of its own. With PICTURES, the window is pictured
from its own drawing in light and dark, never the screen.
"""
import sys
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402
import agent_control as ac  # noqa: E402

sv.use("agent-in-its-space")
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
        time.sleep(0.6)
        sv.cmd({"do": "pages", "on": True})
        try:
            time.sleep(0.4)
            sv.cmd({"do": "picture", "path": str(PICTURES / f"{name}-{look}.png")})
        finally:
            sv.cmd({"do": "pages", "on": False})
    sv.cmd({"do": "ui", "look": "light"})


def shown():
    each = (agents().get("each") or [{}])[0]
    return each.get("space"), each.get("elsewhere")


def here():
    return (agents().get("each") or [{}])[0].get("here", [])


def go(space):
    sv.sp("space", spaceAction="go", spaceID=space)
    time.sleep(0.8)


def main():
    a = None
    try:
        sv.setup(agents=True, sidebar=True, **{"tabs.groups": False})
        sv.launch()
        sv.page("mine")
        home = sv.sp("state")["spaceID"]
        sv.cmd({"do": "space", "action": "new", "name": "Work", "fresh": True})
        time.sleep(1)
        sv.page("report")
        work = sv.sp("state")["spaceID"]
        go(home)

        a = Client("claude-code")
        threading.Thread(target=lambda: (until(lambda: agents().get("state") == "asking", 20), agents("allow")),
                         daemon=True).start()
        opened, err = a.tool("open_tab", url=f"{sv.BASE}/invoices", space="Work")
        page = opened.get("page", "")
        t.ok("the agent opened a page in Work", not err and opened.get("space") == "Work", opened)
        t.ok("from your other space it is a line that says Work", shown() == ("Work", True), shown())
        t.ok("…and your space stays on screen", sv.sp("state")["spaceID"] == home)
        picture("elsewhere")

        go(work)
        t.ok("in Work, its card", shown() == ("Work", False), shown())
        picture("its-space")
        go(home)

        # Its page picked from elsewhere (a notification's click): in Work.
        agents("look", page=page)
        time.sleep(1)
        t.ok("its page is looked at in Work", sv.sp("state")["spaceID"] == work and agents().get("stage", {}).get("open") is True,
             (sv.sp("state")["spaceID"], agents().get("stage")))
        picture("watching")
        sv.sp("state")
        go(home)
        t.ok("back in your space, not over it", agents().get("stage", {}).get("open") is False, agents().get("stage"))

        other, err = a.tool("open_tab", url=f"{sv.BASE}/recipes", space=spaces_first(a))
        t.ok("gone on in the space you are in, its card is here", not err and shown()[1] is False, (other, shown()))
        t.ok("…with the page it has here, not Work's", len(here()) == 1, here())
        go(work)
        t.ok("in Work, a card too, with the page it left there", shown()[1] is False and len(here()) == 1, (shown(), here()))
        picture("left-here")

        # Waiting for you, seen from a third space: who, and that it needs
        # you, before a long name of a space is.
        sv.cmd({"do": "space", "action": "new", "name": "Third"})
        time.sleep(1)
        a.tool("open_tab", url=f"{sv.BASE}/recipes", space="Work", new=True)
        a.tool("show_tab", page=page, ask="Enter the code", take_over=True)
        time.sleep(0.6)
        t.ok("from a third space: a line, no page", shown()[1] is True and here() == [], (shown(), here()))
        picture("needs-you")
        sv.cmd({"do": "ui", "sidebar": False})
        time.sleep(1)
        picture("needs-you-strip")
        a.tool("disconnect")
    finally:
        if a:
            a.close()
        sv.finish()
        t.done()
    sys.exit(1 if t.failed else 0)


def spaces_first(a):
    return a.tool("list_spaces")[0]["spaces"][0]["space"]


if __name__ == "__main__":
    main()
