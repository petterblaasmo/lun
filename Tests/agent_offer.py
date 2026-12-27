#!/usr/bin/env python3
"""The question after Developer Tools are first downloaded, in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/agent_offer.py`.
It uses the split suite's harness: started hidden in a world of its own, no
window shown or brought forward, everything removed afterwards.

Lun is given a home of its own with stand-ins for `claude` and `codex`, and
a PATH with nothing else on it: the real ones are never found or run, and
the real agents' settings never read or written. Asked whether coding agents
may use Lun: answered no; yes; yes with one that fails; with agents turned
off before; and with no agent here. LUN_PICTURES keeps a picture of each
card, light and dark.
"""
import os
import shutil
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("agent-offer")
t = sv.T()
PICTURES = os.environ.get("LUN_PICTURES")
home = tempfile.mkdtemp(prefix="agent-offer-")

CLAUDE = """#!/bin/sh
echo "claude $*" >> "$HOME/ran"
case "$*" in
  "plugin list --json"|"plugin marketplace list --json") echo '[]';;
  "mcp get lun") exit 1;;
esac
"""
CODEX = """#!/bin/sh
echo "codex $*" >> "$HOME/ran"
"""
FAILS = """#!/bin/sh
echo "codex $*" >> "$HOME/ran"
echo "Error: config.toml is read-only" >&2
exit 1
"""


def agents(**commands):
    """The stand-ins this round has, and nothing run yet."""
    shutil.rmtree(home, ignore_errors=True)
    os.makedirs(f"{home}/bin")
    for name, script in commands.items():
        Path(f"{home}/bin/{name}").write_text(script)
        os.chmod(f"{home}/bin/{name}", 0o755)


def ran():
    log = Path(f"{home}/ran")
    return log.read_text().splitlines() if log.exists() else []


def card(**more):
    return sv.cmd({"do": "devtools", "action": "agents", **more})


def up(within=10):
    """The question that is up, or what there is instead once time is out."""
    until = time.time() + within
    while time.time() < until:
        st = card()
        if st["up"]: return st
        time.sleep(0.1)
    return st


def picture(name):
    if not PICTURES: return
    os.makedirs(PICTURES, exist_ok=True)
    for look in ("light", "dark"):
        sv.cmd({"do": "ui", "look": look}); time.sleep(0.6)
        card(path=f"{PICTURES}/{name}-{look}.png")
    sv.cmd({"do": "ui", "look": "light"})


def world(**prefs):
    sv.setup(**prefs); sv.launch()
    sv.cmd({"do": "resize", "width": 900, "height": 620, "steps": 1})
    sv.page("page")


try:
    world()
    agents(claude=CLAUDE, codex=CODEX)
    card(home=home)
    st = up()
    t.ok("asks whether agents may use Lun", st.get("title") == "Let coding agents use Lun?", st)
    t.ok("names the apps it adds Lun to", "adds itself to Claude Code and Codex on this Mac" in st.get("detail", ""), st)
    t.ok("nothing is added before the answer", not any(" add " in line for line in ran()), ran())
    t.ok("the rest of Lun goes on under it", bool(sv.cmd({"do": "probe"})["sheet"]))
    picture("ask")
    card(answer=False); time.sleep(1)
    st = card()
    t.ok("Not Now: off, and nothing added", not st["up"] and not st["on"] and not any(" add " in line for line in ran()), (st, ran()))
    card(home=home)
    t.ok("asked once: not again", not up(within=4)["up"])

    world()
    agents(claude=CLAUDE, codex=CODEX)
    card(home=home); up()
    card(answer=True); time.sleep(0.5)
    st = up()
    t.ok("Turn On: says where Lun is now", st.get("title") == "Lun is in Claude Code and Codex", st)
    added = [line for line in ran() if " add " in line]
    t.ok("the lines Settings shows, once each", len(added) == 2
         and added[0].startswith("claude mcp add --scope user lun -- ") and added[0].endswith("/Contents/Helpers/lun mcp")
         and added[1].startswith("codex mcp add lun -- "), added)
    picture("added")
    card(answer=True); time.sleep(0.5)
    t.ok("agents are on", card()["on"])

    world()
    agents(claude=CLAUDE, codex=FAILS)
    card(home=home); up()
    card(answer=True); time.sleep(0.5)
    st = up()
    t.ok("one fails: says which, why and where the line is", st.get("title") == "Lun couldn't add itself to Codex"
         and "Lun is in Claude Code." in st["detail"] and "Settings › Agents & Developer › Coding agents" in st["detail"]
         and st["detail"].endswith("Codex: Error: config.toml is read-only"), st)
    picture("failed")
    card(answer=True)

    world(**{"agents.turnedOff": True})
    agents(claude=CLAUDE, codex=CODEX)
    card(home=home)
    st = up(within=4)
    t.ok("turned off by you: never asked, nothing looked for", not st["up"] and not st["asked"] and not ran(), (st, ran()))

    world()
    agents()
    card(home=home)
    st = up()
    t.ok("no agent here: asks, and says nothing of adding", st["up"] and "adds itself" not in st["detail"], st)
    card(answer=True); time.sleep(1)
    st = card()
    t.ok("then it is only turned on", st["on"] and not st["up"], st)
finally:
    t.done(); sv.finish()
    shutil.rmtree(home, ignore_errors=True)
sys.exit(1 if t.failed else 0)
