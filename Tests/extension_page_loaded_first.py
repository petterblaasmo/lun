#!/usr/bin/env python3
"""A page that was up before the extension that lists it, in a hidden probe.

Build first (`./build.sh debug`), then `python3 Tests/extension_page_loaded_first.py`.
It runs a copy of build/Lun.app under a bundle id of its own, in a world of
its own with split_view.py's harness, started hidden; the copy, its WebKit
folders and the world are removed afterwards.

Extensions load after the window is up, one after another, so the tab in
front at launch can load before the extension that names its site under
`externally_connectable`. Such a page got no `chrome.runtime` until it was
reloaded: FrankerFaceZ's script on Twitch found none and never finished
starting (#288). A fixture extension lists http://127.0.0.1/* and, as
FrankerFaceZ does, puts a script of its own in the page that looks for
chrome.runtime as it starts. Checked, with no reload:

- a page, and a frame in it, open before the extension was added get
  chrome.runtime as it arrives, in time for the extension's own script
  there, and a message goes round;
- such a page overhears no more than the id of the extension that lists
  it: not one that lists another site;
- a page nobody lists still gets no chrome;
- a second extension that lists the page arrives, and the same chrome
  reaches it; an id that isn't there still fails as in Chrome;
- the reported order: opened at launch before the extensions have loaded,
  the page has chrome.runtime and the extension's script there connects;
- the same tab reloaded, and a tab opened afterwards, as before, and a
  page there from the start hears nothing said.
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("ext-page-loaded-first")
BUNDLE = "com.lunbrowser.lun.extpageloadedfirst"
NOWHERE = "abcdefghijklmnopabcdefghijklmnop"
work = Path(tempfile.mkdtemp(prefix="lun-extpageloadedfirst-"))


class Site(BaseHTTPRequestHandler):
    def do_GET(self):
        path = self.path.split("?")[0]
        frame = b"<iframe src='/inner'></iframe>" if path == "/framing" else b""
        # The page listens for what is said to the browser's script in it.
        ears = (b"<script>window.heard = []; for (const name of ['search-external', 'search-external-ask']) "
                b"addEventListener(name, (e) => { heard.push(String(e.detail)); }, true);</script>")
        body = b"<!doctype html><title>t</title>" + ears + b"<p>page</p>" + frame
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


def plain(name, lists=None):
    """An extension with a worker, loaded ahead of the one that matters."""
    manifest = {"manifest_version": 3, "name": name, "version": "1.0", "background": {"service_worker": "sw.js"}}
    if lists:
        manifest["externally_connectable"] = {"matches": lists}
    return {
        "manifest.json": json.dumps(manifest),
        "sw.js": "chrome.runtime.onMessageExternal.addListener((message, sender, sendResponse) => { sendResponse({ from: chrome.runtime.getManifest().name }); });",
    }


LISTED = {
    "manifest.json": json.dumps({
        "manifest_version": 3, "name": "Listed", "version": "1.0",
        "background": {"service_worker": "sw.js"},
        "externally_connectable": {"matches": ["http://127.0.0.1/*"]},
        "content_scripts": [{"matches": ["http://127.0.0.1/*"], "js": ["cs.js"], "run_at": "document_idle", "all_frames": True}],
        "web_accessible_resources": [{"resources": ["web/*"], "matches": ["http://127.0.0.1/*"]}],
    }),
    "sw.js": """
chrome.runtime.onMessageExternal.addListener((message, sender, sendResponse) => { sendResponse({ from: "Listed", origin: sender.origin }); });
chrome.runtime.onConnectExternal.addListener((port) => { port.onMessage.addListener((m) => port.postMessage({ echo: m })); });
""",
    "cs.js": """
document.documentElement.dataset.id = chrome.runtime.id;
const s = document.createElement("script");
s.src = chrome.runtime.getURL("web/page.js");
document.head.appendChild(s);
""",
    # FrankerFaceZ's way: its code in the page looks for chrome.runtime as
    # it starts, and connects.
    "web/page.js": """
