#!/usr/bin/env python3
"""Session cookies set back at launch (SessionCookies.swift), in a hidden
probe against a made-up server on 127.0.0.1:

  beside  the file holds an old `acct` on /app, the jar a newer one on /:
          the tab brought back sends the newer one alone, not both.
  first   the first request of the tab brought back carries the session
          cookies of the last run, over several launches, with many to set
          back; and how long after the launch it came.
  clear   Clear Site Data and Reload, and Lun killed the moment the live
          cookies are gone: the site's sign-in stays gone after a relaunch,
          another site's comes back.

Build first (`./build.sh debug`), then `python3 Tests/session_cookie_restore.py`.
LUN_APP=<path to a Lun.app> runs another build, to compare with; ONLY=beside,clear
just those cases. Cookie values are the run's own, plainly fake.
"""
import json
import os
import signal
import statistics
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
# A world for each choice of cases, so that two can run side by side.
sv.use("-".join(["session-restore", *ONLY]))
LAUNCHES = int(os.environ.get("LAUNCHES", "5"))
GETS = []  # (when, host, path, [(cookie, value)] in the order they were sent)
CLEAR = {"key": "k", "command": True, "option": True, "control": True, "shift": False}


class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass

    def do_GET(self):
        sent = [tuple(p.strip().split("=", 1)) for p in (self.headers.get("Cookie") or "").split(";") if "=" in p]
        GETS.append((time.time(), self.headers.get("Host", "").split(":")[0], self.path, sent))
        head = []
        if self.path == "/app/sign-in":
            # What the site keeps you signed in with, one with an expiry and
            # one without.
            head = [("Set-Cookie", "acct=fake-new; Max-Age=86400; Path=/; HttpOnly"),
                    ("Set-Cookie", "mail=fake-mail; Path=/; HttpOnly")]
        body = f"<!doctype html><title>{self.path}</title><p>{self.path}".encode()
        self.send_response(200)
        for k, v in [("Content-Type", "text/html"), ("Cache-Control", "no-store"), ("Content-Length", str(len(body))), *head]:
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)


srv = ThreadingHTTPServer(("127.0.0.1", 0), H)
threading.Thread(target=srv.serve_forever, daemon=True).start()
PORT = srv.server_port


def until(check, within=10, every=0.1):
    end = time.time() + within
    while time.time() < end:
        got = check()
        if got: return got
        time.sleep(every)
    return None


def asked(path, since, host="127.0.0.1"):
    """The first request for `path` since then."""
    return next((g for g in GETS if g[0] >= since and g[2] == path and g[1] == host), None)


def visit(path, host="127.0.0.1"):
    """A page in a tab of its own, once it has loaded."""
    since = time.time()
    # The split suite's: a tab of the bench's own isn't there after a relaunch.
    id = sv.sp("open", url=f"http://{host}:{PORT}{path}")["resultID"]
    until(lambda: asked(path, since, host))
    time.sleep(0.5)
    return id


def kept_file():
    files = sorted(Path(sv.SUPPORT).glob("session-cookies-*.json"))
    return files[0] if files else None


def kept():
    """What the file holds: each cookie's name and domain."""
    file = kept_file()
    return {(c["name"], c["domain"]) for c in json.loads(file.read_text())["cookies"]} if file else set()


def keep_also(cookies):
    """More cookies in the file, as a run before would have left them."""
    file = kept_file()
    saved = json.loads(file.read_text())
    saved["cookies"] += [{"name": n, "value": v, "domain": "127.0.0.1", "path": p, "secure": False, "httpOnly": True}
                         for n, v, p in cookies]
    file.write_text(json.dumps(saved))


def kill(pids):
    """Ended as a crash ends it. `pids` looked up beforehand: that takes
    longer than Lun waits before it writes the file."""
    for p in pids: os.kill(int(p), signal.SIGKILL)
    until(lambda: not sv.pids())


def signed_in():
    """A world whose one tab is on /app/inbox, signed in."""
    sv.setup()
    subprocess.run(["defaults", "write", sv.SUITE, "shortcuts", "-data",
                    json.dumps({"view.clearSiteData": {"key": CLEAR}}).encode().hex()], check=True)
    sv.launch()
    id = visit("/app/sign-in")
    since = time.time()
    sv.cmd({"do": "go", "id": id, "url": f"http://127.0.0.1:{PORT}/app/inbox"})
    until(lambda: asked("/app/inbox", since))
    # In front, the one tab that loads by itself after a relaunch.
    sv.sp("select", id=id)
    time.sleep(0.5)
    return id


def relaunched():
    """Started again: the first request of the tab brought back, and how
    many seconds after the start it came."""
    since = time.time()
    sv.launch()
    first = until(lambda: asked("/app/inbox", since))
    return (first[3], first[0] - since) if first else (None, None)


def beside(t):
    signed_in()
    sv.quit()
    keep_also([("acct", "fake-old", "/app")])
    sent, _ = relaunched()
    accts = [v for n, v in sent or [] if n == "acct"]
    t.ok("beside: the newer cookie is sent, without the old one", accts == ["fake-new"], accts)
    t.ok("beside: the session cookie the jar hasn't comes back", ("mail", "fake-mail") in (sent or []), sent)


def first(t):
    signed_in()
    sv.quit()
    keep_also([(f"extra{n}", "fake", "/other") for n in range(120)])
    held, took = 0, []
    for _ in range(LAUNCHES):
        sent, after = relaunched()
        held += ("mail", "fake-mail") in (sent or [])
        if after: took.append(after)
        sv.quit()
    t.ok(f"first: the first request carried the session cookie, {held} of {LAUNCHES} launches", held == LAUNCHES)
    if took: print(f"  ..   first request after the start: median {statistics.median(took):.2f} s, longest {max(took):.2f} s")


def clear(t):
    tab = signed_in()
    # The same server by its other name: another site, with a sign-in of its own.
    visit("/app/sign-in", "localhost")
    t.ok("clear: both sites' session cookies are kept",
         until(lambda: {("mail", "127.0.0.1"), ("mail", "localhost")} <= kept(), within=15), kept())
    sv.sp("select", id=tab)
    time.sleep(0.6)
    pids = sv.pids()
    sv.cmd({"do": "press", "code": 40, "chars": "k", "mods": ["ctrl", "opt", "cmd"]})
    live = lambda: {(c["name"], c["domain"]) for c in sv.cmd({"do": "cookies"})["cookies"]}
    gone = until(lambda: ("mail", "127.0.0.1") not in live(), every=0.01)
    file = kept()
    kill(pids)
    t.ok("clear: the live sign-in went", gone)
    t.ok("clear: and the file's with it", ("mail", "127.0.0.1") not in file, file)
    t.ok("clear: the other site's stays in the file", ("mail", "localhost") in file, file)
    sv.launch()
    since = time.time()
    visit("/app/check")
    visit("/app/check", "localhost")
    here, there = asked("/app/check", since), asked("/app/check", since, "localhost")
    t.ok("clear: killed there and started again, you are still signed out", here and not here[3], here)
    t.ok("clear: the other site still knows you", there and ("mail", "fake-mail") in there[3], there)


t = sv.T()
try:
    for case in (beside, first, clear):
        if ONLY and case.__name__ not in ONLY: continue
        case(t)
finally:
    t.done()
    sv.finish()
sys.exit(1 if t.failed else 0)
