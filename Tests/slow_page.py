#!/usr/bin/env python3
"""Help › Report a Slow Page… (SlowPage.swift), in a hidden probe.

Build first (`./build.sh debug`), then `python3 Tests/slow_page.py`. It uses
the split suite's harness in a world of its own (slow-page): started hidden,
no window shown (and ended there if one ever is), everything removed
afterwards. LUN_PICTURES=<folder> keeps the sheet, light and dark.

The page keeps a processor busy, and is served here as news.example, through
a proxy set for the world: nothing reaches the network, and a plain page that
went around the tab's proxy would find no such site. A hidden app draws no
page, so how often this one is drawn is not looked at, only that the report
says it wasn't counted.
"""
import glob
import json
import os
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("slow-page")
t = sv.T()
asked = []  # (method, path, cookie), as they came
SITE = "http://news.example"

BUSY = b"""<!doctype html><meta charset=utf-8><title>Ingrid's inbox</title><p id=p>slow</p><script>
document.cookie = 'who=ingrid; path=/';
var c = new MessageChannel();
function work() { var end = performance.now() + 40, x = 0; while (performance.now() < end) x += Math.sqrt(x + 1);
  for (var i = 0; i < 20; i++) { p.style.width = (100 + i) + 'px'; p.offsetHeight; } }
c.port1.onmessage = function () { work(); c.port2.postMessage(0); }; c.port2.postMessage(0);
</script>"""
FORM = b"<!doctype html><form method=post action=/sent><input name=a></form>"


class Site(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_CONNECT(self):
        # The tunnel is to this same handler: what comes next on the line is
        # the browser's own request.
        self.send_response(200); self.end_headers(); self.wfile.flush()

    def page(self, body):
        self.send_response(200); self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)

    def do_GET(self):
        path = self.path.split("://")[-1]
        path = "/" + path.partition("/")[2].split("?")[0]
        if path != "/favicon.ico": asked.append(("GET", path, self.headers.get("Cookie")))
        self.page(FORM if path == "/form" else BUSY)

    def do_POST(self):
        self.rfile.read(int(self.headers.get("Content-Length") or 0))
        asked.append(("POST", "/sent", None))
        self.page(BUSY)

    def log_message(self, *a): pass


site = ThreadingHTTPServer(("127.0.0.1", 0), Site)
threading.Thread(target=site.serve_forever, daemon=True).start()


tell = sv.cmd


def watched(request):
    """A window of the app's on a screen is named in every answer after it (Bench.watchScreens): the app ends there, and so does this."""
    answer = tell(request)
    if "onScreen" in answer:
        for pid in sv.pids(): subprocess.run(["kill", "-9", pid])
        sys.exit(f"A window came onto the screen: {answer['onScreen']}")
    return answer


sv.cmd = watched


def slow(): sv.cmd({"do": "mail", "action": "slow"}); time.sleep(0.8)
def sheet(**f): return sv.cmd({"do": "sheet", **f})
def seen(): return sv.cmd({"do": "mail"})["seen"]
def loaded(id):
    """Waited for, however busy the Mac is."""
    for _ in range(80):
        time.sleep(0.5)
        tab = next(tab for tab in sv.cmd({"do": "tabs"})["tabs"] if tab["id"] == id)
        if tab["process"] and not tab["loading"]: break
    time.sleep(1)
def open_page(path):
    id = sv.sp("bench", url=SITE + path)["resultID"]; sv.cmd({"do": "select", "id": id}); loaded(id); return id


def report():
    """Start pressed, and the sheet waited for: the ten seconds, and the plain page after them."""
    sheet(answer="confirm")
    for _ in range(100):
        time.sleep(0.5)
        card = sheet()
        if card["up"]: return card
    return {"up": False, "reading": ""}


