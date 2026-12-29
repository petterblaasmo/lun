#!/usr/bin/env python3
"""A page that copies a moment after the click reaches the clipboard (#1784,
upstream Search #2824), in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/late_copy.py`.

ChatGPT's copy button in a link's bubble hands the click to a worker, and
the page calls navigator.clipboard.writeText when the worker answers. A
WebKit before 624.4 (macOS 26.6) turns that down; Lun then writes the text
itself, by the rules in LateCopy.swift.

A newer Mac's WebKit takes such a copy, so Lun is started with
SEARCH_OLD_CLIPBOARD, which has writeText turned down as the older one does
(LateCopy.asOld): first "alone", without Lun's help, where the button must
fail, then with it. Nothing here writes to the clipboard you copy with: what
WebKit would have written is kept in the page, and what Lun writes goes to a
board of its own. No live site.
"""
import json
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("late-copy")
BOARD = "com.lunbrowser.lun.late-copy-test"

# `name`: which page this is, in the text it copies.
PAGE = """<!doctype html><title>late copy</title>
<style>body{margin:0} button,iframe{display:block;margin:8px;width:260px;height:30px} iframe{height:120px;border:0}</style>
<script>
const name = new URLSearchParams(location.search).get('name') || 'page';
const said = {};
function copy(what) {
  return navigator.clipboard.writeText(name + ' ' + what).then(() => said[what] = 'copied', (e) => said[what] = 'refused ' + e.name);
}
// A worker that answers a moment later, as ChatGPT's does.
const worker = new Worker(URL.createObjectURL(new Blob(['onmessage = (e) => setTimeout(() => postMessage(e.data.what), e.data.wait)'])));
worker.onmessage = (e) => copy(e.data);
const later = (what, wait) => worker.postMessage({ what, wait });
// The frame copies late too, and tells the page how it went.
addEventListener('message', (e) => {
  if (e.data === 'copy') { later('told', 300); const t = setInterval(() => { if (said.told) { clearInterval(t); parent.postMessage({ told: said.told }, '*') } }, 50) }
  else if (e.data.told) said.told = e.data.told;
});
</script>
<button id=now onclick="copy('now')">Copy at once</button>
<button id=bubble onclick="later('bubble', 30)">Copy a moment later</button>
<button id=late onclick="later('late', 6000)">Copy six seconds later</button>
<button id=away onclick="later('away', 1500)">Copy once another tab is in front</button>
<button id=tell onclick="document.querySelector('iframe').contentWindow.postMessage('copy', '*')">Have the frame copy</button>
"""


class Site(BaseHTTPRequestHandler):
    def do_GET(self):
        body = PAGE
        if self.path.startswith("/top"):
            port = self.server.server_port
            body += f"<iframe src='http://localhost:{port}/frame?name=frame'></iframe>"
        body = body.encode()
        self.send_response(200); self.send_header("Content-Type", "text/html"); self.send_header("Content-Length", str(len(body)))
        self.end_headers(); self.wfile.write(body)

    def log_message(self, *a): pass


def board(name=None):
    """A pasteboard's change count and, for the test one only, its text."""
    pick = f'$.NSPasteboard.pasteboardWithName("{name}")' if name else "$.NSPasteboard.generalPasteboard"
    text = "ObjC.unwrap(b.stringForType($.NSPasteboardTypeString)) || ''" if name else "''"
    js = f'ObjC.import("AppKit"); var b = {pick}; JSON.stringify({{count: b.changeCount, text: {text}}})'
    return json.loads(subprocess.run(["osascript", "-l", "JavaScript", "-e", js], capture_output=True, text=True).stdout or "{}")


def clear():
    subprocess.run(["osascript", "-l", "JavaScript", "-e",
                    f'ObjC.import("AppKit"); $.NSPasteboard.pasteboardWithName("{BOARD}").clearContents; 1'], capture_output=True)


