#!/usr/bin/env python3
"""A coding agent's first call to a Lun that has never had agents turned on,
in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/agent_fresh.py`. Two worlds
of their own with "Let coding agents use Lun" never touched and nothing
running in them; the helper inside the build (Contents/Helpers/lun mcp
--world …) is asked for its tabs as Claude Code would.

- Two agents calling at once open one Lun between them, not one each.
- That Lun listens with the setting off, only to ask: the question says that
  allowing turns the setting on, and Allow does, and the call is answered.
- The setting turned off in Settings: the socket goes, and Lun remembers it
  was turned off.
- In the second world, Don't Allow leaves the setting off and still asking;
  asked again, Stop Asking refuses the agent, the socket goes, and Lun
  remembers it was turned off.

Everything is removed afterwards.
"""

import json
import os
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("agent-fresh")
HELPER = str(Path(sv.APP) / "Contents" / "Helpers" / "lun")
t = sv.T()


def agent_sock(): return f"{sv.SUPPORT}/Agent/agent.sock"


def mcp(*calls):
    """The helper, started once, given these calls, and its answers."""
    lines = [{"jsonrpc": "2.0", "id": 0, "method": "initialize",
              "params": {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "claude-code"}}}]
    lines += [{"jsonrpc": "2.0", "id": i + 1, "method": "tools/call", "params": {"name": name, "arguments": args}}
              for i, (name, args) in enumerate(calls)]
    p = subprocess.Popen([HELPER, "mcp", "--world", sv.W], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                         stderr=subprocess.DEVNULL, text=True)
    for line in lines:
        p.stdin.write(json.dumps(line) + "\n")
    p.stdin.flush()
    return p


def call(p, id, name, args=None):
    p.stdin.write(json.dumps({"jsonrpc": "2.0", "id": id, "method": "tools/call",
                              "params": {"name": name, "arguments": args or {}}}) + "\n")
    p.stdin.flush()


def answer(p, patience=90):
    end = time.time() + patience
    while time.time() < end:
        line = p.stdout.readline()
        if not line:
            break
        message = json.loads(line)
        if message.get("id"):
            result = message["result"]
            return json.loads(result["content"][0]["text"]), bool(result.get("isError"))
    return {}, True


def until(check, within=60):
    end = time.time() + within
    while time.time() < end:
        try:
            if check():
                return True
        except (OSError, RuntimeError, ValueError):
            pass
        time.sleep(0.25)
    return False


def agents(action=None):
    return sv.cmd({"do": "agents", **({"action": action} if action else {})})


def code(said): return said.get("error", {}).get("code")


def done(p):
    p.stdin.close()
    p.wait(10)


def of_this_world():
    """The Luns this build runs for this world: scripts/probes.py can have
    another probe's open beside it."""
    said = subprocess.run(["ps", "-xEww", "-o", "pid=,command="], capture_output=True, text=True, errors="replace").stdout
    return {line.split()[0] for line in said.splitlines() if f" SEARCH_PROBE={sv.W} " in f"{line} "} & sv.running()


def allowed():
    """Two agents at once, one Lun between them; Allow turns the setting on."""
    sv.setup()
    t.ok("nothing running, the setting never touched", not sv.pids() and not os.path.exists(sv.SOCK))
    first, second = mcp(("list_tabs", {})), mcp(("list_tabs", {}))
    t.ok("the helper opened Lun", until(lambda: os.path.exists(sv.SOCK)), sv.pids())
    sv.started.update(sv.holding())
    time.sleep(3)
    opened = of_this_world()
    t.ok("two agents at once: one Lun between them", len(opened) == 1, opened)
    t.ok("off, it listens to ask", until(lambda: agents().get("state") == "asking"), agents())
    state = agents()
    t.ok("off and asking: dormant, the setting still off", state.get("dormant") is True and state.get("on") is False, state)
    t.ok("the question says Allow turns it on", state.get("turnsOnDrawn") is True, state)
    agents("allow")
    t.ok("Allow turns the setting on", until(lambda: agents().get("on") is True, 5), agents())
    # The other, waiting its turn, is asked as any agent is with it on.
    t.ok("the other is asked next", until(lambda: agents().get("waiting") == 1, 20), agents())
    t.ok("with it on, nothing about turning it on", agents().get("turnsOnDrawn") is False, agents())
    agents("allow")
    # Either may have stopped waiting for the person meanwhile, as a call
    # does after a while; it is made again, as the agent is told to.
    for n, p in enumerate((first, second)):
        said, err = answer(p, 30)
        if err and code(said) == "waiting_for_person":
            call(p, 9, "list_tabs")
            said, err = answer(p, 30)
        t.ok(f"allowed: agent {n + 1}'s call is answered", not err and "tabs" in said, said)
    done(first)
    done(second)

    agents("off")
    t.ok("turned off in Settings: the socket goes", until(lambda: not os.path.exists(agent_sock()), 10))
    t.ok("and Lun keeps that it was turned off", agents().get("turnedOff") is True, agents())
    sv.finish()


def stopped():
    """Don't Allow keeps it off and asking; Stop Asking stops listening."""
    sv.use("agent-fresh-stop")
    sv.setup()
    p = mcp(("list_tabs", {}))
    t.ok("stop: the helper opened Lun", until(lambda: os.path.exists(sv.SOCK)), sv.pids())
    sv.started.update(sv.holding())
    t.ok("stop: asked", until(lambda: agents().get("state") == "asking"), agents())
    agents("deny")
    said, err = answer(p, 30)
    t.ok("Don't Allow: the agent is told no", err and code(said) == "not_allowed", said)
    done(p)
    state = agents()
    t.ok("Don't Allow: still off, still listening to ask",
         state.get("on") is False and state.get("turnedOff") is False and os.path.exists(agent_sock()), state)
    p = mcp(("list_tabs", {}))
    t.ok("asked again", until(lambda: agents().get("state") == "asking", 20), agents())
    agents("stopAsking")
    said, err = answer(p, 30)
    t.ok("Stop Asking: the agent is told no", err and code(said) == "not_allowed", said)
    done(p)
    t.ok("Stop Asking: the socket goes", until(lambda: not os.path.exists(agent_sock()), 10))
    state = agents()
    t.ok("Stop Asking: off, and kept as turned off", state.get("on") is False and state.get("turnedOff") is True, state)
    sv.finish()


def main():
    try:
        allowed()
        stopped()
    finally:
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