try:
    sv.setup()
    value = {"mode": "http", "host": "127.0.0.1", "port": str(site.server_port), "username": ""}
    subprocess.run(["defaults", "write", sv.SUITE, "network.proxy", "-data", json.dumps(value).encode().hex()], check=True)
    sv.launch()
    slow(); card = sheet()
    t.ok("in an empty tab it says why not", card["up"] and "no website" in card["detail"] and card["cancel"] == "", card)
    sheet(answer="confirm"); time.sleep(0.6)

    files = set(glob.glob("/tmp/*.sample.txt"))
    open_page("/ingrid/inbox?token=hemmelig")
    slow(); card = sheet()
    t.ok("it asks first, and says what it will do", card["confirm"] == "Start" and "once more" in card["detail"] and len(asked) == 1, (card, asked))
    if os.environ.get("LUN_PICTURES"):
        for dark in (False, True): sheet(path=f"{os.environ['LUN_PICTURES']}/asks-{'dark' if dark else 'light'}.png", dark=dark)
    sheet(answer="cancel"); time.sleep(1)
    t.ok("Cancel measures nothing", sheet() == {"up": False} and len(asked) == 1, asked)
    slow(); card = report(); text = card["reading"]
    print(text)
    t.ok("the report comes up", card.get("title") == "Slow Page Report", card)
    if os.environ.get("LUN_PICTURES"):
        for dark in (False, True): sheet(path=f"{os.environ['LUN_PICTURES']}/report-{'dark' if dark else 'light'}.png", dark=dark)
    facts = dict(line.split(": ", 1) for line in text.splitlines() if ": " in line)
    t.ok("it names the site", facts.get("Site") == "news.example", facts)
    t.ok("the page is as busy as it is", float(facts["The page"].split("%")[0]) > 40, facts["The page"])
    t.ok("its code is where the time went", "JavaScript" in text and "The page's main thread: busy" in text, text)
    t.ok("Lun's own process is there too", "Lun's main thread: busy" in text, text)
    t.ok("nobody saw it, so its frames weren't counted", "out of sight" in facts["Frames"], facts["Frames"])
    t.ok("a plain page is timed beside it", facts["A plain page"].startswith("first answer 0.") and facts["This tab"].startswith("first answer 0."), text)
    t.ok("and is as busy", float(facts["The plain page once loaded"].split("%")[0]) > 40, facts["The plain page once loaded"])
    t.ok("asked for once, signed out", asked[1:] == [("GET", "/ingrid/inbox", None)], asked)
    words = (text + card["title"] + card["detail"]).lower()
    t.ok("with nothing of the page or a person in it", not any(w in words for w in ("ingrid", "inbox", "hemmelig", "/users", "://")), text)
    t.ok("nothing sent, and nothing left on the disk", seen() == [] and set(glob.glob("/tmp/*.sample.txt")) <= files, seen())
    sheet(answer="cancel"); time.sleep(0.6)

    # The answer to a form is not asked for again.
    form = open_page("/form")
    sv.cmd({"do": "eval", "id": form, "js": "document.forms[0].submit(); 1"}); loaded(form)
    t.ok("a form was sent", asked[-1][0] == "POST", asked)
    del asked[:]
    slow(); card = sheet()
    t.ok("its answer: nothing is said of opening it again", "once more" not in card["detail"] and card["confirm"] == "Start", card)
    text = report()["reading"]
    t.ok("and it isn't", "the answer to a form" in text and asked == [], (text, asked))
    sheet(answer="cancel"); time.sleep(0.6)

    # Closed in the middle of it: no sheet, and it can be asked for again.
    gone = open_page("/ingrid/inbox"); del asked[:]
    slow(); sheet(answer="confirm"); time.sleep(3)
    sv.cmd({"do": "close", "id": gone}); time.sleep(1.5)
    slow(); t.ok("the tab closed, it can be asked for again at once", sheet()["up"], sheet())
    sheet(answer="cancel"); time.sleep(14)
    t.ok("and no report comes up for the one that went", sheet() == {"up": False} and asked == [], (sheet(), asked))
finally:
    sv.finish()

t.done()
sys.exit(1 if t.failed else 0)