def launch(told):
    """Lun with SEARCH_OLD_CLIPBOARD, handed over by `open`."""
    real = subprocess.run

    def run(args, *a, **k):
        if args[:1] == ["open"]: args = args[:-1] + ["--env", f"SEARCH_OLD_CLIPBOARD={told}", args[-1]]
        return real(args, *a, **k)
    subprocess.run = run
    try: sv.launch()
    finally: subprocess.run = real


def said(tab, what, within=4):
    until = time.time() + within
    while True:
        answer = sv.ev(tab, f"said[{json.dumps(what)}] || ''") or ""
        if answer or time.time() > until: return answer
        time.sleep(0.1)


def tap(tab, selector): sv.cmd({"do": "tap", "id": tab, "selector": selector})


def old(t, tab):
    """Without it a late copy would land on the clipboard you copy with."""
    ready = "Turned down as by" in (sv.ev(tab, "navigator.clipboard.writeText.toString()") or "") \
        or sv.ev(tab, "Object.getOwnPropertyDescriptor(Clipboard.prototype, 'writeText').value.toString().includes('CustomEvent')") is True
    t.ok("this Lun can stand in for an older WebKit", ready)
    return ready


def main():
    t = sv.T()
    site = ThreadingHTTPServer(("127.0.0.1", 0), Site)
    threading.Thread(target=site.serve_forever, daemon=True).start()
    base = f"http://127.0.0.1:{site.server_port}"
    general = board()["count"]
    clear()
    try:
        sv.setup()
        print("an older WebKit alone")
        launch("alone")
        tab = sv.sp("open", url=f"{base}/top")["resultID"]; time.sleep(1.5)
        if not old(t, tab): return t
        tap(tab, "#now")
        t.ok("a copy at once goes through", said(tab, "now") == "copied", said(tab, "now"))
        tap(tab, "#bubble")
        t.ok("a copy a moment later is refused: the issue", said(tab, "bubble") == "refused NotAllowedError", said(tab, "bubble"))
        sv.quit()

        print("with Lun's help")
        launch("1")
        tab = sv.sp("open", url=f"{base}/top")["resultID"]; time.sleep(1.5)
        if not old(t, tab): return t
        # No click in the page yet. (An eval counts as one for WebKit, never
        # for Lun, so it is asked from a timer that outlives it.)
        sv.ev(tab, "later('unasked', 700); 1")
        t.ok("a copy with no click or key is refused", said(tab, "unasked").startswith("refused"), said(tab, "unasked"))
        t.ok("  and writes nothing", board(BOARD).get("text") == "", board(BOARD))

        tap(tab, "#now")
        t.ok("a copy at once is WebKit's own", said(tab, "now") == "copied" and sv.ev(tab, "window.__copiedByWebKit") == "page now")
        t.ok("  and Lun writes nothing", board(BOARD).get("text") == "", board(BOARD))

        tap(tab, "#bubble")
        t.ok("a copy a moment after the click goes through", said(tab, "bubble") == "copied", said(tab, "bubble"))
        t.ok("  and is on the clipboard", board(BOARD).get("text") == "page bubble", board(BOARD))
        clear()

        # The page was clicked, its frame from another site was not.
        tap(tab, "#tell")
        t.ok("a frame of another site can't use the page's click", said(tab, "told").startswith("refused"), said(tab, "told"))
        t.ok("  and writes nothing", board(BOARD).get("text") == "", board(BOARD))

        tap(tab, "#late")
        t.ok("six seconds after the click is too late", said(tab, "late", 9).startswith("refused"), said(tab, "late"))
        t.ok("  and writes nothing", board(BOARD).get("text") == "", board(BOARD))

        tap(tab, "#away")
        sv.page("other")
        t.ok("a tab no longer in front is refused", said(tab, "away").startswith("refused"), said(tab, "away"))
        t.ok("  and writes nothing", board(BOARD).get("text") == "", board(BOARD))
    finally:
        sv.finish()
        site.shutdown()
        t.ok("the clipboard you copy with was never touched", board()["count"] == general)
        clear()
    return t


if __name__ == "__main__":
    t = main()
    t.done()
    sys.exit(1 if t.failed else 0)
