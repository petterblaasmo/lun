#!/usr/bin/env python3
"""A new space that starts with a copy of the sign-ins you have
(SignInCopy.swift), in a hidden probe against a made-up server on 127.0.0.1:

  copy    signed in at once in the new space, by its lasting cookie, its
          session cookie and its local storage (macOS 26); signed out in one,
          still in in the other; made from a space with sign-ins of its own,
          it gets the profile's; a fresh one gets nothing.
  again   the copy's session cookie is there after a relaunch, sent with the
          first request; signed out there, still in at home.
  many    3,000 cookies in the profile: how long the new space's first page
          waited, and that it was signed in.

Build first (`./build.sh debug`), then `python3 Tests/space_sign_ins.py`.
ONLY=copy (or again, many) runs one of them, for running them side by side.

LUN_PICTURES=<folder> takes pictures of the card for a new space instead,
light and dark, in the column, in one pulled in, and in the bar. LUN_APP=<path
to a Lun.app> runs another build, to compare with: one without the third
choice is pictured with the card as it comes up.

Every cookie value is the run's own and plainly fake.
"""
import json
import os
import subprocess
import sys
import threading
import time
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import copy_apart  # noqa: E402
import split_view as sv  # noqa: E402

sv.APP = os.environ.get("LUN_APP", sv.APP)
copy_apart.check(sv.APP)
ONLY = [c for c in os.environ.get("ONLY", "").split(",") if c]
PICTURES = os.environ.get("LUN_PICTURES")
# A world for each choice, so that they can run side by side.
sv.use("-".join(["sign-ins", *(["pics"] if PICTURES else ONLY)]))
GETS = []  # (when, path, {cookie: value})
MANY = 3000


class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass

    def do_GET(self):
        path, _, query = self.path.partition("?")
        sent = dict(p.strip().split("=", 1) for p in (self.headers.get("Cookie") or "").split(";") if "=" in p)
        GETS.append((time.time(), path, sent))
        head, script = [], ""
        if path == "/sign-in":
            head = [("Set-Cookie", f"lasting=fake-{query}; Max-Age=86400; Path=/; HttpOnly"),
                    ("Set-Cookie", f"session=fake-{query}; Path=/; HttpOnly")]
            script = f"localStorage.setItem('signed', 'fake-{query}')"
        elif path == "/sign-out":
            head = [("Set-Cookie", "lasting=; Max-Age=0; Path=/"), ("Set-Cookie", "session=; Max-Age=0; Path=/")]
            script = "localStorage.clear()"
        elif path == "/many":
            # Fifty at a time, each batch on a path of its own: a site may
            # hold only so many, and a request carries only so much.
            at = int(query)
            head = [("Set-Cookie", f"extra{at + n}=fake; Max-Age=86400; Path=/p{at}") for n in range(50)]
        body = f"<!doctype html><title>{path}</title><p>{path}<script>{script}</script>".encode()
        self.send_response(200)
        for k, v in [("Content-Type", "text/html"), ("Cache-Control", "no-store"), ("Content-Length", str(len(body))), *head]:
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)


srv = ThreadingHTTPServer(("127.0.0.1", 0), H)
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{srv.server_port}"
STORAGE = int(subprocess.run(["sw_vers", "-productVersion"], capture_output=True, text=True).stdout.split(".")[0]) >= 26


def until(check, within=12, every=0.1):
    end = time.time() + within
    while time.time() < end:
        got = check()
        if got: return got
        time.sleep(every)
    return check()


def visit(path):
    """A page in a tab of its own in the space on screen: what its request
    carried, what its site has in local storage, and when it was asked for."""
    since = time.time()
    id = sv.sp("open", url=f"{BASE}{path}")["resultID"]
    got = until(lambda: next((g for g in GETS if g[0] >= since and g[1] == path.partition("?")[0]), None))
    until(lambda: sv.ev(id, "document.readyState") == "complete")
    return got[2] if got else None, sv.ev(id, "localStorage.getItem('signed')"), got[0] - since if got else None


def space(action, **f): return sv.cmd({"do": "space", "action": action, **f})
def go(name): return space("go", index=[s["name"] for s in space("")["spaces"]].index(name) + 1)
def both(who): return {"lasting": f"fake-{who}", "session": f"fake-{who}"}


def kept(name):
    """The names in the file of session cookies kept for this space."""
    id = next(s["id"] for s in space("")["spaces"] if s["name"] == name).lower()
    file = Path(sv.SUPPORT) / f"session-cookies-{id}.json"
    return {c["name"] for c in json.loads(file.read_text())["cookies"]} if file.exists() else set()


def world():
    sv.setup(sidebar=True, spaces=True)
    sv.launch()
    visit("/sign-in?home")


