#!/usr/bin/env python3
"""Handoff on for a new install, after the welcome, Sync with iCloud on only
if you turn it on there, and both left alone for an install from before
(SyncDefault.swift), in hidden probes.

Build first (`./build.sh debug`), then `python3 Tests/sync_default.py`.
It uses split_view.py's harness: started hidden in a world of its own,
driven through ./bench's socket, everything removed afterwards.

CloudKit is never reached: a test run can't (ICloudSync.available is false
in every SEARCH_PROBE run), so "on" here is the choice kept, waiting, with
nothing running. That a later build which can sync doesn't take such a
choice up by itself is SyncDefaultTests; what syncs once it runs is
ICloudSyncTests and icloud_two_macs.py.
"""
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("sync-default")

t = sv.T()
def state(**extra): return sv.cmd({"do": "icloud", **extra})
def nothing_runs(s): return (s["on"], s["stored"], s["scheduled"], s["engine"], s["file"]) == (False, False, False, False, False)
WAITS = ("Needs a build of Lun signed for iCloud", "Off in a test run")
try:
    # A new install: no line at all but the bench's.
    sv.setup()
    subprocess.run(["defaults", "delete", sv.SUITE, "welcomed"], capture_output=True)
    sv.launch()
    s = state()
    t.ok("a fresh world is a new install", s["new"] is True, s)
    t.ok("the welcome is up, Handoff on and sync off to choose", s["welcoming"] and s["starts"] == {"sync": False, "handoff": True}, s)
    t.ok("nothing syncs while the welcome is up", nothing_runs(s), s)
    t.ok("nothing handed off while the welcome is up", (s["handoff"], s["handoffStored"], s["offered"]) == (False, False, False), s)

    # Quit during the welcome: nothing has happened, and it comes back.
    sv.quit(); sv.launch()
    s = state()
    t.ok("quit during the welcome: still new, the welcome again", s["new"] and s["welcoming"], s)
    t.ok("quit during the welcome: nothing synced", nothing_runs(s), s)
    t.ok("quit during the welcome: Handoff still off", (s["handoff"], s["handoffStored"]) == (False, False), s)

    # The welcome left as it started.
    s = state(leave=True)
    t.ok("past the welcome, sync is still off", nothing_runs(s) and not s["welcoming"], s)
    t.ok("and Handoff on", s["handoff"] is True, s)
    sv.quit(); sv.launch()
    s = state()
    t.ok("next launch: no welcome, the same", (s["welcoming"], s["on"], s["handoff"], s["new"]) == (False, False, True, True), s)

    # Sync turned on in the welcome.
    sv.setup()
    subprocess.run(["defaults", "delete", sv.SUITE, "welcomed"], capture_output=True)
    sv.launch()
    s = state(leave=True, sync=True)
    t.ok("turned on in the welcome, sync is on", (s["on"], s["stored"], s["welcoming"]) == (True, True, False), s)
    t.ok("and Handoff", s["handoff"] is True, s)
    t.ok("without iCloud it waits: no engine, no timer", (s["scheduled"], s["engine"]) == (False, False), s)
    t.ok("Settings says why", s["summary"] in WAITS, s["summary"])
    sv.quit(); sv.launch()
    s = state()
    t.ok("next launch: no welcome, both still on, still new", (s["welcoming"], s["on"], s["handoff"], s["new"]) == (False, True, True, True), s)

    # A new install that turns both off in the welcome.
    sv.setup()
    subprocess.run(["defaults", "delete", sv.SUITE, "welcomed"], capture_output=True)
    sv.launch()
    s = state(leave=True, sync=False, handoff=False)
    t.ok("both turned off in the welcome stay off", nothing_runs(s) and s["handoff"] is False and not s["welcoming"], s)

    # An install from before, sync off: nothing changes on its own.
    sv.setup(**{"passkeys.for": True})
    sv.launch()
    s = state()
    t.ok("a world from before is existing", s["new"] is False and not s["welcoming"], s)
    t.ok("its sync stays off", nothing_runs(s), s)
    t.ok("its Handoff stays off", (s["handoff"], s["handoffStored"]) == (False, False), s)
    shot = f"{sv.SUPPORT}/card-probe.png"
    t.ok("the What's new notice drawn off screen", "saved" in sv.cmd({"do": "news", "path": shot}), shot)
    sv.quit(); sv.launch()
    s = state()
    t.ok("next launch: still off", nothing_runs(s) and s["handoff"] is False, s)

    # New once, and past the welcome while its switch started off (29 Nov
    # 2026 until sync was offered): the update turns nothing on.
    sv.setup(**{"passkeys.for": True})
    subprocess.run(["defaults", "write", sv.SUITE, "icloud.default", "-string", "new"])
    sv.launch()
    s = state()
    t.ok("new once and past the welcome: still off", s["new"] and not s["welcoming"] and nothing_runs(s), s)
    t.ok("and the welcome opened again starts with it off", s["starts"]["sync"] is False, s)

    # An install from before, sync turned on in it: stays on.
    sv.setup(**{"passkeys.for": True, "icloud.sync": True, "icloud.sync.asked": True, "handoff": True})
    sv.launch()
    s = state()
    t.ok("existing with sync on stays on", (s["new"], s["on"], s["stored"], s["handoff"]) == (False, True, True, True), s)
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
