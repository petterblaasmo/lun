#!/usr/bin/env python3
"""How the last launches went (LaunchNotice.swift), in a hidden probe.

Build first (`./build.sh debug`), then `python3 Tests/launch_notice.py`. It
uses the split suite's harness in a world of its own (launch-notice): started
hidden, no window shown, everything removed afterwards.

The crash is one written here, in a temporary folder the probe is given
(SEARCH_REPORTS); this Mac's own reports are never looked at. With that
folder a test run also keeps the mark each launch leaves (launch.json),
which it otherwise doesn't.
"""
import json
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("launch-notice")
t = sv.T()
REPORTS = Path(tempfile.mkdtemp(prefix="lun-reports-"))
REFERENCE = 978307200  # Swift's dates count from 2001.


def launch():
    subprocess.run(["rm", "-f", sv.SOCK])
    before = sv.running()
    subprocess.run(["open", "-n", "-g", "-j", "--env", f"SEARCH_PROBE={sv.W}", "--env", f"SEARCH_REPORTS={REPORTS}", sv.APP])
    for _ in range(150):
        if Path(sv.SOCK).exists(): break
        time.sleep(0.1)
    time.sleep(4)
    sv.started.update((sv.running() - before) & sv.holding())


def crash(ago, reason="Fatal error: Index out of range on https://bank.example/ingrid"):
    """A crash of a dev build's, `ago` seconds back, of a person who isn't one."""
    at = time.localtime(time.time() - ago)
    stamp = time.strftime("%Y-%m-%d %H:%M:%S", at)
    zone = time.strftime("%z", at)
    head = {"app_name": "Lun", "timestamp": f"{stamp}.00 {zone}", "app_version": "0.6.14", "build_version": "312", "platform": 1,
            "bundleID": "com.lunbrowser.lun.dev", "bug_type": "309", "os_version": "macOS 26.6.1 (25G76)"}
    body = {"captureTime": f"{stamp}.1234 {zone}", "procLaunch": time.strftime("%Y-%m-%d %H:%M:%S.0000 %z", time.localtime(time.time() - ago - 9000)), "procPath": "/Users/isolbakken/Lun.app/Contents/MacOS/Lun",
            "crashReporterKey": "99999999-8888-7777-6666-555555555555", "exception": {"type": "EXC_BREAKPOINT", "signal": "SIGTRAP"},
            "asi": {"libswiftCore.dylib": [reason]}, "faultingThread": 0,
            "threads": [{"triggered": True, "queue": "com.apple.main-thread",
                         "frames": [{"imageOffset": 148640 + n * 4096, "imageIndex": 0} for n in range(3)]
                         + [{"imageOffset": 9, "symbol": "-[NSApplication run]", "symbolLocation": 368, "imageIndex": 1}]}],
            "usedImages": [{"name": "Lun", "arch": "arm64", "base": 4370399232, "uuid": "0f0f0f0f-1111-2222-3333-444455556666"},
                           {"name": "AppKit", "base": 6442450944, "uuid": "dddddddd-1111-2222-3333-444455556666"}]}
    name = time.strftime("Lun-%Y-%m-%d-%H%M%S.ips", at)
    (REPORTS / name).write_text(json.dumps(head) + "\n" + json.dumps(body, indent=1))


def mark(**f): Path(sv.SUPPORT).mkdir(parents=True, exist_ok=True); Path(sv.SUPPORT, "launch.json").write_text(json.dumps(f))
def written(): return json.loads(Path(sv.SUPPORT, "launch.json").read_text())
def ago(seconds): return time.time() - seconds - REFERENCE
def now(action=None): return sv.cmd({"do": "launch", **({"action": action} if action else {})})
def sheet(**f): return sv.cmd({"do": "sheet", **f})
def seen(): return sv.cmd({"do": "mail"})["seen"]


