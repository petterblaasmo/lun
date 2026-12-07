#!/usr/bin/env python3
"""When an agent needs you (AgentNeeds), in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/agent_needs.py`.
A world of its own with coding agents on, agents connected through
`lun mcp` as one is. No window is shown, and nothing is posted to the Mac or
put on the Dock: a test run keeps what it would have posted, taken back and
counted.

Checked, with Lun not in front: its question is said in a notification
and counted on the Dock, a second agent waiting is counted too; answered,
the question's notification is taken back; a page it asks you to take over
is said once however often it asks, and stays up past its call's wait;
hidden, it is taken back; a step held before it submits is said, and taken
back once you answer; and once nothing is asked, the count goes.
"""

import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("agent-needs")
import agent_control as ac  # noqa: E402  (its Client, page server and helpers; its world name is put back below)

sv.use("agent-needs")
ac.AGENT_SOCK = f"{sv.SUPPORT}/Agent/agent.sock"
t = sv.T()


def notified():
    return sv.cmd({"do": "notifications"})


def said():
    return [n for n in notified()["recorded"] if n["kind"] == "agent"]


def needs():
    return ac.agents().get("needs", {})


def main():
    clients = []
    other = None
    try:
        sv.setup(agents=True)
        sv.launch()
        sv.sp("open", url=f"{ac.BASE}/yours")
        time.sleep(1)

        a = ac.Client("claude-code")
        clients.append(a)
        n = a.send("tools/call", {"name": "open_tab", "arguments": {"url": f"{ac.BASE}/form"}})
        ac.until(lambda: ac.agents().get("state") == "asking")
        ac.until(lambda: len(said()) == 1)
        first = said()
        t.ok("its question is said, without Lun in front",
             len(first) == 1 and first[0]["title"] == "Claude Code wants to use Lun", first)
        t.ok("and counted on the Dock", needs().get("badge") == "1", needs())

        other = ac.raw_hold("codex")
        ac.until(lambda: needs().get("badge") == "2")
        t.ok("a second one waiting is counted too", needs().get("badge") == "2", needs())

        ac.agents("allow")
        opened, err = ac.said("open_tab", {}, a.answer(n))
        ac.until(lambda: needs().get("badge") == "1")
        gone = notified()["withdrawn"]
        t.ok("answered, its notification is taken back",
             not err and len(gone) == 1 and gone[0] == first[0]["id"], [opened, gone])
        other.close()
        other = None
        ac.until(lambda: needs().get("badge") == "")
        t.ok("the other gone, nothing is counted", needs().get("badge") == "", needs())

        page = opened["page"]
        before = len(said())
        shown, err = a.tool("show_tab", page=page, ask="Sign in for me, please", wait=1)
        t.ok("asked to take a page over, its call waits and times out", not err and shown.get("timeout"), shown)
        t.ok("it is said once, and counted",
             len(said()) == before + 1 and said()[-1]["title"] == "Claude Code needs you"
             and needs().get("badge") == "1", [said()[before:], needs()])
        a.tool("show_tab", page=page, ask="Sign in for me, please")
        t.ok("asked again: still one, said once", len(said()) == before + 1 and needs().get("badge") == "1",
             [said()[before:], needs()])
        a.tool("hide_tab", page=page)
        ac.until(lambda: needs().get("badge") == "")
        t.ok("hidden, it is taken back", notified()["withdrawn"][-1] == said()[-1]["id"] and needs().get("badge") == "",
             [notified()["withdrawn"], needs()])

        # Asked before it submits, in a tab of yours it opened.
        live, _ = a.tool("open_tab", url=f"{ac.BASE}/form?live=1", live=True)
        ac.agents("asksite", site="127.0.0.1", on=True, patience=30)
        read, _ = a.tool("read_page", page=live["page"])
        n = a.send("tools/call", {"name": "click", "arguments": {"element": ac.node(read, "button", "Send")["element"]}})
        ac.until(lambda: needs().get("badge") == "1")
        held = said()[-1]
        t.ok("a step held before it submits is said",
             held["title"] == "Claude Code asks before submitting" and needs()["open"][0]["kind"] == "submit",
             [held, needs()])
        tab = ac.agents().get("workingOn")
        ac.agents("lineask", id=tab, allow=False)
        a.answer(n)
        ac.until(lambda: needs().get("badge") == "")
        t.ok("answered, taken back, and nothing counted",
             notified()["withdrawn"][-1] == held["id"] and needs().get("badge") == "", [notified()["withdrawn"], needs()])
        ac.agents("asksite", site="127.0.0.1", on=False)

        a.close()
        clients.remove(a)
        ac.until(lambda: ac.agents().get("connected") is False)
        time.sleep(0.5)
        t.ok("done, nothing is said", not said()[-1]["title"].endswith("done"), said()[-1])
    finally:
        if other:
            other.close()
        for c in clients:
            c.close()
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