def copy(t):
    world()
    space("new", name="Copy", copy=True)
    sent, stored, _ = visit("/inbox")
    t.ok("copy: the new space's first request is signed in, by both cookies", sent == both("home"), sent)
    if STORAGE: t.ok("copy: and its page finds the local storage", stored == "fake-home", stored)
    row = space("")["spaces"][-1]
    t.ok("copy: it is a space with its own sign-ins", row["own"] and not row["shared"], row)

    visit("/sign-out")
    sent, stored, _ = visit("/inbox")
    t.ok("copy: signed out there", sent == {} and stored is None, (sent, stored))
    go(space("")["spaces"][0]["name"])
    sent, stored, _ = visit("/inbox")
    t.ok("copy: still in at home", sent == both("home") and stored == "fake-home", (sent, stored))

    space("new", name="Apart", fresh=True)
    sent, stored, _ = visit("/inbox")
    t.ok("copy: a fresh one starts signed out", sent == {} and stored is None, (sent, stored))
    visit("/sign-in?apart")
    space("new", name="From apart", copy=True)
    sent, stored, _ = visit("/inbox")
    t.ok("copy: made from a space with its own sign-ins, it has the profile's", sent == both("home"), sent)


def again(t):
    world()
    space("new", name="Copy", copy=True)
    visit("/inbox")
    t.ok("again: its session cookie is kept for the next launch, and only that", until(lambda: kept("Copy") == {"session"}), kept("Copy"))
    sv.quit()
    sv.launch()
    if space("")["current"] != "Copy": go("Copy")
    sent, stored, _ = visit("/inbox2")
    t.ok("again: signed in there after a relaunch", sent == both("home"), sent)
    if STORAGE: t.ok("again: with its local storage", stored == "fake-home", stored)
    visit("/sign-out")
    go(space("")["spaces"][0]["name"])
    sent, _, _ = visit("/inbox3")
    t.ok("again: signed out there, still in at home", sent == both("home"), sent)


def many(t):
    world()
    for at in range(0, MANY, 50):
        sv.cmd({"do": "go", "id": sv.sp("state")["tabs"][-1]["id"], "url": f"{BASE}/many?{at}"})
        until(lambda: any(g[1] == "/many" for g in GETS)); GETS.clear(); time.sleep(0.05)
    time.sleep(1)
    there = len(sv.cmd({"do": "cookies"})["cookies"])
    space("new", name="Fresh", fresh=True)
    _, _, plain = visit("/inbox")
    space("new", name="Copy", copy=True)
    sent, _, took = visit("/inbox")
    t.ok(f"many: signed in with {there} cookies to copy", sent == both("home"), sent)
    print(f"  ..   the first page asked for: {plain * 1000:.0f} ms in a fresh space, {took * 1000:.0f} ms in a copy")


# ---- pictures: made-up spaces, and nothing on their pages

NAMES = [("Hjemme", "house", 0), ("Kundeoppfølging", "briefcase", 2)]


def pictures(t):
    def shoot(tag, sidebar, width, own, signIns, column=None):
        """One window: the card up, filled in, light and dark."""
        sv.setup(sidebar=sidebar, spaces=True)
        if column: subprocess.run(["defaults", "write", sv.SUITE, "sidebar.width", "-float", str(column)], check=True)
        os.makedirs(sv.SUPPORT, exist_ok=True)
        ids = [sv.FIRST_SPACE.upper(), "7D3A2B10-0000-4000-8000-0000000000AA"]
        json.dump([{"id": i, "name": n, "icon": icon, "colour": c, "sharesSignIns": k == 0 or not own}
                   for k, (i, (n, icon, c)) in enumerate(zip(ids, NAMES))], open(f"{sv.SUPPORT}/spaces.json", "w"))
        sv.launch()
        sv.cmd({"do": "resize", "width": width, "height": 720, "steps": 1}); time.sleep(0.6)
        go(NAMES[-1][0]); time.sleep(0.6)
        up = space("card", name="Regnskapsfører", icon="book", colour=1, signIns=signIns)["making"]
        # A build from before "card": past the last space, as fingers go.
        if not up: space("swipe", dx=-600)
        up = until(lambda: space("")["making"], within=5)
        time.sleep(1)
        for look in ("light", "dark"):
            sv.cmd({"do": "ui", "look": look}); time.sleep(0.8)
            sv.cmd({"do": "layershot", "path": f"{PICTURES}/{tag}-{look}", "frames": 1, "stage": True,
                    "wide": not sidebar, "appearance": look})
        t.ok(f"pictures: {tag}", up)
        sv.quit()
    os.makedirs(PICTURES, exist_ok=True)
    shoot("column", True, 1000, False, "copied")
    shoot("column-named", True, 1000, True, "copied")
    shoot("column-narrow", True, 1000, False, "copied", column=150)
    shoot("bar", False, 1200, False, "copied")
    shoot("bar-narrow", False, 760, False, "copied")


t = sv.T()
try:
    for case in ([pictures] if PICTURES else [copy, again, many]):
        if ONLY and case.__name__ not in ONLY: continue
        case(t)
finally:
    t.done()
    sv.finish()
sys.exit(1 if t.failed else 0)
