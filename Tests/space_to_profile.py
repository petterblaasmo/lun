#!/usr/bin/env python3
"""Move to Profile, in a space's menu (SpaceMove.swift, #1958), in a hidden
probe against a made-up server on 127.0.0.1:

  move    a space with sign-ins of its own, open in two windows, given to a
          profile there is: its cookies, history, pins, folder and tabs are
          there after the move, after Undo, after the move again and a
          relaunch, and with an older Lun on the same files.
  made    a new profile from the space, and Undo: the profile goes and the
          space's own does not; a space made there starts signed out; the
          home of a profile moved out, and the last one refused.
  one     with Profiles in one window.
  refuse  Sync with iCloud or through a folder on, or off since it had the
          space: nothing to choose, and why.
  later   a Mac copied to another before either synced: a space moved here,
          and sync turned on afterwards. The other Mac keeps its own, also
          once it is deleted here, and it isn't here twice.
  unsaved an Undo the disk won't take: nothing moves, and the window goes on
          saving.

Build first (`./build.sh debug`), then `python3 Tests/space_to_profile.py`.
ONLY=move (or another, or several with commas) runs those, for running them
side by side. LUN_APP=<path to a Lun.app> runs another build. LUN_OLDER=<path
to the Lun.app of an earlier version, a dev build> has `move` open what was
moved with it. LUN_PICTURES=<folder> takes pictures of the question and of
what comes of it instead, light and dark.

The menu is chosen from as a click would, and the question answered as its
buttons do. Every cookie value is the run's own and plainly fake.
"""
import importlib.util
import json
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import uuid
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import copy_apart  # noqa: E402
import split_view as sv  # noqa: E402

sv.APP = os.environ.get("LUN_APP", sv.APP)
copy_apart.check(sv.APP)
APP, OLDER = sv.APP, os.environ.get("LUN_OLDER")
if OLDER: copy_apart.check(OLDER)
ONLY = [c for c in os.environ.get("ONLY", "").split(",") if c]
PICTURES = os.environ.get("LUN_PICTURES")
NAME = "-".join(["to-profile", *(["pics"] if PICTURES else ONLY)])
sv.use(NAME)
# New for each run: WebKit keeps a store by its id, whatever the world.
MOVED = str(uuid.uuid4()).upper()
SEEN = {}  # path -> the Cookie header it was last sent


class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass

    def do_GET(self):
        SEEN[self.path] = self.headers.get("Cookie") or ""
        path = self.path.split("?")[0]
        body = f"<!doctype html><title>{path.strip('/')}</title><p>{path}<input id=typed>".encode()
        self.send_response(200)
        if path == "/set": self.send_header("Set-Cookie", f"who=fake-{self.path.split('?')[1]}; Path=/; Max-Age=3600")
        for k, v in [("Content-Type", "text/html"), ("Cache-Control", "no-store"), ("Content-Length", str(len(body)))]:
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)


srv = ThreadingHTTPServer(("127.0.0.1", 0), H)
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{srv.server_port}"


def until(check, within=12, every=0.15):
    end = time.time() + within
    while time.time() < end:
        got = check()
        if got: return got
        time.sleep(every)
    return check()


def space(action="", window=1, **f): return sv.cmd({"do": "space", "action": action, "window": window, **f})
def profile(action="list", window=1, **f): return sv.cmd({"do": "profile", "action": action, "window": window, **f})
def pf(action="state", window=1, **f): return sv.cmd({"do": "pinfolder", "action": action, "window": window, **f})
def windows(): return sv.cmd({"do": "windows"})["windows"]
def sheet(window=1, **f): return sv.cmd({"do": "sheet", "window": window, **f})
def own(urls): return [n for n in (u.split("/", 3)[-1] for u in urls if u.startswith("http")) if not n.startswith("inbox")]
def names(window): return own(window["tabs"])
def inside(): return {p["name"]: p["spaces"] for p in profile()["profiles"]}
def on(name): return next((w for w in windows() if w["space"] == name and not w["tucked"]), None)
def disk(name): return json.load(open(f"{sv.SUPPORT}/{name}"))
def row(): return sorted(own(t["url"] for t in disk(f"session-{MOVED}.json")["tabs"]))
def go(name, window=1): return space("go", window, index=[s["name"] for s in space(window=window)["spaces"]].index(name) + 1)


