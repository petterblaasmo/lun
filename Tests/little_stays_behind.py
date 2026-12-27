#!/usr/bin/env python3
"""A link from another app opens in a panel over that app, which stays the
one in front (StayBehind.swift), and the panel does what a small window
does: in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/little_stays_behind.py`. It
uses the split suite's harness in a world of its own (little-behind):
started hidden, no window shown, everything removed afterwards. Nothing
here touches the pasteboard.

A test run never touches the screen: what it would have asked of it is
written down instead (`did`), so what is checked is that Lun is not asked in
front. The front really staying with Mail, over its full screen too, and
typing in the panel are checked by hand on a release candidate.

The sign-in form is made up and served from this Mac.
"""
import sys
import time
from http.server import BaseHTTPRequestHandler
from pathlib import Path
from urllib.parse import urlparse

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402
import keyboard  # noqa: E402

sv.use("little-behind")
t = sv.T()


class Site(BaseHTTPRequestHandler):
    PAGES = {
        "/sign-in": "<form onsubmit=\"location.href='/hello?'+user.value+'-'+pass.value; return false\">"
                    "<input id=user><input id=pass type=password><button id=go>Sign in</button></form>"
                    "<button id=more onclick=\"window.open('/terms')\">Terms</button>"
                    "<button id=with onclick=\"window.open('/provider','_blank','width=420,height=360')\">Sign in with</button>",
    }

    def do_GET(self):
        path = urlparse(self.path).path
        body = f"<!doctype html><title>{path}</title>{self.PAGES.get(path, '<p>' + path)}".encode()
        self.send_response(200); self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)

    def log_message(self, *a): pass


sv.srv.RequestHandlerClass = Site


def little(what="state", **f): return sv.cmd({"do": "little", "what": what, **f})
def paths(): return [urlparse(u).path for u in little()["pages"]]
def link(path): sv.cmd({"do": "windows", "action": "link", "url": sv.BASE + path})
def js(text): return little("js", js=text).get("value")
def tap(selector): sv.cmd({"do": "tap", "selector": selector, "little": True})
def press(chars, *mods, code=None):
    sv.cmd({"do": "press", "code": keyboard.code(chars) if code is None else code, "chars": chars, "mods": list(mods), "little": True})
def until(check, seconds=8):
    for _ in range(int(seconds * 10)):
        if check(): return True
        time.sleep(0.1)
    return False


try:
    # The link that launches Lun: Lun is in front by itself.
    sv.setup(**{"links.little": True}); sv.launch(link=f"{sv.BASE}/cold")
    st = little()
    t.ok("a launch's link: a window of Lun's", st["behind"] == [False] and st["did"] == ["forward"], (st["behind"], st["did"]))
    sv.quit()

    # "links.little.tabs": a link to a page already open goes to it.
    sv.setup(**{"links.little": True, "links.little.tabs": True}); sv.launch()
    link("/sign-in")
    t.ok("a link while another app is in front", until(lambda: paths() == ["/sign-in"]), paths())
    st = little()
    t.ok("opens in a panel over it", st["behind"] == [True], st["behind"])
    t.ok("and Lun is not asked in front", st["did"] == ["raise"], st["did"])

    # Drawn off every screen. Its form is filled by script: no page in a
    # hidden window has the keyboard, on main's small windows either, so that
    # typing lands in the panel is checked by hand too.
    little("stage")
    js("user.value = 'anna'; pass.value = 'made'; 0")
    press("f", "cmd")
    t.ok("⌘F opens no find bar behind", not sv.sp("state")["finding"])

    # What its page opens goes over the same app.
    tap("#more")
    t.ok("a page it opens", until(lambda: paths() == ["/sign-in", "/terms"]), paths())
    st = little()
    t.ok("is over the same app", st["behind"] == [True, True] and st["did"] == ["raise", "raise"], (st["behind"], st["did"]))
    press("w", "cmd")
    t.ok("⌘W closes it, and only it", until(lambda: paths() == ["/sign-in"]), paths())

    tap("#go")
    t.ok("signed in, in the same panel", until(lambda: paths() == ["/hello"]), paths())
    t.ok("with what was filled in", little()["pages"][0].endswith("?anna-made"), little()["pages"])

    # The same page's link again: that one comes forward, no second.
    link("/hello?anna-made")
    t.ok("its own link again brings it forward", until(lambda: little()["fronted"].endswith("/hello?anna-made")), little()["fronted"])
    t.ok("and opens no other", len(paths()) == 1, paths())

    press("o", "cmd")
    t.ok("⌘O keeps it as a tab", until(lambda: paths() == [] and any("/hello" in x["url"] for x in sv.cmd({"do": "tabs"})["tabs"])), paths())
    t.ok("and nothing brought Lun forward before that", "forward" not in little()["did"], little()["did"])

    # Lifted out of the row, by hand in Lun: Lun's own.
    before = little()["did"]
    little("lift")
    st = little()
    t.ok("a tab lifted out of the row is a window of Lun's", st["behind"] == [False] and st["did"] == before, (st["behind"], st["did"]))
    little("close"); time.sleep(0.5)

    # The address field from any app, with its small window.
    sv.cmd({"do": "launcher", "action": "on", "on": True})
    sv.cmd({"do": "launcher", "action": "little", "on": True})
    sv.cmd({"do": "launcher", "action": "fire"})
    sv.cmd({"do": "launcher", "action": "type", "text": f"{sv.BASE}/typed"})
    sv.cmd({"do": "launcher", "action": "submit"})
    t.ok("an address typed in the field from another app", until(lambda: paths() == ["/typed"]), paths())
    st = little()
    t.ok("opens over that app too", st["behind"] == [True] and "forward" not in st["did"], (st["behind"], st["did"]))
    press("\x1b", code=53)
    t.ok("Escape closes it", until(lambda: paths() == []), paths())

    # Five at once: five windows.
    for n in range(5): link(f"/mail-{n}")
    t.ok("five links are five panels", until(lambda: little()["behind"] == [True] * 5), little()["behind"])
    t.ok("and nothing of Lun's came forward", "forward" not in little()["did"] and "take" not in little()["did"], little()["did"])
    tops = [w for w in sv.cmd({"do": "windows"})["windows"] if w.get("shown")]
    t.ok("no browser window shown", tops == [], tops)
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
