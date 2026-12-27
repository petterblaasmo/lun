#!/usr/bin/env python3
"""What an extension was given later, through chrome.permissions.request, is
there after a relaunch (idea 1601), and not once it was given back, or once
Settings › Extensions › Runs on was narrowed. What a click on its button
gives one tab is never kept.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/extension_optional_grants.py`.
A copy of build/Lun.app under a bundle id of its own, hidden, in a world of
its own with split_view.py's harness; the copy, its WebKit folders and the
world are removed afterwards.

One extension, Later: storage and one site when installed, with scripting and
every website optional. A press of its button does what its page last told
its worker to do.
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

sv.use("extension-optional-grants")
BUNDLE = "com.lunbrowser.lun.optionalgrants"
work = Path(tempfile.mkdtemp(prefix="search-optional-grants-"))
SITE = f"http://localhost:{sv.srv.server_port}"
# The one site its manifest asks for from the start: all a click may give.
OWN = "http://127.0.0.1/*"

FILES = {
    "manifest.json": json.dumps({
        "manifest_version": 3, "name": "Later", "version": "1.0",
        "permissions": ["storage", "tabs"],
        "optional_permissions": ["scripting"],
        "host_permissions": [OWN],
        "optional_host_permissions": ["<all_urls>"],
        "action": {"default_title": "Later"},
        "background": {"service_worker": "worker.js"},
    }),
    "page.html": "<!doctype html><title>Later</title><p>page",
    "worker.js": """
let todo = null;
chrome.runtime.onMessage.addListener((m, _s, reply) => { todo = m; reply('ready'); });
chrome.action.onClicked.addListener(() => {
  if (!todo) return;
  const [what, which] = todo;
  todo = null;
  chrome.permissions[what](which).then((v) => v, (e) => 'error: ' + (e && e.message))
    .then((said) => chrome.storage.local.set({ said: String(said) }));
});
""",
}
PLACE = {"permissions": ["scripting"], "origins": ["*://localhost/*"]}
EVERY = {"origins": ["<all_urls>"]}


def probe_copy():
    app = work / "Lun.app"
    shutil.copytree(Path(sv.ROOT, "build", "Lun.app"), app, symlinks=True)
    subprocess.run(["/usr/libexec/PlistBuddy", "-c", f"Set :CFBundleIdentifier {BUNDLE}", str(app / "Contents/Info.plist")], check=True)
    (app / "Contents/embedded.provisionprofile").unlink(missing_ok=True)
    subprocess.run(["codesign", "-f", "-s", "-", "--entitlements", str(Path(sv.ROOT, "Search.entitlements")), "--deep", str(app)],
                   check=True, capture_output=True)
    return str(app)


def loaded():
    for _ in range(60):
        ext = next((x for x in sv.cmd({"do": "extensions"})["extensions"] if x["name"] == "Later" and x["loaded"]), None)
        if ext: return ext["id"]
        time.sleep(0.25)
    return None


def page_of(id):
    page = sv.cmd({"do": "ext-page", "id": id, "path": "page.html"})["id"]
    time.sleep(1.5)
    return page


def answer(page, js, within=8.0):
    """What the promise `js` comes to, in the extension's page."""
    sv.ev(page, "window.__got = null; (async () => { try { window.__got = JSON.stringify([await (%s)]); }"
                " catch (e) { window.__got = JSON.stringify(['threw: ' + (e && e.message || e)]); } })(); 1" % js)
    end = time.time() + within
    while time.time() < end:
        got = sv.ev(page, "window.__got || null")
        if got: return json.loads(got)[0]
        time.sleep(0.2)
    return None


def pressed(id, page, what, which):
    """Its button pressed to have `what` done, and what came of it."""
    answer(page, "chrome.storage.local.remove('said')")
    answer(page, f"chrome.runtime.sendMessage({json.dumps([what, which])})")
    sv.cmd({"do": "ext-press", "id": id})
    for _ in range(20):
        said = (answer(page, "chrome.storage.local.get('said')") or {}).get("said")
        if said: return said
        time.sleep(0.3)
    return None