def visit(path, window=1):
    """A page in a tab of its own there, and the cookies it was asked with."""
    SEEN.pop("/" + path, None)
    id = sv.sp("open", url=f"{BASE}/{path}", window=window)["resultID"]
    until(lambda: "/" + path in SEEN)
    until(lambda: sv.cmd({"do": "eval", "id": id, "window": window, "js": "document.readyState"}).get("value") == "complete")
    return id, SEEN.get("/" + path)


def choose(title, window=1, answer="confirm"):
    """A line in Move to Profile, and its question answered."""
    space("menu", window, title=title, **{"in": "Move to Profile"})
    # Over the window in front, which may not be this one.
    def up():
        for n in range(1, len(windows()) + 1):
            said = sheet(n)
            if said["up"]: return {**said, "window": n}
    asked = until(up, within=6) or {"up": False, "title": "", "detail": "", "window": window}
    if asked["up"] and answer:
        sheet(asked["window"], answer=answer)
        time.sleep(1.5)
    return asked


def off_screen(t, label):
    shown = [w for w in windows() if w["shown"]]
    t.ok(f"{label}: no window on screen", not shown, shown)
    if shown:
        sv.quit()
        sys.exit("a window reached the screen: stopped")


def world(profiles=("Work",), **prefs):
    """Personal with its first space and Kitchen, whose sign-ins are its own
    and which says nothing of it, as one from before that was written; and
    the other profiles."""
    sv.setup(sidebar=True, spaces=True, **prefs)
    os.makedirs(sv.SUPPORT, exist_ok=True)
    first = sv.FIRST_SPACE.upper()
    json.dump([{"id": first, "name": "Home", "icon": "house", "colour": 0},
               {"id": MOVED, "name": "Kitchen", "icon": "fork.knife", "colour": 2}], open(f"{sv.SUPPORT}/spaces.json", "w"))
    sv.launch()
    for name in profiles: profile("new", name=name)


def fill():
    """Signed in at home and in Kitchen, which has two pins, one in a folder,
    and two tabs; and one more tab in a second window."""
    visit("set?home")
    go("Kitchen")
    pf("on")
    visit("set?kitchen")
    a, _ = visit("mail")
    b, _ = visit("notes")
    for id in (a, b): pf("pin", id=id)
    pf("new", name="Papers", id=a)
    visit("bread")
    sv.cmd({"do": "windows", "action": "new"}); time.sleep(1.2)
    go("Kitchen", 2)
    visit("soup", 2)
    time.sleep(0.8)


HAD = ["bread", "mail", "notes", "set?kitchen", "soup"]


def whole(t, label, where):
    """All of Kitchen is in that profile, on screen there, and works."""
    there = on("Kitchen")
    t.ok(f"{label}: it is in {where} and nowhere else", [p for p, s in inside().items() if "Kitchen" in s] == [where], inside())
    if not there or there["profile"] != where: return t.ok(f"{label}: on screen in {where}", False, windows())
    n = there["n"]
    t.ok(f"{label}: every tab, each once", sorted(names(there)) == HAD, names(there))
    state = pf(window=n)
    t.ok(f"{label}: both pins, and the one in its folder", dict(state["saved"]) == {"mail": "Papers", "notes": None}, state["saved"])
    row = next(s for s in space(window=n)["spaces"] if s["name"] == "Kitchen")
    t.ok(f"{label}: its sign-ins its own", row["own"], row)
    # A tab of the check's own, which `own` leaves out.
    _, sent = visit("inbox?" + label.replace(" ", "-"), n)
    t.ok(f"{label}: signed in as it was", sent == "who=fake-kitchen", sent)
    known = sv.cmd({"do": "history", "window": n})["history"]
    t.ok(f"{label}: its history", any(u.endswith("/recipes") for u in known), known[:8])
    off_screen(t, label)
    return n


