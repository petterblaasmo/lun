#!/usr/bin/env python3
"""An extension page's port to its worker closes with the page, as in Chrome,
and the worker hears onDisconnect (#1227).

Build first (`./build.sh`), then `python3 Tests/extension_port_unload.py`.
It runs a copy of build/Lun.app under a bundle id of its own, hidden, in a
world of its own with split_view.py's harness; the copy, its WebKit folders
and the world are removed afterwards.

VisitMark's popup sends its worker what you picked over a port, and the
worker saves it when the port closes, as Chrome closes it with the popup.
WebKit closed none: not when a page navigated away, and not when Lun let a
closed popup's view go. The colour you picked was never saved. The worker
here does the same, saving the last thing it heard from a port when the port
closes.

A popup this small was let go in time before too: only the page that
navigates away failed without the fix. VisitMark's own popup saved its
colour 1 time in 4 before, 4 in 4 after.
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

sv.use("bug-port-unload")
BUNDLE = "com.lunbrowser.lun.portunload"
work = Path(tempfile.mkdtemp(prefix="search-portunload-"))
PAGE = """<!doctype html><meta charset=utf-8><title>pick</title><p>pick
<script src="pick.js"></script>"""
PICK = """
const port = chrome.runtime.connect({ name: "pick" });
window.pick = (colour) => { port.postMessage({ colour }); return colour; };
"""
WORKER = """
chrome.runtime.onConnect.addListener((port) => {
  if (port.name !== "pick") return;
  let last = null;
  port.onMessage.addListener((message) => { last = message; });
  port.onDisconnect.addListener(() => { if (last) chrome.storage.local.set({ saved: last.colour }); });
});
"""
FILES = {
    "manifest.json": json.dumps({
        "manifest_version": 3, "name": "Port unload", "version": "1.0", "permissions": ["storage"],
        "background": {"service_worker": "worker.js"}, "action": {"default_popup": "pick.html"},
    }),
    "pick.html": PAGE,
    "pick.js": PICK,
    "worker.js": WORKER,
}


def probe_copy():
    app = work / "Lun.app"
    shutil.copytree(Path(sv.ROOT, "build", "Lun.app"), app, symlinks=True)
    subprocess.run(["/usr/libexec/PlistBuddy", "-c", f"Set :CFBundleIdentifier {BUNDLE}", str(app / "Contents/Info.plist")], check=True)
    (app / "Contents/embedded.provisionprofile").unlink(missing_ok=True)
    subprocess.run(["codesign", "-f", "-s", "-", "--entitlements", str(Path(sv.ROOT, "Search.entitlements")), "--deep", str(app)],
                   check=True, capture_output=True)
    return str(app)


def loaded(page):
    for _ in range(40):
        try:
            if sv.ev(page, "typeof pick === 'function'"):
                return
        except RuntimeError:
            pass
        time.sleep(0.25)


def saved(eid, wanted):
    """What the worker saved, read from a page of the extension's own."""
    page = sv.cmd({"do": "ext-page", "id": eid, "path": "pick.html"})["id"]
    loaded(page)
    value = None
    for _ in range(20):
        sv.ev(page, "(function(){chrome.storage.local.get('saved').then(v=>window.__saved=v.saved||null);return 1})()")
        time.sleep(0.25)
        value = sv.ev(page, "window.__saved || null")
        if value == wanted:
            break
    sv.sp("close", id=page)
    time.sleep(0.5)
    return value


def main():
    t = sv.T()
    folder = work / "ext"
    folder.mkdir(parents=True)
    for name, body in FILES.items():
        (folder / name).write_text(body)
    sv.APP = probe_copy()
    try:
        sv.setup()
        sv.launch()
        sv.cmd({"do": "ext-folder", "path": str(folder), "yes": True})
        ext = None
        for _ in range(60):
            ext = next((x for x in sv.cmd({"do": "extensions"})["extensions"] if x["name"] == "Port unload" and x["loaded"]), None)
            if ext:
                break
            time.sleep(0.25)
        t.ok("the extension loads", ext is not None)
        if not ext:
            return t
        eid = ext["id"]
        sv.sp("open", url="about:blank")
        time.sleep(1)

        # The popup, closed with its button.
        sv.cmd({"do": "ext-press", "id": eid})
        picked = None
        for _ in range(40):
            try:
                picked = sv.cmd({"do": "ext-popup", "id": eid, "js": "typeof pick === 'function' && pick('#850df5')"}).get("value")
            except RuntimeError:
                picked = None
            if picked:
                break
            time.sleep(0.25)
        t.ok("the popup opens and sends its pick", picked == "#850df5", picked)
        time.sleep(0.5)
        sv.cmd({"do": "ext-press", "id": eid})
        time.sleep(1)
        got = saved(eid, "#850df5")
        t.ok("closing the popup closes its port: the worker saves the pick", got == "#850df5", got)

        # An extension page that navigates away.
        page = sv.cmd({"do": "ext-page", "id": eid, "path": "pick.html"})["id"]
        loaded(page)
        sv.ev(page, "pick('#231e28')")
        time.sleep(0.5)
        sv.ev(page, "location.href = location.href + '?again'; 1")
        time.sleep(1.5)
        got = saved(eid, "#231e28")
        t.ok("a page that navigates away closes its port too", got == "#231e28", got)
    finally:
        sv.finish()
        for kind in ("WebKit", "Caches", "HTTPStorages"):
            shutil.rmtree(Path.home() / "Library" / kind / BUNDLE, ignore_errors=True)
        subprocess.run(["/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister", "-u", sv.APP], capture_output=True)
        shutil.rmtree(work, ignore_errors=True)
    return t


if __name__ == "__main__":
    t = main()
    t.done()
    sys.exit(1 if t.failed else 0)
