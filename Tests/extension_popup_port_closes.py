#!/usr/bin/env python3
"""An extension's worker hears its popup close, in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/extension_popup_port_closes.py`.
It runs a copy of build/Lun.app under a bundle id of its own, hidden, in
a world of its own with split_view.py's harness; the copy, its WebKit
folders and the world are removed afterwards.

Proton Pass's worker keeps the ports open to it by name, and lets one go on
its onDisconnect. While a popup's is there it asks its server every 30
seconds, saving its whole cache each time, and every 30 minutes otherwise.
WebKit never told it the popup had closed: after one press of its button it
wrote 25 GB a day (#2858). A local extension that keeps count the same way:

- the popup's port goes when its button closes it, when it closes itself,
  when it disconnects, and with the page when it is loaded again;
- so do both ports of a popup that opened two, when another extension's
  popup takes its place, each once, while the extension's page in a tab
  keeps its own;
- so does the port of its page in a tab, closed, and in the side panel,
  closed;
- what the popup says as it goes, down to unload, arrives before that;
- both ends see the name the popup gave, and messages go both ways, once;
- the worker's own disconnect reaches the popup;
- a page that opens a port for each request, 6,000 of them, leaves none open
  in the worker, and doesn't keep what hung on them: its process grew by
  85 to 129 MB when it did, and by 30 to 58 without;
- a website's content scripts keep their ports through all of it;
- a worker WebKit let go meanwhile starts afresh for the next popup.
"""
import json
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("extension-popup-port")
BUNDLE = "com.lunbrowser.lun.popupport"
work = Path(tempfile.mkdtemp(prefix="lun-popupport-"))

FILES = {
    "manifest.json": json.dumps({
        "manifest_version": 3, "name": "Popup Port", "version": "1.0",
        "description": "A worker that counts the popups open.",
        "action": {"default_popup": "popup.html"}, "permissions": ["sidePanel"],
        "side_panel": {"default_path": "panel.html"},
        "background": {"service_worker": "worker.js"},
        "host_permissions": ["http://127.0.0.1/*"],
        "content_scripts": [{"matches": ["http://127.0.0.1/*"], "js": ["content.js"]}],
    }),
    # Proton Pass's message broker, as far as ports go.
    "worker.js": """
const ports = new Map(), log = [];
let requests = 0;
chrome.runtime.onConnect.addListener((port) => {
  if (port.name === 'request') {
    requests++;
    port.onMessage.addListener((m) => port.postMessage(m));
    port.onDisconnect.addListener(() => requests--);
    return;
  }
  ports.set(port.name, port);
  port.onMessage.addListener((m) => {
    log.push(port.name + ' ' + m);
    if (m === 'ping') port.postMessage('pong');
    if (m === 'close me') { port.disconnect(); ports.delete(port.name); }
  });
  port.onDisconnect.addListener(({ name }) => { ports.delete(name); log.push(name + ' gone'); });
});
chrome.runtime.onMessage.addListener((m, sender, reply) => {
  if (m === 'state') reply({ open: [...ports.keys()].filter((n) => !n.startsWith('content')),
                             content: [...ports.keys()].filter((n) => n.startsWith('content')).length, log, requests });
});
""",
    # Many, so that some share the number WebKit gives the popup's.
    "content.js": """
let gone = 0;
for (let i = 0; i < 30; i++) {
  chrome.runtime.connect({ name: 'content-' + i }).onDisconnect.addListener(() => {
    document.documentElement.setAttribute('data-gone', ++gone);
  });
}
""",
    "popup.html": "<!doctype html><title>popup</title><body style='width:200px;height:100px'>popup<script src=page.js></script></body>",
    "tab.html": "<!doctype html><title>tab</title><body>tab<script src=page.js></script></body>",
    "panel.html": "<!doctype html><title>panel</title><body>panel<script src=page.js></script></body>",
    "page.js": """
const heard = [];
let closed = 0;
const port = chrome.runtime.connect(chrome.runtime.id, { name: document.title + '-' + Math.random().toString(36).slice(2, 8) });
port.onMessage.addListener((m) => heard.push(m));
port.onDisconnect.addListener(() => closed++);
for (const last of ['pagehide', 'unload']) addEventListener(last, () => port.postMessage(last));
port.postMessage('ping');
""",
    "many.html": "<!doctype html><title>many</title><script src=many.js></script>",
    "many.js": """
const ask = () => new Promise((done) => {
  const port = chrome.runtime.connect({ name: 'request' });
  port.onMessage.addListener(() => { port.disconnect(); done(); });
  port.postMessage('ask');
});
window.many = async (n) => { window.asked = 0; for (; window.asked < n;) { await ask(); window.asked++; } };
""",
    "asker.html": "<!doctype html><title>asker</title>",
}
# Another extension, whose popup takes the first one's place.
OTHER = {
    "manifest.json": json.dumps({"manifest_version": 3, "name": "Other Popup", "version": "1.0",
                                 "action": {"default_popup": "popup.html"}}),
    "popup.html": "<!doctype html><title>other</title><body style='width:200px;height:100px'>other</body>",
}