def move(t):
    world()
    fill()
    sv.cmd({"do": "history", "take": f"{BASE}/recipes", "window": 1})
    offered = space()["moving"]
    t.ok("move: the menu has the profile, and a new one", offered == [{"title": "Work", "enabled": True}, {"title": "New Profile from This Space…", "enabled": True}], offered)
    go("Home", 2)
    t.ok("move: a space signed in with the others has no such line", not space(window=2)["moving"], space(window=2)["moving"])
    go("Kitchen", 2)
    before = {name: disk(name) for name in ["spaces.json", "profiles.json", "pins.json"]}
    asked = choose("Work", answer="cancel")
    t.ok("move: it asks first", asked["title"] == "Move “Kitchen” to “Work”?" and "sign-ins and history come along" in asked["detail"]
         and "Bookmarks" in asked["detail"] and "extensions in “Work”" in asked["detail"] and asked["confirm"] == "Move", asked)
    t.ok("move: nothing done until told", {name: disk(name) for name in before} == before and "Kitchen" in inside()["Personal"])
    typed = next(id for id, url in zip(windows()[0]["ids"], windows()[0]["tabs"]) if url.endswith("/bread"))
    sv.cmd({"do": "eval", "id": typed, "js": "typed.focus(); document.execCommand('insertText', false, 'half a recipe')"}); time.sleep(0.5)
    asked = choose("Work", answer="cancel")
    t.ok("move: with something typed in a page, it says so", "unsaved form entries" in asked["detail"], asked["detail"])

    choose("Work")
    n = whole(t, "moved", "Work")
    space_there = next(s for s in disk("spaces.json") if s["id"].upper() == MOVED)
    t.ok("moved: said to have its own store", space_there.get("sharesSignIns") is False, space_there)
    t.ok("moved: the pins' file as it was", disk("pins.json").get(MOVED) == before["pins.json"].get(MOVED), disk("pins.json"))
    t.ok("moved: the lists were copied first", any(f.name.startswith("profiles.") for f in Path(sv.SUPPORT).glob("Backups/*/*")) or
         list(Path(sv.SUPPORT).glob("Backups/**/profiles*")), [str(p) for p in Path(sv.SUPPORT).glob("Backups/**/*")][:20])
    rest = [w for w in windows() if w["profile"] == "Personal"]
    t.ok("moved: the two windows it was in show Home", [w["space"] for w in rest] == ["Home", "Home"], rest)
    _, sent = visit("home?1", rest[0]["n"])
    t.ok("moved: Home is still signed in as itself", sent == "who=fake-home", sent)
    if not n: return
    choose_back(t, "undone", n)

    until(lambda: on("Kitchen"))
    choose("Work", on("Kitchen")["n"])
    whole(t, "moved again", "Work")
    sv.quit(); sv.launch()
    whole(t, "after a relaunch", "Work")
    t.ok("after a relaunch: its row is its own file's", row() == HAD, row())
    if OLDER:
        sv.quit(); time.sleep(0.5)
        sv.APP = OLDER
        sv.launch()
        whole(t, "in the older Lun", "Work")
        sv.quit(); time.sleep(0.5)
        sv.APP = APP
        sv.launch()
        whole(t, "and back in this one", "Work")


def choose_back(t, label, n):
    """Undo as the line has it, or, once the line has gone, the menu."""
    state = space(window=n)
    if "moved to" in state["announcement"]:
        space("undomove", n); time.sleep(1.5)
        whole(t, label, "Personal")
        order = inside()["Personal"]
        t.ok(f"{label}: in its place", order == ["Home", "Kitchen"], order)
    else:
        t.ok(f"{label}: the line was still up", False, state["announcement"])