try:
    # One launch that died, with a report of it: a line, once.
    sv.setup(); crash(600); mark(began=ago(3600), unfinished=1); launch()
    st = now()
    t.ok("one that died doesn't make the next careful", st["careful"] is False, st)
    t.ok("a launch with no window counts as one that got there", written()["unfinished"] == 0, written())
    t.ok("the crash is offered on a quiet line", st["line"] == "Lun closed unexpectedly last time.", st)
    t.ok("and nothing else happens by itself", sheet() == {"up": False} and seen() == [], (sheet(), seen()))
    now("act"); time.sleep(0.8)
    card = sheet()
    text = card.get("reading", "")
    t.ok("its report is shown", card["up"] and card["title"] == "Crash Report" and "EXC_BREAKPOINT" in text
         and "0 Lun 0x" in text and "2 more" not in text and "-[NSApplication run] + 368" in text, card)
    t.ok("with nothing of a page or a person in it", not any(w in text.lower() for w in ("bank", "ingrid", "isolbakken", "/users", "://", "99999999")), text)
    sheet(answer="cancel"); time.sleep(0.8)
    t.ok("Escape closes it, and sends nothing", sheet() == {"up": False} and seen() == [], (sheet(), seen()))
    t.ok("only read, the line is still there", now()["line"] != "", now())
    now("act"); time.sleep(0.8)
    sheet(answer="confirm"); time.sleep(0.8)
    sent = seen()
    t.ok("Send by Email opens one draft with that text", len(sent) == 2 and sent[0].startswith("draft: mailto:")
         and sent[1].startswith("system: ") and "EXC_BREAKPOINT" in sent[0] and "bank" not in sent[0], sent)
    t.ok("and the line is gone", now()["line"] == "", now())
    sv.quit(); launch()
    t.ok("the same crash isn't offered again", now()["line"] == "", now())
    sv.quit(); crash(1); launch()
    t.ok("the next one is", now()["line"] != "", now())
    now("away")
    t.ok("put away, it is gone", now()["line"] == "", now())
    sv.quit(); launch()
    t.ok("and stays gone", now()["line"] == "", now())

    # Two that died, one after the other: nothing loaded, nothing lost.
    sv.quit(); shutil.rmtree(REPORTS); REPORTS.mkdir()
    group = "11111111-2222-3333-4444-555555555555"
    tabs = [{"url": f"{sv.BASE}/{n}", "title": n, **({"groupID": group} if n in "ab" else {})} for n in "abcde"]
    session = {"tabs": tabs, "active": 3, "groups": [{"id": group, "name": "Trip", "collapsed": False}], "splits": []}
    Path(sv.SUPPORT, "session.json").write_text(json.dumps(session))
    mark(began=ago(60), unfinished=2); launch()
    st = now(); row = sv.sp("state")["tabs"]
    t.ok("two make the next one careful, and it says so", st["careful"] and "asleep" in st["line"], st)
    t.ok("every tab is in the row", [x["url"] for x in row if not x["blank"]] == [x["url"] for x in tabs], row)
    front = [x for x in sv.cmd({"do": "tabs"})["tabs"] if x["active"]]
    t.ok("an empty one is in front", len(front) == 1 and front[0].get("url", "") in ("", "about:blank"), front)
    sv.sp("save"); kept = sv.session()
    t.ok("saved, the file has every tab and its group", [x["url"] for x in kept["tabs"]] == [x["url"] for x in tabs]
         and [x.get("groupID") for x in kept["tabs"]] == [x.get("groupID") for x in tabs] and len(kept["groups"]) == 1, kept)
    now("act"); time.sleep(1.5)
    front = [x for x in sv.cmd({"do": "tabs"})["tabs"] if x["active"]]
    t.ok("Bring Tabs Back goes to the one that was in front", front[0]["url"] == f"{sv.BASE}/d" and now()["line"] == "", front)
    sv.quit()
    kept = sv.session()
    t.ok("quit, the file is as it was found", [x["url"] for x in kept["tabs"]] == [x["url"] for x in tabs] and kept["active"] == 3, kept)
    launch()
    t.ok("and the next launch is as any other", now()["careful"] is False and now()["line"] == "", now())
finally:
    sv.finish()
    shutil.rmtree(REPORTS, ignore_errors=True)

t.done()
sys.exit(1 if t.failed else 0)