def probe_copy():
    app = work / "Lun.app"
    shutil.copytree(Path(sv.ROOT, "build", "Lun.app"), app, symlinks=True)
    subprocess.run(["/usr/libexec/PlistBuddy", "-c", f"Set :CFBundleIdentifier {BUNDLE}", str(app / "Contents/Info.plist")], check=True)
    (app / "Contents/embedded.provisionprofile").unlink(missing_ok=True)
    subprocess.run(["codesign", "-f", "-s", "-", "--entitlements", str(Path(sv.ROOT, "Search.entitlements")), "--deep", str(app)],
                   check=True, capture_output=True)
    return str(app)


def state(asker):
    """What the worker has: the ports open to it, and what it heard."""
    sv.ev(asker, "window.__o = null; chrome.runtime.sendMessage('state').then((v) => window.__o = JSON.stringify(v)); 1")
    for _ in range(50):
        got = sv.ev(asker, "window.__o")
        if isinstance(got, str): return json.loads(got)
        time.sleep(0.1)
    return {"open": ["no answer"], "content": 0, "log": []}


def megabytes(tab):
    """What the process of a tab's page holds."""
    pid = next(x["process"] for x in sv.cmd({"do": "tabs"})["tabs"] if x["id"] == tab)
    said = subprocess.run(["footprint", str(pid)], capture_output=True, text=True).stdout
    size, unit = re.search(r"Footprint: ([\d.]+) (KB|MB|GB)", said).groups()
    return float(size) * {"KB": 1 / 1024, "MB": 1, "GB": 1024}[unit]


def loaded(name):
    for _ in range(80):
        ext = next((x for x in sv.cmd({"do": "extensions"})["extensions"] if x["name"] == name and x["loaded"]), None)
        if ext: return ext
        time.sleep(0.25)


def settled(asker, within=6):
    """The worker's state once no page's port is open to it, or at the end."""
    end = time.time() + within
    while True:
        now = state(asker)
        if not now["open"] or time.time() > end: return now
        time.sleep(0.25)


def popup(id, js):
    try:
        return sv.cmd({"do": "ext-popup", "id": id, "js": js}).get("value")
    except RuntimeError:
        return None


def opened(id):
    """The button pressed: the popup's port, by its name, once the worker has answered on it."""
    sv.cmd({"do": "ext-press", "id": id})
    for _ in range(60):
        if popup(id, "typeof heard === 'object' && heard.length"): break
        time.sleep(0.1)
    time.sleep(0.5)
    return popup(id, "port.name")