def made(t):
    world(())
    fill()
    sv.cmd({"do": "history", "take": f"{BASE}/recipes", "window": 1})
    was = inside()
    asked = choose("New Profile from This Space…")
    t.ok("made: it asks for a name, the space's to begin with", asked["title"] == "New Profile from “Kitchen”" and "without extensions" in asked["detail"], asked)
    n = whole(t, "made", "Kitchen")
    there = next((p for p in profile()["profiles"] if p["name"] == "Kitchen"), {})
    t.ok("made: it is the profile's home", there.get("home", "").upper() == MOVED, there)
    t.ok("made: and its last, so it can't be moved on", [m["enabled"] for m in space(window=n)["moving"]] == [False]
         and "at least one" in space(window=n)["moving"][0]["title"], space(window=n)["moving"])
    space("undomove", n); time.sleep(1.5)
    t.ok("made, undone: the profile is gone again", inside() == was, inside())
    whole(t, "made, undone", "Personal")
    left = [p.name for p in Path(sv.SUPPORT).iterdir() if there.get("id", "-").lower() in p.name.lower()]
    t.ok("made, undone: and no file of it is left", not left, left)
    sv.quit(); sv.launch()
    whole(t, "made, undone, relaunched", "Personal")

    choose("New Profile from This Space…", on("Kitchen")["n"])
    n = whole(t, "made again", "Kitchen")
    space("new", n, name="Larder"); time.sleep(0.8)
    _, sent = visit("larder?1", n)
    t.ok("made again: a space added there starts signed out, not in Kitchen's", sent == "", sent)
    go("Kitchen", n)
    asked = choose("Personal", n)
    t.ok("the home moved out: asked", asked["title"] == "Move “Kitchen” to “Personal”?", asked)
    whole(t, "the home moved out", "Personal")
    there = next((p for p in profile()["profiles"] if p["name"] == "Kitchen"), {})
    larder = next(s for s in disk("spaces.json") if s["name"] == "Larder")
    t.ok("the home moved out: the next one is", there.get("home", "").upper() == larder["id"].upper() and there["spaces"] == ["Larder"], (there, larder))
    sv.quit(); sv.launch()
    whole(t, "the home moved out, relaunched", "Personal")


def one(t):
    world(**{"profiles.oneWindow": True})
    fill()
    sv.cmd({"do": "history", "take": f"{BASE}/recipes", "window": 1})
    count = len([w for w in windows() if not w["tucked"]])
    choose("Work")
    n = whole(t, "in one window", "Work")
    out = [w for w in windows() if not w["tucked"]]
    t.ok("in one window: no window more than there were", len(out) == count, [(w["profile"], w["space"], w["tucked"]) for w in windows()])
    t.ok("in one window: it took the place of the one it was in", next(w for w in out if w["n"] == n)["merge"] != "", out)
    space("undomove", n); time.sleep(1.5)
    whole(t, "in one window, undone", "Personal")
    choose("Work", on("Kitchen")["n"])
    sv.quit(); sv.launch()
    whole(t, "in one window, relaunched", "Work")


def put(key, *value): subprocess.run(["defaults", "write", sv.SUITE, key, *value], check=True)


def refuse(t):
    world()
    go("Kitchen")
    sv.quit()
    put("icloud.sync", "-bool", "true")
    sv.launch(); go("Kitchen")
    said = space()["moving"]
    t.ok("iCloud on: Personal's space goes nowhere, and it says why", said and not any(m["enabled"] for m in said)
         and said[-1]["title"] == "Not while Sync with iCloud is on", said)
    sv.quit()
    put("icloud.sync", "-bool", "false")
    shared = tempfile.mkdtemp(prefix="lun-refuse-")
    put("sync.folder", shared)
    sv.launch(); go("Kitchen")
    said = space()["moving"]
    t.ok("a folder synced: the same", [m["enabled"] for m in said] == [False] and said[0]["title"] == "Not while syncing Macs through a folder", said)
    sv.quit()
    subprocess.run(["defaults", "delete", sv.SUITE, "sync.folder"])
    shutil.rmtree(shared, ignore_errors=True)
    sv.launch(); go("Kitchen")
    no = [{"title": "Not once it has synced with your other devices", "enabled": False}]
    t.ok("both off, but the folder had it: no", space()["moving"] == no, space()["moving"])

    # As one that never synced.
    trail, ledger = Path(sv.SUPPORT, "space-trail.json"), Path(sv.SUPPORT, "icloud.json")
    state = Path(sv.SUPPORT, "sync-profile-00000000-0000-0000-0000-0000000000A1.json")
    def never():
        for file in (trail, ledger, state): file.unlink(missing_ok=True)
    never()
    said = space()["moving"]
    t.ok("never synced: it goes", [m["enabled"] for m in said] == [True, True], said)
    state.write_text(json.dumps({f"space:{MOVED}": {"t": 1, "d": "other"}}))
    t.ok("off, and the folder's record alone knows it: no", space()["moving"] == no, space()["moving"])
    never()
    t.ok("without it, it goes again", space()["moving"][0]["enabled"], space()["moving"])
    cloud = tempfile.mkdtemp(prefix="lun-cloud-")
    sv.cmd({"do": "icloudpair", "action": "start", "folder": cloud}); sv.cmd({"do": "icloudpair", "action": "stop"})
    t.ok("iCloud on, and off again: no", space()["moving"] == no, space()["moving"])
    space("new", name="Later", fresh=True); time.sleep(0.6)
    t.ok("one made since: yes", space()["moving"][0]["enabled"], space()["moving"])
    shutil.rmtree(cloud, ignore_errors=True)
    go("Kitchen"); never()
    # What 0.7.0 leaves of iCloud turned off: a ledger with nothing in it.
    ledger.write_text(json.dumps({"device": "A", "joined": False, "at": {}, "values": {}, "fields": {}, "folders": True}))
    t.ok("off since 0.7.0, which forgot what it had: no", space()["moving"] == no, space()["moving"])


