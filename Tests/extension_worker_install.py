#!/usr/bin/env python3
"""An extension's worker hears the service worker's `install` once for each
version, not at every wake, in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/extension_worker_install.py`
(three minutes, most of it waiting for a worker to sleep). It runs a copy of
build/Lun.app under a bundle id of its own, hidden, in a world of its own;
the copy, its WebKit folders and the world are removed afterwards.

WebKit registers the worker afresh each time it starts it, and says
`install` each time. Proton Pass's worker imports its thirty files then, and
its popup, which had just woken it, moves its own address meanwhile: WebKit
crashed the process they share (WebCore::firstDOMWindow), and the popup was
blank at every press after the worker had slept. An extension that does the
same, checked:

- its worker hears `install` as it is added, and `activate` at each start;
- three times, after its worker has slept: the popup comes up, hears its
  worker, and no web process crashes;
- by then, and after Lun has been quit and opened again, it has heard
  `install` once;
- reloaded from its folder, it hears it again, as in Chrome.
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

sv.use("extension-worker-install")
BUNDLE = "com.lunbrowser.lun.workerinstall"
work = Path(tempfile.mkdtemp(prefix="lun-workerinstall-"))

CHUNKS = 40
WORKER = """const note = (what) => chrome.storage.local.get({ [what]: 0 }).then((r) => chrome.storage.local.set({ [what]: r[what] + 1 }));
self.oninstall = (e) => { importScripts(...Array.from({ length: %d }, (_, i) => `/chunk${i}.js`)); e.waitUntil(note("install")); };
self.addEventListener("activate", (e) => e.waitUntil(note("activate")));
chrome.runtime.onMessage.addListener((m, s, reply) => { reply("here"); });""" % CHUNKS
POPUP = """<!doctype html><meta charset=utf-8><body style="margin:0;width:320px;height:400px">
<h1>Vault</h1><p id=said></p><script src=popup.js></script>"""
# Its address moved for as long as a worker takes to start, from tasks the
# worker's imports let through. Asking the worker is what wakes it.
POPUP_JS = """const { port1, port2 } = new MessageChannel(), start = performance.now();
let n = 0;
port1.onmessage = () => {
  location.replace(location.href.split("#")[0] + "#/" + ++n);
  if (performance.now() - start < 2000) setTimeout(() => port2.postMessage(0), 5);
};
port2.postMessage(0);
chrome.runtime.sendMessage("hello").then((r) => { document.getElementById("said").textContent = r; });"""


def probe_copy():
    app = work / "Lun.app"
    shutil.copytree(Path(sv.ROOT, "build", "Lun.app"), app, symlinks=True)
    subprocess.run(["/usr/libexec/PlistBuddy", "-c", f"Set :CFBundleIdentifier {BUNDLE}", str(app / "Contents/Info.plist")], check=True)
    (app / "Contents/embedded.provisionprofile").unlink(missing_ok=True)
    subprocess.run(["codesign", "-f", "-s", "-", "--entitlements", str(Path(sv.ROOT, "Search.entitlements")), "--deep", str(app)],
                   check=True, capture_output=True)
    return str(app)


def until(within, look, every=0.25):
    end = time.time() + within
    while True:
        value = look()
        if value or time.time() > end: return value
        time.sleep(every)


def loaded(within=60):
    return until(within, lambda: next((x for x in sv.cmd({"do": "extensions"})["extensions"] if x["name"] == "Wakes" and x["loaded"]), None))


def said(id):
    """What the popup's worker answered it, once it has."""
    try: return sv.cmd({"do": "ext-popup", "id": id, "js": "document.getElementById('said')?.textContent"})["value"]
    except RuntimeError: return None


def crashes():
    """The crash reports of this run's web processes."""
    found = 0
    for path in (Path.home() / "Library/Logs/DiagnosticReports").glob("com.apple.WebKit.WebContent-*.ips"):
        try: found += path.stat().st_mtime > began and BUNDLE in path.read_text(errors="replace")
        except OSError: pass
    return found