def main():
    t = sv.T()
    for folder, files in (("ext", FILES), ("other", OTHER)):
        (work / folder).mkdir()
        for name, body in files.items(): (work / folder / name).write_text(body)
    sv.APP = probe_copy()
    try:
        sv.setup(sidebar=True)
        sv.launch()
        sv.cmd({"do": "ext-answer", "answer": "yes"})
        sv.cmd({"do": "ext-folder", "path": str(work / "ext"), "yes": True})
        sv.cmd({"do": "ext-folder", "path": str(work / "other"), "yes": True})
        ext, other = loaded("Popup Port"), loaded("Other Popup")
        t.ok("the extensions load", ext is not None and other is not None)
        if not ext or not other: return t
        id = ext["id"]
        sv.cmd({"do": "ext-pin", "id": id, "on": True})
        site = sv.page("site")
        asker = sv.cmd({"do": "ext-page", "id": id, "path": "asker.html"})["id"]
        time.sleep(3)
        # The first launch of a fresh copy can start the worker over just
        # after the page's ports opened, in 0.7.0 too: another page, then.
        if state(asker)["content"] != 30:
            sv.sp("close", id=site)
            site = sv.page("site"); time.sleep(2)
        t.ok("the website's content script has its ports", state(asker)["content"] == 30, state(asker))

        name = opened(id)
        now = state(asker)
        t.ok("the worker has the popup's port, under the name it gave", name and now["open"] == [name], (name, now["open"]))
        t.ok("messages go both ways, once", popup(id, "JSON.stringify(heard)") == '["pong"]' and now["log"] == [f"{name} ping"],
             (popup(id, "JSON.stringify(heard)"), now["log"]))
        sv.cmd({"do": "ext-press", "id": id})
        now = settled(asker)
        t.ok("closed by its button, its port goes", now["open"] == [], now["open"])
        t.ok("… after all it said as it went", now["log"] == [f"{name} {m}" for m in ("ping", "pagehide", "unload", "gone")], now["log"])

        opened(id)
        popup(id, "setTimeout(() => window.close(), 50); 1")
        now = settled(asker)
        t.ok("closed by itself, its port goes", now["open"] == [], now["open"])

        opened(id)
        popup(id, "port.disconnect(); 1")
        now = settled(asker)
        t.ok("disconnected, its port goes", now["open"] == [], now["open"])
        t.ok("… and its own end hears nothing of it", popup(id, "closed") == 0, popup(id, "closed"))
        sv.cmd({"do": "ext-press", "id": id}); time.sleep(1)

        first = opened(id)
        popup(id, "location.reload(); 1"); time.sleep(2)
        now = state(asker)
        t.ok("loaded again, only the new page's port is open", len(now["open"]) == 1 and first not in now["open"], (first, now["open"]))
        popup(id, "port.postMessage('close me'); 1"); time.sleep(1)
        t.ok("the worker's disconnect reaches the popup, once", popup(id, "closed") == 1, popup(id, "closed"))
        sv.cmd({"do": "ext-press", "id": id}); time.sleep(1)

        tab = sv.cmd({"do": "ext-page", "id": id, "path": "tab.html"})["id"]; time.sleep(2)
        t.ok("the extension's page in a tab has its port", len(state(asker)["open"]) == 1, state(asker)["open"])
        kept = state(asker)["open"]
        first = opened(id)
        second = popup(id, "(window.two = chrome.runtime.connect({ name: port.name + '-two' })).name"); time.sleep(0.5)
        t.ok("… beside the popup's two", sorted(state(asker)["open"]) == sorted([*kept, first, second]), state(asker)["open"])
        sv.cmd({"do": "ext-press", "id": other["id"]}); time.sleep(2)
        now = state(asker)
        t.ok("another popup in its place, both its ports go, and only those", now["open"] == kept, (kept, now["open"]))
        t.ok("… each once", [now["log"].count(f"{x} gone") for x in (first, second)] == [1, 1], now["log"][-8:])
        sv.cmd({"do": "ext-press", "id": other["id"]}); time.sleep(1)
        sv.cmd({"do": "close", "id": tab})
        now = settled(asker)
        t.ok("the tab closed, its port goes", now["open"] == [], now["open"])

        sv.ev(asker, "chrome.windows.getCurrent().then((w) => chrome.sidePanel.open({ windowId: w.id })).catch((e) => window.__e = String(e)); 1")
        time.sleep(2)
        t.ok("its page in the side panel has its port", len(state(asker)["open"]) == 1, (state(asker)["open"], sv.ev(asker, "window.__e || ''")))
        sv.cmd({"do": "sidepanel", "action": "close"})
        now = settled(asker)
        t.ok("the panel closed, its port goes", now["open"] == [], now["open"])
        gone = [line for line in now["log"] if line.endswith(" gone")]
        t.ok("no port went twice", len(gone) == len(set(gone)), gone)

        many = sv.cmd({"do": "ext-page", "id": id, "path": "many.html"})["id"]
        for _ in range(60):
            if sv.ev(many, "typeof many") == "function": break
            time.sleep(0.25)
        time.sleep(1)
        before = megabytes(many)
        sv.ev(many, "many(6000); 1")
        for _ in range(120):
            if sv.ev(many, "window.asked") == 6000: break
            time.sleep(0.5)
        time.sleep(1.5)
        grown = megabytes(many) - before
        t.ok("6,000 ports opened and closed, none is left in the worker", state(asker).get("requests") == 0 and sv.ev(many, "window.asked") == 6000,
             (state(asker).get("requests"), sv.ev(many, "window.asked")))
        t.ok("… nor what hung on them in the page", grown < 72, f"{grown:.0f} MB more")
        print(f"       ({grown:.0f} MB more)")
        sv.cmd({"do": "close", "id": many})

        gone = sv.cmd({"do": "eval", "id": site, "js": "document.documentElement.getAttribute('data-gone') || ''"}).get("value")
        t.ok("the content script's ports are all still open", state(asker)["content"] == 30 and gone == "", (state(asker)["content"], gone))

        # Nothing of the extension's open, the worker is let go after half a minute.
        sv.cmd({"do": "close", "id": asker}); sv.sp("close", id=site); time.sleep(48)
        name = opened(id)
        asker = sv.cmd({"do": "ext-page", "id": id, "path": "asker.html"})["id"]; time.sleep(1.5)
        now = state(asker)
        t.ok("a worker let go meanwhile starts afresh, with the new popup's port alone", now["open"] == [name] and now["log"] == [f"{name} ping"], now)
        sv.cmd({"do": "ext-press", "id": id})
        now = settled(asker)
        t.ok("… and hears that one close", now["open"] == [] and now["log"].count(f"{name} gone") == 1, now)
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