def copied(name, **settings):
    """Another Mac with the same spaces, as one copied from this one before
    either synced: a world of its own, and a harness of its own, as `quit`
    ends every Lun its harness started."""
    spec = importlib.util.spec_from_file_location("sv_other", Path(sv.__file__))
    far = importlib.util.module_from_spec(spec); spec.loader.exec_module(far)
    far.APP = APP
    far.use(NAME + name)
    far.setup(sidebar=True, spaces=True)
    for key, value in settings.items(): subprocess.run(["defaults", "write", far.SUITE, key.replace("_", "."), value], check=True)
    os.makedirs(far.SUPPORT, exist_ok=True)
    shutil.copy(f"{sv.SUPPORT}/spaces.json", f"{far.SUPPORT}/spaces.json")
    far.launch()
    return far


def theirs(far): return [s["name"] for s in json.load(open(f"{far.SUPPORT}/spaces.json"))]
def personal(): return next(w["n"] for w in windows() if w["profile"] == "Personal")


def later(t):
    # iCloud, played by a folder, with what each Mac really has.
    cloud = tempfile.mkdtemp(prefix="lun-cloud-")
    def pair(on, action, **f): return on.cmd({"do": "icloudpair", "action": action, **f})
    def record():
        import base64
        raw = base64.b64decode(json.load(open(f"{cloud}/spaces.json"))["data"])
        return [s["name"] for s in json.loads(raw)]
    world()
    far = copied("-c")
    try:
        go("Kitchen")
        choose("Work")
        t.ok("later: moved, never having synced", inside()["Work"] == ["Work", "Kitchen"], inside())
        pair(far, "start", folder=cloud); pair(far, "sync")
        t.ok("later: iCloud has the other Mac's Kitchen", "Kitchen" in record(), record())
        pair(sv, "start", folder=cloud); pair(sv, "fetch"); pair(sv, "sync")
        space("new", personal(), name="Garden"); time.sleep(0.6)
        pair(sv, "sync"); pair(far, "fetch")
        t.ok("later: on here: Kitchen isn't said to be deleted", "Kitchen" in record() and "Garden" in theirs(far) and "Kitchen" in theirs(far), (record(), theirs(far)))
        t.ok("later: nor is it here twice", inside() == {"Personal": ["Home", "Garden"], "Work": ["Work", "Kitchen"]}, inside())
        profile("delete", personal(), name="Work"); time.sleep(1.5)
        space("new", personal(), name="Shed"); time.sleep(0.6)
        pair(sv, "sync"); pair(far, "fetch")
        t.ok("later: Work deleted here, Kitchen with it: the other Mac keeps its own",
             inside() == {"Personal": ["Home", "Garden", "Shed"]} and "Shed" in theirs(far) and "Kitchen" in theirs(far), (inside(), theirs(far)))
        pair(sv, "stop"); pair(far, "stop")
    finally:
        far.finish()
        shutil.rmtree(cloud, ignore_errors=True)
    sv.quit()

    shared = tempfile.mkdtemp(prefix="lun-later-")
    world()
    far = copied("-b", sync_folder=shared)
    try:
        go("Kitchen")
        choose("Work")
        sv.quit(); put("sync.folder", shared); sv.launch()
        space("new", personal(), name="Garden")
        t.ok("later: a folder on, and it syncs", until(lambda: "Garden" in theirs(far), 60), (theirs(far), inside()))
        t.ok("later: the other Mac keeps Kitchen, once", theirs(far).count("Kitchen") == 1, theirs(far))
        ids = [s["id"] for s in disk("spaces.json")]
        t.ok("later: and here it is where it went, once", "Kitchen" in inside()["Work"] and "Kitchen" not in inside()["Personal"] and len(ids) == len(set(ids)), (inside(), ids))
        there = next(w["n"] for w in windows() if w["profile"] == "Work")
        go("Kitchen", there); space("delete", there); time.sleep(1)
        t.ok("later: deleted here", not any("Kitchen" in s for s in inside().values()), inside())
        space("new", personal(), name="Shed")
        t.ok("later: which syncs", until(lambda: "Shed" in theirs(far), 60), (theirs(far), inside()))
        t.ok("later: and the other Mac keeps its own", theirs(far).count("Kitchen") == 1, theirs(far))
        sv.quit(); sv.launch()
        space("new", personal(), name="Porch")
        t.ok("later: after a relaunch too", until(lambda: "Porch" in theirs(far), 60) and "Kitchen" in theirs(far), theirs(far))
        t.ok("later: and it hasn't come back here", not any("Kitchen" in s for s in inside().values()), inside())
    finally:
        far.finish()
        shutil.rmtree(shared, ignore_errors=True)


