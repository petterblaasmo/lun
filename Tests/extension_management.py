#!/usr/bin/env python3
"""chrome.management answers as Chrome would for the calling extension's
permissions (#1431): with "management", getAll() lists every installed
extension, the calling one included, and get(id) finds any of them; without
it, getSelf() still answers but getAll() and get() of another are refused.
With it, setEnabled(id, false) turns another one off as Settings ›
Extensions does, and setEnabled(id, true) back on (#1218, Extension
Manager's switches); without it, setEnabled is refused. Switching another
takes a press of yours: refused from a page or the worker on its own, done
from the popup you opened (its worker making the call, as Extension Manager
does) or after a click in one of the extension's pages, and said in the
window.

Build first (`./build.sh`), then `python3 Tests/extension_management.py`. A
copy of build/Lun.app under a bundle id of its own, hidden, in a world of
its own; the copy, its WebKit folders and the world are removed afterwards.

Three local extensions: Manager (with "management", as Extension Manager
has), Plain (without), and Sleeper (turned off in Settings › Extensions,
listed with enabled false, as Chrome lists a disabled one).
"""
import json
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("extension-management")
BUNDLE = "com.lunbrowser.lun.extmanagement"
work = Path(tempfile.mkdtemp(prefix="search-ext-management-"))


# The worker makes the call for whichever page asks it to.
WORKER = """chrome.runtime.onMessage.addListener((m, from, reply) => {
  chrome.management.setEnabled(m.id, m.on).then(() => reply('done'), (e) => reply('threw: ' + (e && e.message || e)));
  return true; });"""


def extension(name, permissions):
    return {
        "manifest.json": json.dumps({
            "manifest_version": 3, "name": name, "version": "1.2", "description": name + " test",
            "permissions": permissions, "background": {"service_worker": "sw.js"},
            "action": {"default_popup": "popup.html"},
        }),
        "sw.js": WORKER,
        "popup.html": "<!doctype html><title>popup</title><body style='width:200px;height:120px'>popup",
        "page.html": "<!doctype html><title>" + name + "</title><p>page</p>",
    }


def probe_copy():
    app = work / "Lun.app"
    shutil.copytree(Path(sv.ROOT, "build", "Lun.app"), app, symlinks=True)
    subprocess.run(["/usr/libexec/PlistBuddy", "-c", f"Set :CFBundleIdentifier {BUNDLE}", str(app / "Contents/Info.plist")], check=True)
    (app / "Contents/embedded.provisionprofile").unlink(missing_ok=True)
    subprocess.run(["codesign", "-f", "-s", "-", "--entitlements", str(Path(sv.ROOT, "Search.entitlements")), "--deep", str(app)],
                   check=True, capture_output=True)
    return str(app)


def install(name, permissions):
    folder = work / name
    for file, body in extension(name, permissions).items():
        (folder / file).parent.mkdir(parents=True, exist_ok=True)
        (folder / file).write_text(body)
    sv.cmd({"do": "ext-folder", "path": str(folder), "yes": True})
    for _ in range(40):
        ext = next((x for x in sv.cmd({"do": "extensions"})["extensions"] if x["name"] == name and x["loaded"]), None)
        if ext: return ext
        time.sleep(0.5)
    return None


CALL = """(async () => { const r = {};
  const run = async (k, f) => { try { r[k] = await f(); } catch (e) { r[k] = 'threw: ' + (e && e.message || e); } };
  await run('self', () => chrome.management.getSelf());
  await run('all', () => chrome.management.getAll());
  await run('other', () => chrome.management.get(%s));
  await run('mine', () => chrome.management.get(chrome.runtime.id));
  window.__got = JSON.stringify(r); })(); 1"""


def ask(ext_id, other_id):
    page = sv.cmd({"do": "ext-page", "id": ext_id, "path": "page.html"})["id"]
    time.sleep(2)
    sv.ev(page, CALL % json.dumps(other_id))
    for _ in range(30):
        got = sv.ev(page, "window.__got || null")
        if got: return json.loads(got)
        time.sleep(0.3)
    return {}


SWITCH = """(async () => { let r;
  try { await chrome.management.setEnabled(%s, %s); r = 'done'; } catch (e) { r = 'threw: ' + (e && e.message || e); }
  window.__switched = r; })(); 1"""


# The same, asked of the worker.
SEND = """(async () => { window.__switched = await chrome.runtime.sendMessage({ id: %s, on: %s }); })(); 1"""


def page_of(ext_id):
    page = sv.cmd({"do": "ext-page", "id": ext_id, "path": "page.html"})["id"]
    time.sleep(2)
    return page


def run(ev, call, other_id, on):
    ev("window.__switched = null; 1")
    ev(call % (json.dumps(other_id), json.dumps(on)))
    for _ in range(50):
        got = ev("window.__switched || null")
        if got: return got
        time.sleep(0.1)
    return None


def switch(page, other_id, on, call=SWITCH):
    return run(lambda js: sv.ev(page, js), call, other_id, on)


def switch_in_popup(ext_id, other_id, on, call=SEND):
    return run(lambda js: sv.cmd({"do": "ext-popup", "id": ext_id, "js": js}).get("value"), call, other_id, on)


def announced(page):
    return sv.cmd({"do": "popups", "id": page})["announced"]


def loaded(name):
    for _ in range(20):
        if state(name).get("loaded"): return True
        time.sleep(0.5)
    return False


def state(name):
    return next((x for x in sv.cmd({"do": "extensions"})["extensions"] if x["name"] == name), {})


