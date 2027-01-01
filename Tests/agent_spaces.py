#!/usr/bin/env python3
"""Which of your spaces an agent's live tab opens in (SpaceChoice).

Build first (`./build.sh`), then `python3 Tests/agent_spaces.py`. Started
hidden, in a world of its own, with two spaces that each have sign-ins of
their own. A made-up site is signed in to in the second only, by a cookie;
the window stays on the first. The agent, told nothing, lands in the second;
named, in the one it names, which is remembered for the site; and it is told
which space it got, why, and which other it could be.
"""
import sys
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402
import agent_control as ac  # noqa: E402

sv.use("agent-spaces")
ac.AGENT_SOCK = f"{sv.SUPPORT}/Agent/agent.sock"
from agent_control import Client, agents, until  # noqa: E402

t = sv.T()


def connect():
    c = Client("claude-code")
    threading.Thread(target=lambda: (until(lambda: agents().get("state") == "asking", 20), agents("allow")),
                     daemon=True).start()
    return c


def main():
    a = None
    try:
        sv.setup(agents=True, sidebar=True, **{"tabs.groups": False})
        sv.launch()
        # On another host, so nothing here is of the site.
        other = sv.BASE.replace("127.0.0.1", "localhost")
        sv.loaded(sv.sp("open", url=f"{other}/mine")["resultID"])
        first = sv.sp("state")["spaceID"]
        sv.cmd({"do": "space", "action": "new", "name": "Second", "fresh": True})
        time.sleep(1)
        there = sv.page("app/home")
        sv.ev(there, "document.cookie = 'user_session=abcdefgh12345678; path=/; max-age=86400'")
        t.ok("signed in to the site in the second space", "user_session" in str(sv.ev(there, "document.cookie")))
        # Its tab goes elsewhere: the cookie is to say it, not the tab.
        sv.ev(there, f"location.href = '{other}/elsewhere'; 1")
        time.sleep(1)
        sv.sp("space", spaceAction="go", spaceID=first)
        time.sleep(1)

        a = connect()
        spaces, err = a.tool("list_spaces")
        names = [s["space"] for s in spaces.get("spaces", [])]
        t.ok("list_spaces: both, by name", not err and len(names) == 2 and names[1] == "Second", spaces)
        home = names[0]
        known, err = a.tool("list_spaces", url=f"{sv.BASE}/app/home")
        best = [s["space"] for s in known.get("spaces", []) if s.get("likeliest")]
        t.ok("list_spaces with an address: the one signed in is likeliest", best == ["Second"], known)

        got, err = a.tool("open_tab", url=f"{sv.BASE}/app/home", live=True)
        t.ok("unnamed: opened in the space signed in to the site", not err and got.get("space") == "Second", got)
        t.ok("…and says why", "signed in" in str(got.get("spaceWhy")), got)
        t.ok("…the window still on your own space", sv.sp("state")["spaceID"] == first)
        a.tool("close_tab", page=got.get("page", ""))

        got, err = a.tool("open_tab", url=f"{sv.BASE}/app/home", space=home.upper())
        t.ok("named, in any case: opened there, signed in as you are there", not err and got.get("space") == home, got)
        a.tool("close_tab", page=got.get("page", ""))
        got, err = a.tool("open_tab", url=f"{sv.BASE}/app/home", live=True)
        t.ok("unnamed after that: the one named for this site", not err and got.get("space") == home, got)
        t.ok("…with the other it could be, to check the account against",
             [s["space"] for s in got.get("otherSpaces", [])] == ["Second"] and got.get("spaceHint"), got)
        a.tool("close_tab", page=got.get("page", ""))

        got, err = a.tool("open_tab", url=f"{sv.BASE}/app/home", space="Nowhere")
        t.ok("a space there isn't: refused, with the ones there are", err and "Second" in str(got), got)
        got, err = a.tool("open_tab", url=f"{sv.BASE}/app/home")
        t.ok("headless as before: no space of yours", not err and "space" not in got, got)
    finally:
        if a:
            a.close()
        sv.finish()
        t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
