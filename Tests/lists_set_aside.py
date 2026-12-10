#!/usr/bin/env python3
"""profiles.json, windows.json, boosts.json and hidden.json that don't read
are set aside, never written over (#1401), in a hidden probe.

Build first (`./build.sh`), then
`/usr/bin/python3 Tests/lists_set_aside.py`.

Each was read as empty when it didn't decode, and the next change wrote that
over it: every profile but Personal, every window after the first, every
Boost and every hidden element, with nothing on disk to say what they had
been. Checked, with a second profile signed in to a site, a second window, a
Boost and a hidden element, and each file cut off three quarters through:

- each damaged file is in <name>.unreadable-<stamp>.json at the next launch,
  byte for byte, and still there after a profile is made and deleted, a
  window opened, a Boost and a hidden element added, and Lun quit; what was
  added is in the new files;
- the run without the list of profiles erases nothing of the lost one: its
  space, tabs, history and WebKit store are there;
- with the files put back, the profile is back with its window, its tab and
  its cookie, and so are the Boost and the hidden element;
- a file that can't be set aside isn't written over, and is set aside at the
  next launch that can.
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
import split_view as sv  # noqa: E402

sv.use("lists-set-aside")
FOLDER = Path(sv.SUPPORT)
NAMES = ["profiles", "windows", "boosts", "hidden"]
seen = {}  # path -> the Cookie header the site was sent


class Site(BaseHTTPRequestHandler):
    def do_GET(self):
        seen[self.path] = self.headers.get("Cookie") or ""
        data = f"<!doctype html><title>{self.path.strip('/')}</title><p id=ad>{self.path}".encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        if self.path == "/sign-in": self.send_header("Set-Cookie", "who=work; Path=/; Max-Age=3600")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *a): pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), Site)
threading.Thread(target=srv.serve_forever, daemon=True).start()
SITE = f"http://127.0.0.1:{srv.server_port}"


def path(name): return FOLDER / f"{name}.json"
def aside(name): return [p.read_bytes() for p in sorted(FOLDER.glob(f"{name}.unreadable-*.json"))]
def content(name): return path(name).read_bytes() if path(name).exists() else None
def windows(action="list", **f): return sv.cmd({"do": "windows", "action": action, **f})["windows"]
def profiles(action="list", **f): return sv.cmd({"do": "profile", "action": action, **f})
def names(): return [p["name"] for p in profiles()["profiles"]]
def boosted(host): return sv.cmd({"do": "boost", "host": host})["written"]


def parsed(name):
    try: return json.loads(content(name))
    except (TypeError, ValueError): return None


def open_tab(where, window):
    sv.cmd({"do": "split", "action": "open", "url": where, "window": window})
    time.sleep(1.2)


def damage(whole):
    """Each file cut off, as a write that stopped halfway leaves it."""
    bad = {name: whole[name][:len(whole[name]) * 3 // 4] for name in NAMES}
    for name in NAMES: path(name).write_bytes(bad[name])
    return bad


def main():
    t = sv.T()
    try:
        sv.setup(spaces=True)
        FOLDER.mkdir(parents=True, exist_ok=True)
        path("hidden").write_text(json.dumps({"kept.example": [{"selector": "#ad", "label": "Ad", "date": 0}]}))
        sv.launch()
        work = profiles("new", name="Work")
        profiles("window", name="Work")
        open_tab(f"{SITE}/sign-in", 2)
        open_tab(f"{SITE}/second", 2)
        sv.cmd({"do": "boost", "host": "kept.example", "css": "b { color: red }"})
        gift = FOLDER.parent / f"{sv.W}.lunboost"
        sv.cmd({"do": "boost", "host": "kept.example", "share": str(gift)})
        gift.write_text(gift.read_text().replace("kept.example", "given.example"))
        time.sleep(1.5)
        sv.quit()
        whole = {name: content(name) for name in NAMES}
        store = Path(sv.WEBKIT, "WebsiteDataStore", work["id"].lower())
        theirs = [store, FOLDER / f"session-{work['home']}.json", FOLDER / f"history-{work['id']}.json"]
        t.ok("a second profile, two windows, a Boost and a hidden element are kept",
             len(json.loads(whole["profiles"])) == 2 and len(json.loads(whole["windows"])) == 2
             and "kept.example" in json.loads(whole["boosts"]) and "kept.example" in json.loads(whole["hidden"]), whole)
        t.ok("the profile's store and files are on disk", all(p.exists() for p in theirs), [str(p) for p in theirs if not p.exists()])

        def add(tag):
            profiles("new", name=tag)
            windows("new")
            sv.cmd({"do": "boost", "host": "given.example", "receive": str(gift)})
            time.sleep(0.5)
            sv.cmd({"do": "boost", "host": "given.example", "add": True})
            time.sleep(1.8)

        print("damaged")
        bad = damage(whole)
        sv.launch()
        t.ok("Lun starts with Personal alone", names() == ["Personal"], names())
        for name in NAMES: t.ok(f"{name}.json is set aside at launch", aside(name) == [bad[name]], [len(b) for b in aside(name)])
        add("New")
        t.ok("a new profile is saved as a new list", [p["name"] for p in parsed("profiles") or []] == ["Personal", "New"], content("profiles"))
        t.ok("a new Boost is", list(parsed("boosts") or {}) == ["given.example"], content("boosts"))
        t.ok("a newly hidden element is", list(parsed("hidden") or {}) == ["given.example"], content("hidden"))
        profiles("delete", name="New")
        time.sleep(4)  # the deleted profile's store, tried again after 3 s
        erasing = profiles()["erasing"]
        sv.quit()
        t.ok("the windows open at quit are", len(parsed("windows") or []) == 2, content("windows"))
        for name in NAMES: t.ok(f"the damaged {name}.json is still on disk after it all", aside(name) == [bad[name]], [len(b) for b in aside(name)])
        t.ok("nothing of the lost profile is gone or to be erased",
             all(p.exists() for p in theirs) and not {work["id"], work["home"]} & set(erasing)
             and any(s["id"] == work["home"] for s in parsed("spaces")), ([str(p) for p in theirs if not p.exists()], erasing))

        print("put back")
        for name in NAMES: path(name).write_bytes(whole[name])
        seen.clear()
        sv.launch()
        time.sleep(1.5)
        t.ok("the profile is back", names() == ["Personal", "Work"], names())
        there = [w for w in windows() if w["profile"] == "Work"]
        t.ok("with its window and tabs", len(there) == 1 and f"{SITE}/second" in there[0]["tabs"], there)
        if there: open_tab(f"{SITE}/again", there[0]["n"])
        t.ok("still signed in", seen.get("/again") == "who=work", seen)
        t.ok("the Boost and the hidden element are back",
             boosted("kept.example") == "b { color: red }" and "kept.example" in (parsed("hidden") or {}), content("hidden"))
        sv.quit()

        print("can't be set aside")
        for p in FOLDER.glob("*.unreadable-*.json"): p.unlink()
        bad = damage(whole)
        for name in NAMES: subprocess.run(["chflags", "uchg", str(path(name))], check=True)
        sv.launch()
        for name in NAMES: subprocess.run(["chflags", "nouchg", str(path(name))], check=True)
        t.ok("Lun starts with Personal alone", names() == ["Personal"], names())
        add("New")
        profiles("delete", name="New")
        sv.quit()
        for name in NAMES: t.ok(f"{name}.json isn't written over", content(name) == bad[name], (content(name) or b"gone")[:80])
        sv.launch()
        for name in NAMES: t.ok(f"{name}.json is set aside at the next launch that can", aside(name) == [bad[name]], [len(b) for b in aside(name)])
        sv.quit()
        # For the wipe, which finds the profile's store by this list.
        path("profiles").write_bytes(whole["profiles"])
    finally:
        for name in NAMES:
            if path(name).exists(): subprocess.run(["chflags", "nouchg", str(path(name))])
        sv.finish()
        (FOLDER.parent / f"{sv.W}.lunboost").unlink(missing_ok=True)
    return t


if __name__ == "__main__":
    t = main()
    t.done()
    sys.exit(1 if t.failed else 0)
