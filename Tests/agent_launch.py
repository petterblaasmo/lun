#!/usr/bin/env python3
"""The agent's helper opening Lun when it isn't running (LunLauncher), in a
hidden probe.

Build first (`./build.sh`), then `python3 Tests/agent_launch.py`. A world
of its own with "Let coding agents use Lun" on and nothing running in it:
the helper inside the build (Contents/Helpers/lun mcp --world …) is asked
for its tabs as Claude Code would, and opens that world's Lun itself,
hidden, as the tests open one. The question is answered through the bench.
Then, with that Lun running and the setting turned off, nothing is opened
again: the call says Lun isn't open for agents. Everything is removed
afterwards.
"""

import json
import os
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("agent-launch")
HELPER = str(Path(sv.APP) / "Contents" / "Helpers" / "lun")
t = sv.T()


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


def answers(p, count, patience=90):
    out = []
    end = time.time() + patience
    while len(out) < count and time.time() < end:
        line = p.stdout.readline()
        if not line:
            break
        message = json.loads(line)
        if message.get("id"):
            result = message["result"]
            out.append((json.loads(result["content"][0]["text"]), bool(result.get("isError"))))
    return out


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


def main():
    try:
        sv.setup(agents=True)
        t.ok("nothing running in the world", not sv.pids() and not os.path.exists(sv.SOCK))
        p = mcp(("list_tabs", {}))
        t.ok("the helper opened Lun", until(lambda: os.path.exists(sv.SOCK)), sv.pids())
        sv.started.update(sv.holding())
        t.ok("and it asks", until(lambda: sv.cmd({"do": "agents"}).get("state") == "asking"))
        sv.cmd({"do": "agents", "action": "allow"})
        got = answers(p, 1)
        listed, err = got[0] if got else ({}, True)
        t.ok("allowed: the call is answered", not err and "tabs" in listed, got)
        p.stdin.close()
        p.wait(10)

        # Running, with the setting off: left alone, and said so at once.
        sv.cmd({"do": "agents", "action": "off"})
        before = set(sv.pids())
        began = time.time()
        p = mcp(("list_tabs", {}))
        got = answers(p, 1, patience=20)
        said, err = got[0] if got else ({}, True)
        t.ok("running with it off: not opened again", set(sv.pids()) == before, (before, sv.pids()))
        t.ok("and the agent is told at once", err and said.get("error", {}).get("code") == "not_listening"
             and time.time() - began < 10, said)
        p.stdin.close()
        p.wait(10)
    finally:
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
