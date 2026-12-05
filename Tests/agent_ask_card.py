#!/usr/bin/env python3
"""Ask before submitting, from the site card, in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/agent_ask_card.py
[PICTURES]`. A world of its own with coding agents on. No window is shown;
the card is drawn off screen, and with PICTURES it is pictured in light and
dark from its own drawing, never the screen.

Checked: the card of a site has the switch while coding agents may use
Lun, off as every site is until you choose it; on from the agent's line
(the same choice), the card says so; and without coding agents the card
has no such line. The card's drawing is compared by size: the line adds
one row.
"""

import struct
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("agent-ask-card")
import agent_control as ac  # noqa: E402  (its page server; its world name is put back below)

sv.use("agent-ask-card")
ac.AGENT_SOCK = f"{sv.SUPPORT}/Agent/agent.sock"
PICTURES = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else None
SCRATCH = Path(tempfile.mkdtemp(prefix="agent-ask-card-"))
t = sv.T()


def card(name):
    """The card drawn, and its height in pixels."""
    path = SCRATCH / f"{name}.png"
    out = sv.cmd({"do": "site", "path": str(path)})
    if "error" in out:
        return out
    with open(path, "rb") as f:
        head = f.read(24)
    return struct.unpack(">I", head[20:24])[0]


def picture(name):
    if PICTURES is None:
        return
    PICTURES.mkdir(parents=True, exist_ok=True)
    for look in ("light", "dark"):
        sv.cmd({"do": "ui", "look": look})
        time.sleep(0.8)
        sv.cmd({"do": "site", "path": str(PICTURES / f"{name}-{look}.png")})
    sv.cmd({"do": "ui", "look": "light"})


def main():
    try:
        sv.setup(agents=False)
        sv.launch()
        sv.sp("open", url=f"{ac.BASE}/form")
        time.sleep(1.5)
        without = card("without")
        t.ok("drawn", isinstance(without, int), without)
        sv.quit()
        time.sleep(0.5)

        sv.setup(agents=True)
        sv.launch()
        sv.sp("open", url=f"{ac.BASE}/form")
        time.sleep(1.5)
        off = card("off")
        t.ok("with coding agents, the card has one line more", isinstance(off, int) and off > without, [without, off])
        t.ok("off for the site, as every site is", ac.agents().get("ask", {}).get("sites") == [], ac.agents().get("ask"))
        picture("agent-ask-card-off")
        ac.agents("asksite", site="127.0.0.1", on=True)
        on = card("on")
        t.ok("on from the line: the card has it the same size", on == off, [off, on])
        picture("agent-ask-card-on")
    finally:
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