def holds(page, which):
    return answer(page, f"chrome.permissions.contains({json.dumps(which)})")


def sites(id, **f):
    state = sv.cmd({"do": "ext-sites", "id": id, **f})
    return [p for p in state["granted"] if "chromiumapp" not in p and p != OWN]


def own(id): return OWN in sv.cmd({"do": "ext-sites", "id": id})["granted"]


def again():
    """Quit and started again: its id and a page of its."""
    sv.quit()
    sv.launch()
    sv.cmd({"do": "ext-answer", "answer": "yes"})
    id = loaded()
    return id, page_of(id)


def main():
    t = sv.T()
    folder = work / "later"
    folder.mkdir()
    for name, body in FILES.items(): (folder / name).write_text(body)
    sv.APP = probe_copy()
    try:
        sv.setup()
        sv.launch()
        sv.cmd({"do": "ext-answer", "answer": "yes"})
        sv.cmd({"do": "ext-folder", "path": str(folder), "yes": True})
        id = loaded()
        t.ok("the extension loads", id is not None)
        if not id: return t
        page = page_of(id)
        t.ok("installed, it holds neither", holds(page, PLACE) is False and sites(id) == [], sites(id))

        said = pressed(id, page, "request", PLACE)
        t.ok("a yes gives it scripting and one site", said == "true" and holds(page, PLACE) is True, (said, sites(id)))
        id, page = again()
        t.ok("after a relaunch it still holds both", holds(page, PLACE) is True, sites(id))
        t.ok("…and no more than that", holds(page, EVERY) is False and sites(id) == ["*://localhost/*"], sites(id))
        tab = sv.sp("open", url=f"{SITE}/given")["resultID"]
        time.sleep(1.5)
        ran = answer(page, "chrome.tabs.query({ url: '*://localhost/*' }).then((tabs) => chrome.scripting.executeScript({"
                           " target: { tabId: tabs[0].id }, func: () => { document.documentElement.dataset.ran = 'yes'; return 'ran'; } }))"
                           ".then((r) => r[0].result)")
        t.ok("…and runs a script in that site with it", ran == "ran" and sv.ev(tab, "document.documentElement.dataset.ran") == "yes", ran)

        said = pressed(id, page, "remove", PLACE)
        t.ok("it gives them back", said == "true" and holds(page, PLACE) is False, (said, sites(id)))
        id, page = again()
        t.ok("after a relaunch they are still gone", holds(page, PLACE) is False
             and holds(page, {"permissions": ["scripting"]}) is False and sites(id) == [], sites(id))

        said = pressed(id, page, "request", EVERY)
        t.ok("a yes gives it every website", said == "true" and holds(page, EVERY) is True, (said, sites(id)))
        id, page = again()
        t.ok("after a relaunch it still has every website", holds(page, EVERY) is True, sites(id))

        # Narrowed in Settings: a click gives one site, for the tab.
        t.ok("on click: no site held", sites(id, mode="click") == [], sites(id))
        id, page = again()
        t.ok("after a relaunch: still none", sites(id) == [] and holds(page, EVERY) is False, sites(id))
        t.ok("nor the one it asked for from the start", not own(id))
        sv.sp("open", url=f"{sv.BASE}/clicked")
        time.sleep(1.5)
        sv.cmd({"do": "ext-press", "id": id})
        time.sleep(1)
        t.ok("a click gives it that tab's site", own(id) and sites(id) == [], sites(id))
        id, page = again()
        t.ok("after a relaunch the click is forgotten", not own(id) and sites(id) == [], sites(id))
        t.ok("back on all sites, the older yes stays gone", "*://*/*" not in sites(id, mode="all") and holds(page, EVERY) is False, sites(id))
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
