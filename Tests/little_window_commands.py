#!/usr/bin/env python3
"""A small window's page commands are about its own page, not the browser's
tab behind it or the window that tab is in (#1616), in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/little_window_commands.py`.
It uses the split suite's harness in a world of its own (little-commands):
started hidden, no window shown, everything removed afterwards.

`press` posts a key on the small window through the app's own event queue,
so one it leaves goes on to the menus, as a real one does. `key` hands it to
the page after the small windows' key monitor, for what the page has first.

On main before the fix ⇧⌘W closed the browser window with its tabs, ⇧⌘V
loaded the clipboard in its tab, and ⌥⇧⌘C copied that tab's address.

Copying writes the Mac's pasteboard; the text on it before is put back.
"""
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402
import keyboard  # noqa: E402

sv.use("little-commands")
t = sv.T()


class Site(BaseHTTPRequestHandler):
    """/editor uses ⌘F and ⌘D itself; /article has something to read."""
    PAGES = {
        "/editor": "<textarea id=e></textarea><script>window.used = []; document.addEventListener('keydown', function (e) {"
                   " if (e.metaKey && !e.shiftKey && 'fd'.includes(e.key)) { e.preventDefault(); window.used.push(e.key) } })</script>",
        "/article": "<article><h1>A long read</h1>" + "<p>" + "Words to read, one after another. " * 40 + "</p>" * 6 + "</article>",
    }

    def do_GET(self):
        path = self.path.split("?")[0]
        body = f"<!doctype html><title>{path}</title>{self.PAGES.get(path, '<p>' + path)}".encode()
        self.send_response(200); self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)

    def log_message(self, *a): pass


site = ThreadingHTTPServer(("127.0.0.1", 0), Site)
threading.Thread(target=site.serve_forever, daemon=True).start()
SITE = f"http://127.0.0.1:{site.server_port}"


def little(what="look", **f): return sv.cmd({"do": "little", "what": what, **f})
def press(chars, *mods):
    sv.cmd({"do": "press", "code": keyboard.code(chars), "chars": chars, "mods": ["cmd", *mods], "little": True}); time.sleep(0.5)
def key(chars, *mods):
    little("key", chars=chars, code=keyboard.code(chars), mods=list(mods)); time.sleep(0.5)
def js(text): return little("js", js=text).get("value")
def copy(text): subprocess.run(["pbcopy"], input=text, text=True)
def paste(): return subprocess.run(["pbpaste"], capture_output=True, text=True).stdout
def behind(): return [x["url"] for x in sv.cmd({"do": "tabs"})["tabs"]]
def until(check, seconds=6):
    for _ in range(int(seconds * 10)):
        if check(): return True
        time.sleep(0.1)
    return False
def go(path):
    little("go", url=SITE + path)
    return until(lambda: js("document.readyState == 'complete' && location.pathname + location.search") == path)


saved = subprocess.run(["pbpaste"], capture_output=True).stdout
try:
    sv.setup(); sv.launch()
    sv.cmd({"do": "ui", "go": f"{SITE}/behind"})
    until(lambda: f"{SITE}/behind" in behind())
    row = behind()
    page = f"{SITE}/aside?utm_source=mail"
    little(page)
    t.ok("a small window over the browser's tab", until(lambda: little()["pages"] == [page]), little())

    # Its keys, through the app's queue: one it leaves runs a menu item.
    copy("before")
    press("c", "shift", "opt")
    t.ok("⌥⇧⌘C copies the small window's address, cleaned", paste() == f"{SITE}/aside", paste())
    t.ok("and says so there", little()["said"] == "Clean link copied", little()["said"])
    press("m", "shift")
    t.ok("⇧⌘M is about the small window", little()["said"] == "Paused", little()["said"])
    press("b", "shift")
    t.ok("⇧⌘B keeps the small window's page", little()["said"].startswith("Bookmarked"), little()["said"])
    press("b", "shift")
    t.ok("and says when it is kept already", little()["said"] == "Already a bookmark", little()["said"])
    press("r", "opt")
    t.ok("⌥⌘R finds nothing to read here, and says so", until(lambda: little()["said"] == "Nothing to read on this page"), little()["said"])
    press("d")
    t.ok("⌘D copies no tab in the row behind", behind() == row, behind())
    press("f")
    t.ok("⌘F opens no find bar behind", not sv.sp("state")["finding"], sv.sp("state")["finding"])
    copy(f"{SITE}/pasted")
    press("v", "shift")
    t.ok("⇧⌘V goes to the copied place in the small window", until(lambda: little()["pages"] == [f"{SITE}/pasted"]), little()["pages"])
    t.ok("and the row behind is as it was", behind() == row, behind())

    # The page has its own ⌘F and ⌘D first, as in the browser's window.
    t.ok("on to an editor", go("/editor"), little()["pages"])
    js("document.getElementById('e').focus(); 0")
    key("f"); key("d")
    t.ok("⌘F and ⌘D are the page's that uses them", until(lambda: js("window.used.join()") == "f,d"), js("window.used.join()"))
    copy("plain words")
    key("v", "shift")
    t.ok("⇧⌘V while typing pastes there", until(lambda: js("document.getElementById('e').value") == "plain words"),
         js("document.getElementById('e').value"))
    t.ok("and stays on the page", little()["pages"] == [f"{SITE}/editor"], little()["pages"])
    js("document.activeElement.blur(); 0")
    copy(f"{SITE}/article")
    key("v", "shift")
    t.ok("⇧⌘V the page leaves unused is Paste and Go", until(lambda: little()["pages"] == [f"{SITE}/article"]), little()["pages"])
    until(lambda: js("document.readyState") == "complete")
    key("r", "opt")
    t.ok("⌥⌘R reads the small window's article", until(lambda: js("!!document.querySelector('article')") is False
         or little()["said"] == ""), little()["said"])
    t.ok("and says nothing is wrong", little()["said"] != "Nothing to read on this page", little()["said"])
    t.ok("the row behind is still as it was", behind() == row, behind())
    little("close"); time.sleep(0.5)

    # Last, since on main it takes the browser's window with it. Twice: the
    # second small window with the page given the keyboard, as a click would.
    for name, clicked in [("⇧⌘W", False), ("⇧⌘W with the caret in the page", True)]:
        little(f"{SITE}/closing")
        until(lambda: little()["pages"] == [f"{SITE}/closing"])
        if clicked: js("0")
        before = len(sv.cmd({"do": "windows"})["windows"])
        press("w", "shift")
        t.ok(f"{name} closes the small window", until(lambda: little()["littles"] == []), little()["littles"])
        t.ok("and leaves the browser's window and its tabs",
             behind() == row and len(sv.cmd({"do": "windows"})["windows"]) == before, (behind(), before))
finally:
    subprocess.run(["pbcopy"], input=saved)
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
