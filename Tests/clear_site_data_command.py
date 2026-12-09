#!/usr/bin/env python3
"""View › Clear Site Data and Reload (#1302), in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/clear_site_data_command.py`.
It uses the split suite's harness: started hidden, nothing brought forward,
everything removed afterwards. The command has no key of its own, so it is
given ⌃⌥⌘K in the saved shortcuts and pressed through the app's own key
queue. A page on 127.0.0.1 keeps a cookie and a localStorage value; so do a
page on localhost (another site) in the same space, and a page on 127.0.0.1
in a second space signed in on its own. The key clears the first page's,
and the page loads again from the server; the other site's and the other
space's stay.
"""
import json
import subprocess
import sys
import threading
import time
import uuid
from collections import Counter
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("clear-site-data")
hits = Counter()  # path with query -> how many times the server sent it


class Site(BaseHTTPRequestHandler):
    def do_GET(self):
        hits[self.path] += 1
        body = f"<!doctype html><title>{self.path.strip('/')}</title><p>{self.path}".encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers(); self.wfile.write(body)

    def log_message(self, *a): pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), Site)
threading.Thread(target=srv.serve_forever, daemon=True).start()
PORT = srv.server_port
OTHER_SPACE = str(uuid.uuid4()).upper()
KEY = {"key": "k", "command": True, "option": True, "control": True, "shift": False}
TITLE = "Clear Site Data and Reload"


def open_tab(url):
    r = sv.sp("open", url=url)["resultID"]
    time.sleep(1.2)
    return r


def keep(id, name):
    """A cookie and a localStorage value the page keeps, named for it."""
    sv.ev(id, f"document.cookie = '{name}=1; max-age=3600; path=/'; localStorage.setItem('kept', '{name}'); 1")


def kept(id):
    return {"cookie": sv.ev(id, "document.cookie"), "storage": sv.ev(id, "localStorage.getItem('kept')")}


def reload(id):
    sv.ev(id, "location.reload(); 1")
    time.sleep(1.2)


def view_menu(): return sv.cmd({"do": "menus"})["menus"].get("View", [])
def space(index): sv.cmd({"do": "space", "action": "go", "index": index}); time.sleep(0.8)


t = sv.T()
try:
    sv.setup(spaces=True)
    Path(sv.SUPPORT).mkdir(parents=True, exist_ok=True)
    Path(f"{sv.SUPPORT}/spaces.json").write_text(json.dumps([
        {"id": sv.FIRST_SPACE.upper(), "name": "Personal", "colour": 0},
        {"id": OTHER_SPACE, "name": "Other", "colour": 0, "sharesSignIns": False}]))
    subprocess.run(["defaults", "write", sv.SUITE, "shortcuts", "-data",
                    json.dumps({"view.clearSiteData": {"key": KEY}}).encode().hex()], check=True)
    sv.launch()

    # The other space first: the same site, signed in on its own.
    space(2)
    c = open_tab(f"http://127.0.0.1:{PORT}/site?other-space")
    keep(c, "spaceC")
    space(1)
    b = open_tab(f"http://localhost:{PORT}/site?other-site")
    keep(b, "siteB")
    a = open_tab(f"http://127.0.0.1:{PORT}/site?this")
    keep(a, "pageA")
    sv.ev(a, "window.mark = 'before'; 1")
    s = kept(a)
    t.ok("the page keeps a cookie and a stored value", s == {"cookie": "pageA=1", "storage": "pageA"}, s)

    sv.sp("select", id=a); time.sleep(0.6)
    t.ok(f"View menu: {TITLE}", TITLE in view_menu(), view_menu())
    loads = hits["/site?this"]
    sv.cmd({"do": "press", "code": 40, "chars": "k", "mods": ["ctrl", "opt", "cmd"]})
    time.sleep(2.5)

    s = kept(a)
    t.ok("its cookie is gone", "pageA" not in (s["cookie"] or ""), s)
    t.ok("its stored value is gone", s["storage"] is None, s)
    t.ok("the page loaded again", sv.ev(a, "window.mark || 'fresh'") == "fresh" and hits["/site?this"] == loads + 1,
         (sv.ev(a, "window.mark || 'fresh'"), hits["/site?this"] - loads))

    reload(b)
    s = kept(b)
    t.ok("another site keeps its cookie and value", s == {"cookie": "siteB=1", "storage": "siteB"}, s)

    space(2)
    reload(c)
    s = kept(c)
    t.ok("another space keeps the same site's", s == {"cookie": "spaceC=1", "storage": "spaceC"}, s)
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