def unsaved(t):
    """What the disk won't take: a file that can't be replaced, as a full
    disk leaves it. Its copy is made beforehand, so that it isn't what fails."""
    world(())
    go("Kitchen")
    visit("bread")
    choose("New Profile from This Space…")
    n = on("Kitchen")["n"]
    file = Path(sv.SUPPORT, "spaces.json")
    Path(sv.SUPPORT, "Backups/synced").mkdir(parents=True, exist_ok=True)
    shutil.copy(file, Path(sv.SUPPORT, f"Backups/synced/spaces.{int(time.time() * 1000)}.json"))
    subprocess.run(["chflags", "uchg", str(file)], check=True)
    try:
        said = [space("undomove", n)] + [space(window=n)["announcement"] for _ in range(4) if not time.sleep(0.3)]
        t.ok("unsaved: Undo says it couldn't", any("couldn't be saved" in a for a in said[1:]), said)
    finally: subprocess.run(["chflags", "-R", "nouchg", sv.SUPPORT], check=True)
    t.ok("unsaved: nothing has moved", inside() == {"Personal": ["Home"], "Kitchen": ["Kitchen"]}, inside())
    visit("butter", on("Kitchen")["n"])
    # On disk while Lun is open: the way out writes what each window has.
    def kept(): return any("butter" in f.read_text(errors="replace") for f in [*Path(sv.SUPPORT).glob("session*.json"), Path(sv.SUPPORT, "windows.json")] if f.exists())
    t.ok("unsaved: and the window goes on saving", until(kept, 20), windows())
    sv.quit(); sv.launch()
    t.ok("unsaved: with its tabs after a relaunch", on("Kitchen") and set(names(on("Kitchen"))) == {"bread", "butter"}, windows())


def pictures(t):
    """The two questions, and the window the space comes to."""
    os.makedirs(PICTURES, exist_ok=True)
    world(("Work",))
    go("Kitchen")
    for title, tag in [("Work", "move"), ("New Profile from This Space…", "new-profile")]:
        n = choose(title, answer=None)["window"]
        for dark in (False, True):
            sheet(n, path=f"{PICTURES}/ask-{tag}-{'dark' if dark else 'light'}.png", dark=dark)
        sheet(n, answer="cancel"); time.sleep(0.6)
    choose("Work")
    n = on("Kitchen")["n"]
    sv.cmd({"do": "resize", "width": 1000, "height": 640, "steps": 1, "window": n}); time.sleep(0.8)
    for look in ("light", "dark"):
        sv.cmd({"do": "ui", "look": look, "window": n}); time.sleep(0.8)
        sv.cmd({"do": "layershot", "path": f"{PICTURES}/moved-{look}", "frames": 1, "stage": True, "wide": True, "appearance": look, "window": n})
    t.ok("pictures: taken", len(list(Path(PICTURES).glob("*.png"))) >= 6, list(Path(PICTURES).iterdir()))


t = sv.T()
try:
    for case in ([pictures] if PICTURES else [move, made, one, refuse, later, unsaved]):
        if ONLY and case.__name__ not in ONLY: continue
        case(t)
        sv.quit()
except Exception as error:
    t.ok("ran to the end", False, repr(error))
finally:
    t.done()
    sv.finish()
sys.exit(1 if t.failed else 0)