(() => {
  const d = document.documentElement.dataset;
  d.found = typeof (window.chrome && chrome.runtime && chrome.runtime.connect);
  if (d.found !== "function") return;
  const port = chrome.runtime.connect(d.id, { name: "page" });
  port.onMessage.addListener((m) => { d.port = JSON.stringify(m); });
  port.postMessage("hello");
})();
""",
}

# The page's side: each call keeps its outcome on window.__r[key], read in
# a second eval (eval can't wait on a promise).
ASK = """(function (key, id) {
  window.__r = window.__r || {};
  chrome.runtime.sendMessage(id, "ping").then((reply) => { window.__r[key] = { reply: reply === undefined ? null : reply }; },
    (e) => { window.__r[key] = { error: String(e && e.message || e) }; });
  return 1;
})(%s, %s)"""

LOOK = "JSON.stringify(Object.assign({ chrome: typeof window.chrome, heard: window.heard }, document.documentElement.dataset))"
INNER = ("JSON.stringify(frames[0] && frames[0].document.documentElement ? Object.assign({ chrome: typeof frames[0].chrome }, "
         "frames[0].document.documentElement.dataset) : {})")


def probe_copy():
    """build/Lun.app under a bundle id of its own, signed ad hoc."""
    app = work / "Lun.app"
    shutil.copytree(Path(sv.ROOT, "build", "Lun.app"), app, symlinks=True)
    subprocess.run(["/usr/libexec/PlistBuddy", "-c", f"Set :CFBundleIdentifier {BUNDLE}", str(app / "Contents/Info.plist")], check=True)
    (app / "Contents/embedded.provisionprofile").unlink(missing_ok=True)
    subprocess.run(["codesign", "-f", "-s", "-", "--entitlements", str(Path(sv.ROOT, "Search.entitlements")), "--deep", str(app)],
                   check=True, capture_output=True)
    return str(app)


def look(tid, js=LOOK, within=10, until=lambda d: False):
    end = time.time() + within
    found = {}
    while time.time() < end:
        # Between two documents there is nothing to ask.
        try:
            found = json.loads(sv.ev(tid, js) or "{}")
        except RuntimeError:
            found = {}
        if until(found):
            break
        time.sleep(0.2)
    return found


def ask(tid, key, ext, within=8):
    # A page with no chrome can't ask at all.
    try:
        sv.ev(tid, ASK % (json.dumps(key), json.dumps(ext)))
    except RuntimeError:
        return None
    until = time.time() + within
    while time.time() < until:
        got = sv.ev(tid, f"JSON.stringify((window.__r || {{}})[{json.dumps(key)}] || null)")
        if got and got != "null":
            return json.loads(got)
        time.sleep(0.2)
    return None


def install(name, files):
    folder = work / name
    for path, body in files.items():
        (folder / path).parent.mkdir(parents=True, exist_ok=True)
        (folder / path).write_text(body)
    sv.cmd({"do": "ext-folder", "path": str(folder), "yes": True})
    for _ in range(60):
        ext = next((x for x in sv.cmd({"do": "extensions"})["extensions"] if x["name"] == name and x["loaded"]), None)
        if ext:
            return ext["id"]
        time.sleep(0.5)
    return None


def launch_at_once():
    """Up, and back the moment the socket answers: sv.launch waits two
    seconds more, which the extensions would have loaded in."""
    if os.path.exists(sv.SOCK):
        os.remove(sv.SOCK)
    before = sv.running()
    subprocess.run(["open", "-n", "-g", "-j", "--env", f"SEARCH_PROBE={sv.W}", sv.APP])
    for _ in range(3000):
        if os.path.exists(sv.SOCK):
            try:
                state = sv.cmd({"do": "extensions"})
            except (OSError, ValueError):
                state = None
            if state:
                sv.started.update((sv.running() - before) & sv.holding())
                return state
        time.sleep(0.005)
    return None


def main():
    t = sv.T()
    site = ThreadingHTTPServer(("127.0.0.1", 0), Site)
    threading.Thread(target=site.serve_forever, daemon=True).start()
    base = f"http://127.0.0.1:{site.server_port}"
    unlisted = f"http://localhost:{site.server_port}"
    sv.APP = probe_copy()
    found = lambda d: d.get("found") == "function"
    try:
        sv.setup()
        sv.launch()
        # Up before any extension is.
        page = sv.sp("open", url=base + "/page")["resultID"]
        framing = sv.sp("open", url=base + "/framing")["resultID"]
        other = sv.sp("open", url=unlisted + "/other")["resultID"]
        time.sleep(1.5)
        t.ok("no chrome with nothing listed", look(page).get("chrome") == "undefined")
        # Two with workers ahead of it, so that it is the last to load at
        # the next launch; one of them lists another site.
        early = install("Early", plain("Early"))
        elsewhere = install("Elsewhere", plain("Elsewhere", ["https://example.com/*"]))
        ID = install("Listed", LISTED)
        t.ok("the extensions load", bool(early and elsewhere and ID), (early, elsewhere, ID))
        if not ID:
            return t

        d = look(page, until=found)
        t.ok("the page that was up gets chrome.runtime as its extension arrives", d.get("chrome") == "object", d)
        t.ok("in time for the extension's own script in the page", found(d), d)
        r = ask(page, "listed", ID)
        t.ok("and a message goes round, with the page's origin", r and r.get("reply") == {"from": "Listed", "origin": base}, r)
        heard = [x for x in d.get("heard") or [] if x != "undefined"]
        t.ok("it overhears the id that lists it and no other", bool(heard) and set(heard) == {ID}, d.get("heard"))
        r = ask(page, "elsewhere", elsewhere)
        t.ok("one that lists another site isn't reached", r and "Receiving end does not exist" in (r.get("error") or ""), r)
        d = look(framing, js=INNER, until=found)
        t.ok("a frame that was up gets it too", d.get("chrome") == "object" and found(d), d)
        d = look(other, within=1)
        t.ok("a page nobody lists gets no chrome", d.get("chrome") == "undefined", d)

        also = install("Also", plain("Also", ["http://127.0.0.1/*"]))
        r = ask(page, "also", also)
        t.ok("a second extension that lists it is reached by the same chrome", r and r.get("reply") == {"from": "Also"}, r)
        r = ask(page, "nowhere", NOWHERE)
        t.ok("no such extension: still fails as in Chrome", r and "Receiving end does not exist" in (r.get("error") or ""), r)
        sv.quit()
        time.sleep(1)

        # The reported order: a page opened at launch before the
        # extensions have loaded.
        state = launch_at_once()
        tid = sv.sp("open", url=base + "/first")["resultID"]
        loaded = [x["name"] for x in (state or {}).get("extensions", []) if x["loaded"]]
        t.ok("opened before its extension has loaded", state and not state["started"] and "Listed" not in loaded, state and (state["started"], loaded))
        for _ in range(100):
            if sv.cmd({"do": "extensions"})["started"]:
                break
            time.sleep(0.1)
        connected = lambda d: found(d) and "port" in d
        d = look(tid, until=connected)
        t.ok("the page opened first has chrome.runtime, not reloaded", d.get("chrome") == "object", d)
        t.ok("and the extension's own script in it connects", d.get("port") == json.dumps({"echo": "hello"}, separators=(",", ":")), d)
        r = ask(tid, "listed", ID)
        t.ok("a message goes round", r and r.get("reply") == {"from": "Listed", "origin": base}, r)
        r = ask(tid, "also", also)
        t.ok("to the extension that loaded after it too", r and r.get("reply") == {"from": "Also"}, r)

        # As before: the same tab reloaded, and a tab opened afterwards.
        sv.cmd({"do": "devmode", "id": tid, "reload": True})
        time.sleep(1)
        d = look(tid, until=connected)
        t.ok("the same tab reloaded: as it was", d.get("chrome") == "object" and connected(d), d)
        t.ok("a page there from the start hears nothing said", d.get("heard") == [], d.get("heard"))
        late = sv.sp("open", url=base + "/late")["resultID"]
        d = look(late, until=connected)
        t.ok("a tab opened afterwards: as it was", d.get("chrome") == "object" and connected(d) and d.get("heard") == [], d)
    finally:
        sv.finish()
        for kind in ("WebKit", "Caches", "HTTPStorages"):
            shutil.rmtree(Path.home() / "Library" / kind / BUNDLE, ignore_errors=True)
        shutil.rmtree(work, ignore_errors=True)
    return t


if __name__ == "__main__":
    result = main()
    result.done()
    sys.exit(1 if result.failed else 0)
