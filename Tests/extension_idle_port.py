#!/usr/bin/env python3
"""A page's port to an extension's worker, once WebKit has let the idle
worker go: the page hears onDisconnect, and tabs nobody looks at don't start
the worker again and again, in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/extension_idle_port.py`.
A world of its own with split_view.py's harness, started hidden; everything
is removed afterwards. Takes about four minutes: WebKit lets an idle worker
go after half a minute.

A content script keeps a port to its worker and connects again when it
closes, as React Developer Tools' and most wallets' do. The worker tells this
script's server when it starts, which doesn't keep it awake. Checked:

- three tabs behind the window, the worker gone: they stay quiet, and it
  isn't started for them;
- one of them says something on its port: before, WebKit took the message,
  woke nothing and answered nothing. Now the port says it is closed, the page
  connects again, and what it says there is answered;
- the other tabs hear of the new worker and connect to it;
- a page on screen hears at once that its worker went, and connects again.
"""
import json
import shutil
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("ext-idle-port")
NAME = "IdlePort"
IDLE = 48
starts = []


class Pages(sv.H):
    def do_GET(self):
        if self.path != "/started": return super().do_GET()
        starts.append(time.time())
        self.send_response(204)
        self.end_headers()


sv.srv.RequestHandlerClass = Pages
FILES = {
    "manifest.json": json.dumps({
        "manifest_version": 3, "name": NAME, "version": "1.0", "description": "Keeps a port.",
        "background": {"service_worker": "bg.js"}, "host_permissions": ["http://127.0.0.1/*"],
        "content_scripts": [{"matches": ["http://127.0.0.1/*"], "js": ["content.js"]}],
    }),
    "bg.js": f"""
fetch('{sv.BASE}/started', {{ mode: 'no-cors', credentials: 'omit' }}).catch(() => {{}});
chrome.runtime.onConnect.addListener((port) => port.onMessage.addListener((m) => port.postMessage('echo ' + m)));
""",
    "content.js": """
const said = [];
const note = (what) => { said.push(what); document.documentElement.dataset.said = JSON.stringify(said); };
let port;
const connect = () => {
  port = chrome.runtime.connect({ name: 'kept' });
  port.onMessage.addListener(note);
  port.onDisconnect.addListener(() => { note('gone'); connect(); });
};
connect();
document.addEventListener('say', () => { try { port.postMessage('hello'); note('said'); } catch (e) { note('closed'); } });
""",
}


def heard(tab): return json.loads(sv.ev(tab, "document.documentElement.dataset.said || '[]'"))


def say(tab, within=8):
    before = len(heard(tab))
    sv.ev(tab, "document.dispatchEvent(new Event('say')); 1")
    end = time.time() + within
    while time.time() < end and "echo hello" not in heard(tab)[before:]: time.sleep(0.2)
    return heard(tab)[before:]


def main():
    t = sv.T()
    work = Path(tempfile.mkdtemp(prefix="lun-idle-port-"))
    for name, body in FILES.items(): (work / name).write_text(body)
    try:
        sv.setup()
        sv.launch()
        sv.cmd({"do": "ext-folder", "path": str(work), "yes": True})
        for _ in range(80):
            if any(x["name"] == NAME and x["loaded"] for x in sv.cmd({"do": "extensions"})["extensions"]): break
            time.sleep(0.25)
        tabs = []
        for name in ("one", "two", "three"):
            tabs.append(sv.cmd({"do": "open", "url": f"{sv.BASE}/{name}"})["id"])
            sv.cmd({"do": "wait", "id": tabs[-1], "seconds": 10})
        t.ok("the worker answers a page", "echo hello" in say(tabs[0]), heard(tabs[0]))
        begun, before = len(starts), [heard(x) for x in tabs]
        time.sleep(IDLE * 2)
        t.ok("a minute and a half with nobody looking: the worker isn't started for the open tabs", len(starts) == begun, len(starts) - begun)
        t.ok("and they are left as they were", [heard(x) for x in tabs] == before, [heard(x) for x in tabs])
        got = say(tabs[1])
        t.ok("a page with something to say hears that its port is closed", got[:2] == ["gone", "closed"], got)
        got = say(tabs[1])
        t.ok("and is answered on its new one", "echo hello" in got, got)
        t.ok("by a worker started once for it", len(starts) == begun + 1, len(starts) - begun)
        time.sleep(1)
        got = say(tabs[0])
        t.ok("another tab heard of that worker, and is answered by it",
             heard(tabs[0]).count("gone") == before[0].count("gone") + 1 and "echo hello" in got, heard(tabs[0]))

        picture = work / "staged"
        picture.mkdir()
        front = tabs[2]
        sv.sp("select", id=front)
        time.sleep(1)
        sv.cmd({"do": "layershot", "path": str(picture / "a.png"), "stage": True, "frames": 1})
        time.sleep(1)
        if sv.ev(front, "document.visibilityState") != "visible":
            print("       the staged page isn't drawn here: what a page on screen hears is not checked")
            return t
        begun, gone, behind = len(starts), heard(front).count("gone"), heard(tabs[0]).count("gone")
        time.sleep(IDLE)
        t.ok("a page on screen hears that its worker went, and connects again",
             heard(front).count("gone") > gone and len(starts) > begun, [heard(front), len(starts) - begun])
        t.ok("and is answered at the first word", "echo hello" in say(front), heard(front))
        t.ok("where the ones behind it are told no more than once a worker",
             heard(tabs[0]).count("gone") - behind <= len(starts) - begun, heard(tabs[0]))
    finally:
        sv.finish()
        shutil.rmtree(work, ignore_errors=True)
    return t


if __name__ == "__main__":
    result = main()
    result.done()
    sys.exit(1 if result.failed else 0)