def counted(id):
    """How often its worker has heard each, and the process it is in."""
    page = sv.cmd({"do": "ext-page", "id": id, "path": "page.html"})["id"]
    try:
        def ask():
            try:
                sv.ev(page, "chrome.storage.local.get({ install: 0, activate: 0 }).then((r) => { window.__r = JSON.stringify(r); }); 1")
                return until(2, lambda: sv.ev(page, "window.__r"))
            except RuntimeError: return None
        heard = json.loads(until(15, ask) or "{}")
        process = until(10, lambda: next((x["process"] for x in sv.cmd({"do": "tabs"})["tabs"] if x["id"] == page), 0))
        return heard, process
    finally:
        sv.cmd({"do": "close", "id": page})


def main():
    t = sv.T()
    folder = work / "extension"
    folder.mkdir()
    for name, text in {
        "manifest.json": json.dumps({"manifest_version": 3, "name": "Wakes", "version": "1.0", "permissions": ["storage"],
                                     "background": {"service_worker": "worker.js"}, "action": {"default_popup": "popup.html"}}),
        "worker.js": WORKER, "popup.html": POPUP, "popup.js": POPUP_JS, "page.html": "<!doctype html><title>page</title>",
    }.items(): (folder / name).write_text(text)
    for i in range(CHUNKS):
        (folder / f"chunk{i}.js").write_text("".join(f"function f{n}(a) {{ return a + {n}; }}\n" for n in range(3000)))
    sv.APP = probe_copy()
    try:
        sv.setup(sidebar=True)
        sv.launch()
        sv.cmd({"do": "ext-answer", "answer": "yes"})
        sv.cmd({"do": "ext-folder", "path": str(folder), "yes": True})
        ext = loaded()
        t.ok("it loads", ext is not None)
        if not ext: return t
        id = ext["id"]
        sv.cmd({"do": "ext-pin", "id": id, "on": True})
        time.sleep(3)
        heard, process = counted(id)
        t.ok("added, its worker hears install", heard.get("install") == 1, heard)
        started = heard.get("activate", 0)
        for n in (1, 2, 3):
            # WebKit has an extension's pages and its worker in one process,
            # which goes once the worker has slept.
            slept = process and until(100, lambda: subprocess.run(["kill", "-0", str(process)], capture_output=True).returncode != 0, 1)
            t.ok(f"{n}: its worker sleeps", slept, process)
            sv.cmd({"do": "ext-press", "id": id})
            answer = until(20, lambda: said(id))
            t.ok(f"{n}: its popup comes up, and hears its worker", answer == "here", answer)
            time.sleep(2.5)
            sv.cmd({"do": "ext-press", "id": id})
            time.sleep(1)
            heard, process = counted(id)
        t.ok("woken three times, it has heard install once", heard.get("install") == 1, heard)
        t.ok("and activate at each start", heard.get("activate", 0) >= started + 3, heard)
        t.ok("no web process crashed", not until(5, crashes, 1), crashes())

        sv.quit(); time.sleep(1); sv.launch()
        t.ok("Lun opened again: it loads", loaded() is not None)
        time.sleep(3)
        again, _ = counted(id)
        t.ok("Lun opened again: no second install", again.get("install") == 1 and again.get("activate", 0) > heard["activate"], again)

        sv.cmd({"do": "ext-reload", "id": id})
        time.sleep(3)
        t.ok("reloaded: it loads", loaded() is not None)
        time.sleep(3)
        again, _ = counted(id)
        t.ok("reloaded from its folder, it hears install again", again.get("install") == 2, again)
    finally:
        sv.finish()
        for kind in ("WebKit", "Caches", "HTTPStorages"):
            shutil.rmtree(Path.home() / "Library" / kind / BUNDLE, ignore_errors=True)
        shutil.rmtree(work, ignore_errors=True)
    return t


if __name__ == "__main__":
    began = time.time()
    t = main()
    t.done()
    sys.exit(1 if t.failed else 0)