def main():
    t = sv.T()
    sv.APP = probe_copy()
    try:
        sv.setup()
        sv.launch()
        sv.cmd({"do": "ext-answer", "answer": "yes"})
        manager = install("Manager", ["management", "storage"])
        plain = install("Plain", ["storage"])
        sleeper = install("Sleeper", ["storage"])
        t.ok("the three extensions load", None not in (manager, plain, sleeper))
        if None in (manager, plain, sleeper): return t
        sv.cmd({"do": "ext-enable", "id": sleeper["id"], "on": False})
        time.sleep(1)

        got = ask(manager["id"], plain["id"])
        listed = got.get("all")
        t.ok("with management, getAll() is a list", isinstance(listed, list), got.get("all"))
        listed = listed if isinstance(listed, list) else []
        by_name = {x.get("name"): x for x in listed}
        t.ok("…of every installed extension, itself included", set(by_name) == {"Manager", "Plain", "Sleeper"}, sorted(by_name))
        t.ok("…each of type extension, as Extension Manager keeps", all(x.get("type") == "extension" for x in listed), listed)
        t.ok("…with its id, version and description",
             by_name.get("Plain", {}).get("id") == plain["id"] and by_name["Plain"].get("version") == "1.2"
             and by_name["Plain"].get("description") == "Plain test", by_name.get("Plain"))
        t.ok("a turned-off one is listed with enabled false", by_name.get("Sleeper", {}).get("enabled") is False
             and by_name.get("Plain", {}).get("enabled") is True, by_name.get("Sleeper"))
        t.ok("the caller's own entry names its permissions", "management" in by_name.get("Manager", {}).get("permissions", []),
             by_name.get("Manager"))
        t.ok("get(another's id) finds that one", isinstance(got.get("other"), dict) and got["other"].get("name") == "Plain", got.get("other"))
        t.ok("getSelf() is itself", isinstance(got.get("self"), dict) and got["self"].get("id") == manager["id"], got.get("self"))

        got = ask(plain["id"], manager["id"])
        t.ok("without management, getSelf() still answers", isinstance(got.get("self"), dict) and got["self"].get("name") == "Plain",
             got.get("self"))
        t.ok("…getAll() is refused", str(got.get("all")).startswith("threw"), got.get("all"))
        t.ok("…and get() of another is refused", str(got.get("other")).startswith("threw"), got.get("other"))
        t.ok("…while get() of its own id answers", isinstance(got.get("mine"), dict) and got["mine"].get("id") == plain["id"],
             got.get("mine"))

        said = switch(page_of(plain["id"]), manager["id"], False)
        t.ok("without management, setEnabled() is refused", str(said).startswith("threw"), said)
        t.ok("…and the other stays on", state("Manager").get("enabled") is True, state("Manager"))

        # With it, and nobody having pressed anything.
        page = page_of(manager["id"])
        said = switch(page, plain["id"], False)
        t.ok("with management but no press, setEnabled() is refused", "requires a user gesture" in str(said), said)
        said = switch(page, plain["id"], False, SEND)
        t.ok("…from the worker as well", "requires a user gesture" in str(said), said)
        t.ok("…and the other stays on", state("Plain").get("enabled") is True and state("Plain").get("loaded") is True, state("Plain"))
        t.ok("…with nothing said", "turned" not in announced(page), announced(page))

        # From its popup, the worker making the call.
        sv.cmd({"do": "ext-press", "id": manager["id"]})
        time.sleep(1.5)
        said = switch_in_popup(manager["id"], plain["id"], False)
        line = announced(page)
        t.ok("from its popup, through its worker, setEnabled(id, false) answers", said == "done", said)
        t.ok("…and the window says so", line == "Manager turned off Plain", line)
        time.sleep(1)
        t.ok("…and turns that one off", state("Plain").get("enabled") is False and not state("Plain").get("loaded"), state("Plain"))
        time.sleep(11)
        said = switch_in_popup(manager["id"], sleeper["id"], True)
        t.ok("the popup still up a while later: setEnabled(id, true) turns a turned-off one on and loads it",
             said == "done" and loaded("Sleeper") and state("Sleeper").get("enabled") is True, (said, state("Sleeper")))

        # The popup closed, and the press long gone.
        sv.cmd({"do": "ext-popup", "id": manager["id"], "js": "setTimeout(() => window.close(), 100); 1"})
        time.sleep(11)
        said = switch(page, plain["id"], True, SEND)
        t.ok("its popup closed a while ago: refused again", "requires a user gesture" in str(said), said)

        # A click in one of its own pages, as an options page's switch is.
        # It comes to the front for the first time here: a moment later, or the
        # click lands before the page is there to take it.
        frame = sv.frames(sv.sp("select", id=page)).get(page) or {}
        time.sleep(1)
        x = frame.get("x", 0) + frame.get("width", 800) / 2
        y = frame.get("y", 52) + frame.get("height", 600) / 2
        sv.sp("mouse", points=[[x, y], [x, y]])
        time.sleep(0.5)
        said = switch(page, plain["id"], True)
        t.ok("after a click in its page: done", said == "done" and loaded("Plain"), (said, state("Plain")))
    finally:
        sv.finish()
        for kind in ("WebKit", "Caches", "HTTPStorages"):
            shutil.rmtree(Path.home() / "Library" / kind / BUNDLE, ignore_errors=True)
        shutil.rmtree(work, ignore_errors=True)
    return t


if __name__ == "__main__":
    t = main()
    t.done()
    sys.exit(1 if t.failed else 0)
